#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint mongol_layout_engine.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'mongol_layout_engine'
  s.version          = '0.0.1'
  s.summary          = 'Traditional Mongolian (TB-LR) layout engine powered by Rust and Flutter.'
  s.description      = <<-DESC
Traditional Mongolian (TB-LR) layout and text editing plugin backed by Rust harfrust + skrifa.
                       DESC
  s.homepage         = 'https://github.com/mongol-layout-engine/mongol-layout-engine'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'mongol-layout-engine' => 'dev@mongol-layout-engine.dev' }

  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*'
  s.dependency 'Flutter'
  s.platform         = :ios, '15.0'

  # Flutter.framework does not contain an i386 slice.
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.0'
end
