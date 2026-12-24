<p>
  <img alt="Fuse" src="https://raw.githubusercontent.com/thejoaov/flutter-fuse/main/assets/icon.png" width="64" height="64">
</p>

# Fuse plugin SDK

Use this package to build config plugins for Fuse. Export `createPlugin()` from `lib/fuse_plugin.dart`. Return a config transform that registers native mods and returns the resulting config.

**[Read the documentation](https://thejoaov.github.io/flutter-fuse/en/docs/plugins/)**

```dart
import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';

ConfigPlugin createPlugin() => (config, mods, options) {
  mods.withInfoPlist((plist, context) {
    plist['NSCameraUsageDescription'] = options['message'] ?? 'Take a photo.';
    return plist;
  });
  return config;
};
```

Continue with the documentation:

- [Change native files](https://thejoaov.github.io/flutter-fuse/en/docs/plugins/mods/), with the list of files a plugin can edit.
- [Compile Swift and Kotlin files](https://thejoaov.github.io/flutter-fuse/en/docs/plugins/native-sources/) of the app where they are.
- [Publish a plugin](https://thejoaov.github.io/flutter-fuse/en/docs/plugins/publishing/), and let Fuse find it by itself.
