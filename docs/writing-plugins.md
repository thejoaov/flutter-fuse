<p>
  <a href="../README.md">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="../assets/monogram-dark.svg">
      <source media="(prefers-color-scheme: light)" srcset="../assets/monogram-light.svg">
      <img alt="Fuse" src="../assets/monogram-light.svg" height="32">
    </picture>
  </a>
</p>

# Writing Dart config plugins

A config plugin receives the app configuration, registers native mods and returns a `FuseConfig`. Mods do the file-specific work when Fuse generates the selected platform. Use the public types from `package:fuse_cli/config.dart` for a plugin stored in an app. Use `package:fuse_plugin_sdk/fuse_plugin_sdk.dart` for a plugin shipped with a Pub package.

## Create a local plugin

The example adds an iOS camera purpose string to `Info.plist`. Create `plugins/camera.dart` in the Flutter app.

```dart
import 'package:fuse_cli/config.dart';

ConfigPlugin createPlugin() => (config, mods, options) {
  final message = options['message'] as String? ?? 'Take a photo.';

  mods.withInfoPlist((plist, context) {
    plist['NSCameraUsageDescription'] = message;
    return plist;
  });

  return config;
};
```

Add this plugin under `plugins` in your app's existing `fuse.yaml`.

```yaml
plugins:
  - path: ./plugins/camera.dart
    options:
      message: Take a profile photo.
```

Use introspection to verify the result, then generate iOS.

```sh
dart run fuse_cli config --type introspect --json
dart run fuse_cli prebuild --platform ios
```

Look for `modResults.ios.infoPlist.NSCameraUsageDescription` in the introspection output. After prebuild, the value is in `ios/Runner/Info.plist` for the standard Flutter template. This plugin only configures the iOS permission message. The app still needs its own Flutter camera implementation and permission request. For the complete sample config with the Android camera permission included, see the [camera example](../examples/camera).

## Register a plugin

| Source | Registration |
| --- | --- |
| Local file | Use a path such as `./plugins/camera.dart` relative to the app directory. |
| Pub package | Add the package to the app's dependencies and resolve it with `flutter pub get`. Register the package name or an explicit `package:` URI. |
| Inline Dart callback | Add `PluginRegistration.direct(callback)` to the plugin list returned by `fuse.config.dart`. |

Static registrations can be strings or objects with `name` or `path` and optional `options`. YAML and JSON also accept `[reference, options]` pairs.

A package can export `createPlugin()` from `lib/fuse_plugin.dart`. Fuse can discover this entry point automatically when the package is a resolved native Pub dependency that declares support for a selected platform. An explicit registration for that package takes precedence and can supply options. To opt out of discovery for a package, add its name under `autolinking.exclude`.

## Choose a mod

Use a named provider whenever it covers the file you need.

- `withAndroidManifest` receives the parsed Android manifest.
- `withInfoPlist` and `withEntitlements` receive iOS property maps.
- `withXcodeProject` receives the parsed Xcode project. Fuse writes its changes before the plist and entitlement callbacks run.
- `withMod(NativeMods.someFile, callback)` covers other providers, including Gradle, Android resources, AppDelegate and Podfile.

On a single provider, the last registered action runs first. If two actions assign the same key, account for that execution order. Use `withBaseMod` and its `next` callback when you need to wrap earlier actions.

Use `withTextFile` for an existing file at a path relative to the native platform directory. Use `withDangerousMod` before the structured providers or `withFinalizedMod` after them when you need direct filesystem access. Those file operations are skipped during introspection. `ModContext` exposes the platform, app directory, native directory, provider file and previous provider results.

Make each mod safe to run twice. Assign or update existing values instead of appending duplicates. Keep configuration evaluation deterministic and make file edits inside mods. Use `createRunOncePlugin` when a package should register its mods at most once per config evaluation.

Fuse runs plugin code on the host with the current user's permissions. Review packages before adding them, just as you would other app dependencies.

For provider types and custom providers, see the [Fuse plugin SDK README](../packages/fuse_plugin_sdk/README.md).

## Compile native files of the app

Use `withIosSources` and `withAndroidSources` to add Swift, Kotlin and Java files to the application. The files stay where they are, and the next prebuild replaces what the plugin added before.

```dart
import 'dart:io';

import 'package:fuse_cli/config.dart';

ConfigPlugin createPlugin() => (config, mods, options) {
  mods.withIosSources(
    'my_plugin',
    (context) => IosSources.collect(context.projectRoot, [
      Directory('${context.projectRoot.path}/native/ios'),
    ], owner: 'my_plugin'),
  );
  mods.withAndroidSources(
    'my_plugin',
    (context) => [
      AndroidSources(
        folders: [Directory('${context.projectRoot.path}/native/android')],
        dependencies: ['androidx.browser:browser:1.8.0'],
      ),
    ],
  );
  return config;
};
```

Use your plugin name as the first argument and call each method once. To call the code from Dart, use [native modules](native-modules.md), which need no plugin. For other changes to the Xcode project, use `XcodeEditor` inside `withXcodeProject`.

## Attach home screen widgets

The [`fuse_widgets`](../packages/fuse_widgets/README.md) plugin adds home screen widgets drawn in Flutter, or written in Swift and Kotlin files anywhere in your app. Use it instead of editing the Xcode project in a mod.
