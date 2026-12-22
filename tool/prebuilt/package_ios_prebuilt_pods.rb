#!/usr/bin/env ruby
# frozen_string_literal: true

# Packages compiled third-party CocoaPods frameworks (device + universal
# simulator) into XCFrameworks with drop-in local `.podspec` files and a
# `manifest.json` consumed by `tool/prebuilt/ios_prebuilt_pods.rb`.

require 'fileutils'
require 'json'
require 'optparse'
require 'set'
require 'shellwords'
require 'time'
require 'yaml'

options = {}
OptionParser.new do |opts|
  opts.on('--ios-dir DIR') { |v| options[:ios_dir] = File.expand_path(v) }
  opts.on('--iphoneos-dir DIR') { |v| options[:iphoneos_dir] = File.expand_path(v) }
  opts.on('--iphonesimulator-dir DIR') { |v| options[:iphonesimulator_dir] = File.expand_path(v) }
  opts.on('--output-dir DIR') { |v| options[:output_dir] = File.expand_path(v) }
  opts.on('--fingerprint ID') { |v| options[:fingerprint] = v }
  opts.on('--dn-release VER') { |v| options[:dn_release] = v }
  opts.on('--xcode-version VER') { |v| options[:xcode_version] = v }
end.parse!

%i[ios_dir iphoneos_dir iphonesimulator_dir output_dir fingerprint dn_release].each do |key|
  abort("Missing required option --#{key.to_s.tr('_', '-')}") if options[key].to_s.empty?
end

podfile_lock_path = File.join(options[:ios_dir], 'Podfile.lock')
abort("Podfile.lock not found at #{podfile_lock_path}") unless File.exist?(podfile_lock_path)

lock = YAML.safe_load(File.read(podfile_lock_path), permitted_classes: [Symbol])
trunk_pods = ((lock['SPEC REPOS'] || {})['trunk'] || []).map(&:to_s).uniq.sort
abort('No trunk pods found in Podfile.lock') if trunk_pods.empty?

# Parse PODS entries to collect exact versions, subspecs, and inter-pod deps.
versions = {}
subspecs = Hash.new { |h, k| h[k] = Set.new }
deps = Hash.new { |h, k| h[k] = {} }

parse_spec_ref = lambda do |raw|
  # Examples:
  #   "FirebaseCore (12.19.0)"
  #   "GoogleUtilities/Environment (~> 8.1)"
  #   "GCDWebServer"
  str = raw.to_s.strip
  if (m = str.match(/^([^\s(]+)\s*\(([^)]+)\)$/))
    [m[1], m[2].strip]
  else
    [str, nil]
  end
end

(lock['PODS'] || []).each do |entry|
  if entry.is_a?(String)
    spec_name, ver = parse_spec_ref.call(entry)
    root, sub = spec_name.split('/', 2)
    versions[root] ||= ver if ver
    subspecs[root] << sub if sub && !sub.empty?
  elsif entry.is_a?(Hash)
    entry.each do |k, children|
      spec_name, ver = parse_spec_ref.call(k)
      root, sub = spec_name.split('/', 2)
      versions[root] ||= ver if ver
      subspecs[root] << sub if sub && !sub.empty?

      Array(children).each do |child|
        dep_name, dep_req = parse_spec_ref.call(child)
        dep_root = dep_name.split('/', 2).first
        next if dep_root == root # Never emit self-subspec cycles.

        # Preserve version constraint when present; keep first non-empty req.
        deps[root][dep_name] ||= dep_req
      end
    end
  end
end

# Collect all built pod framework module names across the build dir so we don't
# mistake another pod's framework for an Apple system framework in OTHER_LDFLAGS.
all_built_framework_names = Set.new
Dir.glob(File.join(options[:iphoneos_dir], '*', '*.framework')).each do |fw|
  all_built_framework_names << File.basename(fw, '.framework')
end
Dir.glob(File.join(options[:ios_dir], 'Pods', '**', '*.xcframework')).each do |xcfw|
  all_built_framework_names << File.basename(xcfw, '.xcframework')
end
all_built_framework_names << 'Flutter'
all_built_framework_names << 'DartNativeCore'

def parse_xcconfig_link_flags(xcconfig_path, built_frameworks)
  frameworks = Set.new
  weak_frameworks = Set.new
  libraries = Set.new
  deployment_target = '16.1'

  return [frameworks, weak_frameworks, libraries, deployment_target] unless File.exist?(xcconfig_path)

  File.readlines(xcconfig_path, chomp: true).each do |line|
    if (m = line.match(/^\s*IPHONEOS_DEPLOYMENT_TARGET\s*=\s*(.+)$/))
      ver = m[1].strip
      deployment_target = ver if ver.to_f >= 15.0
    end
    next unless (m = line.match(/^\s*OTHER_LDFLAGS\s*=\s*(.+)$/))

    tokens = Shellwords.split(m[1].gsub('$(inherited)', ''))
    i = 0
    while i < tokens.length
      tok = tokens[i]
      if tok == '-framework' && i + 1 < tokens.length
        fw = tokens[i + 1]
        frameworks << fw unless built_frameworks.include?(fw)
        i += 2
      elsif tok == '-weak_framework' && i + 1 < tokens.length
        fw = tokens[i + 1]
        weak_frameworks << fw unless built_frameworks.include?(fw)
        i += 2
      elsif tok.start_with?('-l') && tok.length > 2
        lib = tok[2..]
        libraries << lib unless built_frameworks.include?(lib)
        i += 1
      else
        i += 1
      end
    end
  end

  [frameworks, weak_frameworks, libraries, deployment_target]
end

FileUtils.rm_rf(options[:output_dir])
FileUtils.mkdir_p(options[:output_dir])

built_pods = []
skipped_pods = []

trunk_pods.each do |pod_name|
  dev_pod_dir = File.join(options[:iphoneos_dir], pod_name)
  sim_pod_dir = File.join(options[:iphonesimulator_dir], pod_name)

  dev_frameworks = Dir.glob(File.join(dev_pod_dir, '*.framework')).sort
  if dev_frameworks.empty?
    puts "  [skip] #{pod_name}: no compiled .framework in #{dev_pod_dir}"
    skipped_pods << pod_name
    next
  end

  out_pod_dir = File.join(options[:output_dir], pod_name)
  FileUtils.mkdir_p(out_pod_dir)

  vendored_xcframeworks = []
  missing_sim = false

  dev_frameworks.each do |dev_fw|
    fw_base = File.basename(dev_fw)
    fw_name = File.basename(dev_fw, '.framework')
    sim_fw = File.join(sim_pod_dir, fw_base)
    unless Dir.exist?(sim_fw)
      warn "  [skip] #{pod_name}: missing simulator slice #{sim_fw}"
      missing_sim = true
      break
    end

    xcfw_name = "#{fw_name}.xcframework"
    xcfw_out = File.join(out_pod_dir, xcfw_name)
    ok = system(
      'xcodebuild', '-create-xcframework',
      '-framework', dev_fw,
      '-framework', sim_fw,
      '-output', xcfw_out,
      out: File::NULL
    )
    unless ok
      abort("xcodebuild -create-xcframework failed for #{pod_name} (#{fw_base})")
    end
    vendored_xcframeworks << xcfw_name
  end

  if missing_sim || vendored_xcframeworks.empty?
    FileUtils.rm_rf(out_pod_dir)
    skipped_pods << pod_name
    next
  end

  # Copy any resource bundles (.bundle) produced for this pod.
  resource_bundles = Dir.glob(File.join(dev_pod_dir, '*.bundle')).sort
  copied_resources = []
  unless resource_bundles.empty?
    res_dir = File.join(out_pod_dir, 'Resources')
    FileUtils.mkdir_p(res_dir)
    resource_bundles.each do |bundle|
      bundle_name = File.basename(bundle)
      FileUtils.cp_r(bundle, File.join(res_dir, bundle_name))
      copied_resources << "Resources/#{bundle_name}"
    end
  end

  xcconfig = File.join(
    options[:ios_dir],
    'Pods',
    'Target Support Files',
    pod_name,
    "#{pod_name}.release.xcconfig"
  )
  sys_frameworks, weak_frameworks, sys_libraries, dep_target =
    parse_xcconfig_link_flags(xcconfig, all_built_framework_names)

  pod_version = versions[pod_name] || '1.0.0'
  pod_deps = deps[pod_name] || {}
  pod_subspecs = (subspecs[pod_name] || Set.new).to_a.sort

  # Generate drop-in local podspec matching the exact version, subspecs, and
  # external dependencies resolved in Podfile.lock.
  spec_lines = []
  spec_lines << '# Generated by tool/prebuilt/package_ios_prebuilt_pods.rb — do not edit.'
  spec_lines << 'Pod::Spec.new do |s|'
  spec_lines << "  s.name                  = #{pod_name.inspect}"
  spec_lines << "  s.version               = #{pod_version.inspect}"
  spec_lines << "  s.summary               = #{"Prebuilt XCFramework for #{pod_name}.".inspect}"
  spec_lines << "  s.homepage              = 'https://github.com/crazidev/dartnative_go'"
  spec_lines << "  s.license               = { :type => 'MIT', :text => 'Prebuilt from CocoaPods trunk.' }"
  spec_lines << "  s.author                = { 'DartNative Go' => 'dev@dartnative.com' }"
  spec_lines << "  s.source                = { :http => 'https://example.invalid/local-prebuilt' }"
  spec_lines << "  s.ios.deployment_target = #{dep_target.inspect}"
  spec_lines << "  s.vendored_frameworks   = #{vendored_xcframeworks.inspect}"
  spec_lines << "  s.resources             = #{copied_resources.inspect}" unless copied_resources.empty?
  spec_lines << "  s.frameworks            = #{sys_frameworks.to_a.sort.inspect}" unless sys_frameworks.empty?
  spec_lines << "  s.weak_frameworks       = #{weak_frameworks.to_a.sort.inspect}" unless weak_frameworks.empty?
  spec_lines << "  s.libraries             = #{sys_libraries.to_a.sort.inspect}" unless sys_libraries.empty?

  pod_deps.keys.sort.each do |dep_name|
    dep_req = pod_deps[dep_name]
    if dep_req && !dep_req.empty?
      # Split comma-separated requirements like "< 2.0, >= 1.7.3" into separate args.
      req_args = dep_req.split(',').map { |r| r.strip.inspect }.join(', ')
      spec_lines << "  s.dependency #{dep_name.inspect}, #{req_args}"
    else
      spec_lines << "  s.dependency #{dep_name.inspect}"
    end
  end

  pod_subspecs.each do |sub|
    spec_lines << "  s.subspec #{sub.inspect} do |ss|"
    spec_lines << "    ss.preserve_paths = '*.xcframework'"
    spec_lines << '  end'
  end

  spec_lines << 'end'
  spec_lines << ''

  File.write(File.join(out_pod_dir, "#{pod_name}.podspec"), spec_lines.join("\n"))

  built_pods << {
    'name' => pod_name,
    'version' => pod_version,
    'frameworks' => vendored_xcframeworks,
    'resources' => copied_resources,
    'subspecs' => pod_subspecs,
  }
  puts "  [ok]   #{pod_name} (#{pod_version}) -> #{vendored_xcframeworks.join(', ')}"
end

manifest = {
  'schema_version' => 1,
  'fingerprint' => options[:fingerprint],
  'dn_release' => options[:dn_release],
  'xcode_version' => options[:xcode_version].to_s,
  'built_at' => Time.now.utc.iso8601,
  'pods' => built_pods,
  'skipped_pods' => skipped_pods,
}

File.write(
  File.join(options[:output_dir], 'manifest.json'),
  JSON.pretty_generate(manifest) + "\n"
)

puts "Packaged #{built_pods.length} prebuilt pods (#{skipped_pods.length} skipped) -> #{options[:output_dir]}"
