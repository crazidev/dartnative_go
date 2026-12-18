Pod::Spec.new do |s|
  s.name             = 'd4rt_vm'
  s.version          = '0.1.0'
  s.summary          = 'App-Store-safe C++ musttail VM + optional JIT for tom_d4rt_ast'
  s.homepage         = 'https://github.com/crazidev/dartnative_go'
  s.license          = { :type => 'MIT' }
  s.author           = { 'DartNative' => 'dev@dartnative.dev' }
  s.source           = { :path => '.' }
  s.platform         = :ios, '16.1'
  s.source_files     = 'd4rt_vm.cpp'
  s.static_framework = true
  s.pod_target_xcconfig = {
    'CLANG_CXX_LANGUAGE_STANDARD' => 'c++20',
    'GCC_OPTIMIZATION_LEVEL' => '3',
  }
end
