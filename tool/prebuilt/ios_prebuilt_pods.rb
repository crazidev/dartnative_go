# frozen_string_literal: true

# CocoaPods hook for DartNative Go prebuilt third-party iOS pods (XCFrameworks).
#
# Loaded from `ios/Podfile` before `dartnative_install_all_ios_pods`:
#   - Set `DN_USE_PRECOMPILED_MODULES=0` to compile all CocoaPods from source.
#   - Set `DN_BUILD_FROM_SOURCE=lottie-ios,FlexLayout` to opt out individual pods.
#   - Set `DN_PREBUILT_IOS_DIR=/path/to/unpacked` to override cache discovery.

require 'digest'
require 'fileutils'
require 'json'
require 'yaml'

module DngoPrebuiltIos
  module_function

  def precompiled_enabled?(env = ENV)
    raw = env['DN_USE_PRECOMPILED_MODULES'].to_s.strip.downcase
    return true if raw.empty?

    !%w[0 false no off].include?(raw)
  end

  def build_from_source_set(env = ENV)
    raw = env['DN_BUILD_FROM_SOURCE'].to_s
    raw.split(',').map(&:strip).reject(&:empty?)
  end

  # Computes the exact same canonical fingerprint as `computePrebuiltFingerprint`
  # in `lib/src/cli/commands/prebuilt_command.dart`.
  def compute_fingerprint(project_dir)
    dn_lock_path = File.join(project_dir, 'dn_plugins.lock')
    pubspec_lock_path = File.join(project_dir, 'pubspec.lock')

    dn_release = 'unknown'
    dn_plugins = {}

    if File.exist?(dn_lock_path)
      File.readlines(dn_lock_path, chomp: true).each do |raw|
        line = raw.strip
        next if line.empty?

        if line.start_with?('#')
          if (m = line.match(/Built with DartNative\s+([0-9A-Za-z._-]+?)\.?\s*$/))
            dn_release = m[1]
          end
          next
        end

        idx = line.index(':')
        next unless idx && idx > 0

        name = line[0...idx].strip
        version = line[(idx + 1)..].strip
        dn_plugins[name] = version unless name.empty? || version.empty?
      end
    end

    hosted_native_plugins = {}
    if File.exist?(pubspec_lock_path)
      doc = YAML.safe_load(File.read(pubspec_lock_path))
      packages = doc.is_a?(Hash) ? doc['packages'] : nil
      if packages.is_a?(Hash)
        packages.each do |name, value|
          next unless value.is_a?(Hash)

          version = value['version'].to_s
          next if version.empty?

          source = value['source'].to_s
          desc = value['description']
          url = desc.is_a?(Hash) ? desc['url'].to_s : ''

          is_dartpub_native = (source == 'hosted' && url.include?('dartpub.dev'))
          is_core = %w[dartnative dartnative_ios dartnative_android dartnative_skia].include?(name.to_s)
          hosted_native_plugins[name.to_s] = version if is_dartpub_native || is_core
        end
      end
    end

    lines = ["dn_release=#{dn_release}"]
    dn_plugins.keys.sort.each do |key|
      lines << "dn_plugin:#{key}=#{dn_plugins[key]}"
    end
    hosted_native_plugins.keys.sort.each do |key|
      lines << "hosted_plugin:#{key}=#{hosted_native_plugins[key]}"
    end

    canonical = "#{lines.join("\n")}\n"
    digest = Digest::SHA256.hexdigest(canonical)
    "dn#{dn_release}-#{digest[0, 12]}"
  end

  def resolve_prebuilt_dir(ios_application_path, fingerprint, env = ENV)
    explicit = env['DN_PREBUILT_IOS_DIR'].to_s.strip
    if !explicit.empty? && File.exist?(File.join(explicit, 'manifest.json'))
      return File.expand_path(explicit)
    end

    pointer_file = File.join(ios_application_path, '.prebuilt_pods', 'active.json')
    if File.exist?(pointer_file)
      begin
        data = JSON.parse(File.read(pointer_file))
        if data.is_a?(Hash) &&
           data['fingerprint'] == fingerprint &&
           data['path'].is_a?(String) &&
           File.exist?(File.join(data['path'], 'manifest.json'))
          return File.expand_path(data['path'])
        end
      rescue StandardError
        # Ignore malformed pointer and continue to global cache lookup.
      end
    end

    install_root = env['DNGO_INSTALL_DIR'].to_s.strip
    install_root = File.expand_path('~/.dngo') if install_root.empty?
    global_dir = File.join(install_root, 'prebuilt', 'ios', fingerprint)
    return global_dir if File.exist?(File.join(global_dir, 'manifest.json'))

    nil
  end
end

def dngo_install_prebuilt_ios_pods(ios_application_path = nil)
  if ios_application_path.nil? && respond_to?(:defined_in_file)
    ios_application_path = File.dirname(defined_in_file.realpath)
  end
  return if ios_application_path.nil?

  unless DngoPrebuiltIos.precompiled_enabled?(ENV)
    puts '[dngo] Precompiled iOS pods disabled (DN_USE_PRECOMPILED_MODULES=0); building pods from source.'
    return
  end

  project_dir = File.expand_path('..', ios_application_path)
  fingerprint = DngoPrebuiltIos.compute_fingerprint(project_dir)
  prebuilt_dir = DngoPrebuiltIos.resolve_prebuilt_dir(ios_application_path, fingerprint, ENV)

  unless prebuilt_dir
    puts "[dngo] No prebuilt iOS pods cached for #{fingerprint}; building pods from source. Run 'dngo prebuilt fetch' to enable."
    return
  end

  manifest_path = File.join(prebuilt_dir, 'manifest.json')
  manifest = JSON.parse(File.read(manifest_path))
  pods = manifest['pods']
  return unless pods.is_a?(Array) && !pods.empty?

  # Keep Podfile.lock paths relative to ios/ via a symlink.
  link_parent = File.join(ios_application_path, '.prebuilt_pods')
  FileUtils.mkdir_p(link_parent)
  current_link = File.join(link_parent, 'current')
  FileUtils.rm_rf(current_link)
  File.symlink(prebuilt_dir, current_link)

  excluded = DngoPrebuiltIos.build_from_source_set(ENV)
  mounted = 0
  pods.each do |entry|
    pod_name = entry.is_a?(Hash) ? entry['name'].to_s : entry.to_s
    next if pod_name.empty?
    next if excluded.include?(pod_name)

    podspec = File.join(prebuilt_dir, pod_name, "#{pod_name}.podspec")
    next unless File.exist?(podspec)

    pod pod_name, path: File.join('.prebuilt_pods', 'current', pod_name)
    mounted += 1
  end

  puts "[dngo] Using #{mounted} prebuilt iOS pod(s) (#{fingerprint}) from #{prebuilt_dir}"
end

if __FILE__ == $PROGRAM_NAME && ARGV[0] == '--fingerprint'
  dir = ARGV[1] || Dir.pwd
  puts DngoPrebuiltIos.compute_fingerprint(File.expand_path(dir))
end
