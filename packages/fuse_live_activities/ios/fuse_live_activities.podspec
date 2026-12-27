Pod::Spec.new do |s|
  s.name             = 'fuse_live_activities'
  s.version          = '0.2.0'
  s.summary          = 'Live Activities for Flutter apps built with Fuse.'
  s.homepage         = 'https://github.com/thejoaov/flutter-fuse'
  s.license          = { :type => 'MIT', :file => '../LICENSE' }
  s.author           = 'thejoaov'
  s.source           = { :path => '.' }
  s.source_files     = 'fuse_live_activities/Sources/fuse_live_activities/**/*'
  s.dependency 'Flutter'
  s.platform         = :ios, '15.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
  s.swift_version    = '5.0'
end
