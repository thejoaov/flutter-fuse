import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';

/// Example config plugin that declares camera permission text on iOS.
ConfigPlugin createPlugin() => createRunOncePlugin((config, mods, options) {
  final message =
      options['message'] as String? ?? 'Take a profile photo with the camera.';
  mods.withInfoPlist((plist, context) {
    plist['NSCameraUsageDescription'] = message;
    return plist;
  });
  return config;
}, 'camera_example');

void main() {
  final mods = ModRegistry();
  const initial = FuseConfig(
    name: 'Fuse Demo',
    android: AndroidConfig(package: 'dev.example.fuse'),
    ios: IosConfig(bundleIdentifier: 'dev.example.fuse'),
  );
  final resolved = createPlugin()(initial, mods, const {});
  assert(resolved.name == 'Fuse Demo');
  assert(mods.infoPlist.length == 1);
}
