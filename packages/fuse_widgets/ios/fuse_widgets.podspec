Pod::Spec.new do |s|
  s.name             = 'fuse_widgets'
  s.version          = '0.0.1'
  s.summary          = 'Home screen widgets for Flutter apps built with Fuse.'
  s.homepage         = 'https://github.com/thejoaov/flutter-fuse'
  s.license          = { :type => 'MIT', :file => '../LICENSE' }
  s.author           = 'thejoaov'
  s.source           = { :path => '.' }
  s.source_files     = 'fuse_widgets/Sources/fuse_widgets/**/*'
  s.dependency 'Flutter'
  s.platform         = :ios, '12.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
  s.swift_version    = '5.0'
end
