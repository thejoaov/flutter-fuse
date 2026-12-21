import 'package:fuse_cli/config.dart';

/// Example `fuse.config.dart` entrypoint for a Flutter app.
FuseConfig configure(FuseConfigContext context) {
  return context.config.copyWith(
    plugins: [
      ...context.config.plugins,
      PluginRegistration.direct((config, mods, options) {
        mods.withInfoPlist((plist, modContext) {
          plist['NSCameraUsageDescription'] =
              options['message'] as String? ?? 'Take a profile photo.';
          return plist;
        });
        return config;
      }),
    ],
  );
}

void main() {
  const context = FuseConfigContext(
    projectRoot: '.',
    config: FuseConfig(
      name: 'Fuse Demo',
      android: AndroidConfig(package: 'dev.example.fuse'),
      ios: IosConfig(bundleIdentifier: 'dev.example.fuse'),
    ),
  );
  final config = configure(context);
  assert(config.plugins.length == 1);
}
