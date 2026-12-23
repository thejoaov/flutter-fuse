Pod::Spec.new do |s|
  s.name             = 'fuse_native'
  s.version          = '0.0.1'
  s.summary          = 'Swift modules and SwiftUI views for Flutter apps built with Fuse.'
  s.homepage         = 'https://github.com/thejoaov/flutter-fuse'
  s.license          = { :type => 'MIT', :file => '../LICENSE' }
  s.author           = 'thejoaov'
  s.source           = { :path => '.' }
  s.source_files     = 'fuse_native/Sources/fuse_native/**/*'
  s.dependency 'Flutter'
  s.platform         = :ios, '13.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
  s.swift_version    = '5.0'
end
