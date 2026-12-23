<p>
  <img alt="Fuse" src="https://raw.githubusercontent.com/thejoaov/flutter-fuse/main/assets/icon.png" width="64" height="64">
</p>

# Fuse plugin SDK

Use this package to build config plugins for Fuse. Export `createPlugin()` from `lib/fuse_plugin.dart`. Return a config transform that registers native mods and returns the resulting config.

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

Fuse can discover this entry point automatically in native Pub dependencies. Apps can register your package explicitly with options. Read platform build options through `config.buildProperties`.

## Native providers

| Platform | Structured data | Source text |
| --- | --- | --- |
| Android | Manifest, Gradle properties, strings, colors, night colors and styles | App, project and settings Gradle files, MainActivity and MainApplication |
| iOS | Xcode project, Info.plist, entitlements and Podfile properties | AppDelegate and Podfile |

Use `withMod(NativeMods.someFile, callback)` for any named provider. A mod receives the platform directory, provider file and previous provider results in `ModContext`. Results are scoped to the current platform. During prebuild, the Xcode project is saved before Info.plist and entitlements callbacks run. `config --type introspect` evaluates static file providers without writing files.

On one provider, actions run in reverse registration order. Use `withBaseMod(key, (value, context, next) async { ... })` to wrap earlier actions. Call `next(value)` to run them. For a custom mod, define a shared `ModKey<T>` and install one `ModProvider<T>`. Other plugins can register actions on that key. Specify an introspection encoder only when reading and transforming the value can run without writes.

Use `withIosSources` and `withAndroidSources` to compile native files of the app where they are. See the [plugin guide](https://github.com/thejoaov/flutter-fuse/blob/main/docs/writing-plugins.md#compile-native-files-of-the-app).

Use `withDangerousMod` for operations before the structured providers, and `withFinalizedMod` for operations after them. `withTextFile` works with a file path relative to the platform directory. Wrap the config plugin in `createRunOncePlugin` when it should apply once per evaluation.
