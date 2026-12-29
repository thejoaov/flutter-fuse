Pod::Spec.new do |s|
  s.name             = 'fuse_router'
  s.version          = '0.2.0'
  s.summary          = 'Native navigation controls for Fuse Router.'
  s.homepage         = 'https://github.com/thejoaov/flutter-fuse'
  s.license          = { :type => 'MIT', :file => '../LICENSE' }
  s.author           = 'thejoaov'
  s.source           = { :path => '.' }
  s.source_files     = 'fuse_router/Sources/fuse_router/**/*'
  s.dependency 'Flutter'
  s.platform         = :ios, '13.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
  s.swift_version    = '5.0'
end
