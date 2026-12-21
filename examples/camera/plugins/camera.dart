import 'package:fuse_cli/config.dart';

ConfigPlugin createPlugin() => (config, mods, options) {
  mods.withInfoPlist((plist, context) {
    plist['NSCameraUsageDescription'] = options['message'] ?? 'Take a photo.';
    return plist;
  });
  return config;
};
