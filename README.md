<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/logo-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="assets/logo-light.svg">
    <img alt="Fuse" src="assets/logo-light.svg" height="48">
  </picture>
</p>

Generate the Android and iOS folders for your Flutter app from configuration and Dart plugins.

Fuse was inspired by Expo Prebuild and aims to match its SDK 58 features wherever they apply to Flutter.

## Quick start

In a Flutter app, add [fuse_cli](https://pub.dev/packages/fuse_cli) as a development dependency and create the configuration.

```sh
flutter pub add 'dev:fuse_cli@^0.1.0'
dart run fuse_cli init
```

Review the application IDs in `fuse.yaml`, then generate Android.

```sh
dart run fuse_cli prebuild --platform android
```

On macOS, use `--platform ios` to generate iOS or omit `--platform` to generate both. Prebuild replaces existing native projects for the selected platforms by default. For an app with native changes, follow the [adoption guide](docs/adopting-fuse.md) before running it.

Commit the app config, plugin sources and assets the app needs to regenerate its native projects.

## Documentation

- [Getting started](docs/getting-started.md)
- [Adopt Fuse in an existing app](docs/adopting-fuse.md)
- [Configuration reference](docs/configuration.md)
- [Native modules and views](docs/native-modules.md)
- [Writing Dart config plugins](docs/writing-plugins.md)

## Commands

| Command                            | Purpose                                                                                           |
| ---------------------------------- | ------------------------------------------------------------------------------------------------- |
| `init`                             | Create `fuse.yaml`. Use `--import` to read basic settings from existing projects.                 |
| `prebuild`                         | Recreate the requested native projects. Use `--no-clean` to layer changes on an existing project. |
| `generate`                         | Update the code generated from native module contracts.                                            |
| `config --type prebuild --json`    | Print resolved settings and registered mod information as JSON.                                   |
| `config --type introspect`         | Evaluate supported providers in memory.                                                           |
| `doctor`                           | Show the toolchain and selected configuration.                                                    |
| `build <apk\|appbundle\|ios\|ipa>` | Generate the selected native project if missing and build with Flutter.                           |
| `run:android` / `run:ios`          | Generate the selected native project if missing and run with Flutter.                             |

Run `dart run fuse_cli prebuild --help` for platform, template and dependency options. The global `fuse` executable delegates to the version resolved by the app. Fuse uses the app’s FVM SDK link or its own Flutter entry in `.tool-versions` before falling back to PATH. Set `FUSE_FLUTTER` to override SDK selection.

## Configuration

Fuse picks the first file from `fuse.yaml`, `fuse.yml`, `fuse.toml` and `fuse.json`. If present, `fuse.config.dart` receives that config and returns the final typed config. Unknown static keys produce warnings with their full paths. Plugin options, `extra`, `ios.infoPlist` and `ios.entitlements` accept custom keys. Use `package:fuse_cli/config.dart` and declare `FuseConfig configure(FuseConfigContext context)`.

```yaml
name: Camera Demo
scheme: fusecamera
orientation: portrait
android:
  package: dev.example.camera
  permissions:
    - CAMERA
ios:
  bundleIdentifier: dev.example.camera
  infoPlist:
    NSCameraUsageDescription: Take a profile photo.
plugins: []
```

Forward Flutter options after `--`, for example `dart run fuse_cli build apk -- --debug` or `dart run fuse_cli run:ios -d DEVICE_ID -- --release`. These commands reuse an existing native project.

Other configuration fields include the following.

| Area             | Fields                                                                                                                                                                                                                                                                                                                                                                                               |
| ---------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Artwork          | Shared or platform-specific `icon` and `splash` from local or remote images. `splash.resizeMode` accepts `contain` and `cover` on iOS and also `native` on Android. Android 12 and later center artwork in the system splash icon. Android `adaptiveIcon` supports foreground, background and monochrome layers. iOS `icon` accepts light, dark and tinted variants or a local Icon Composer bundle. |
| Android          | `intentFilters`, `permissions`, `blockedPermissions`, `allowBackup`, `predictiveBackGestureEnabled`, `softwareKeyboardLayoutMode`, `googleServicesFile` and the host `primaryColor`.                                                                                                                                                                                                                 |
| iOS              | `target`, `entitlements`, `associatedDomains`, `privacyManifests`, `googleServicesFile`, `deploymentTarget` and native appearance and tablet settings.                                                                                                                                                                                                                                               |
| Localization     | `locales` accepts inline entries and app-relative JSON files. Use `android.app_name` and `ios.CFBundleDisplayName` for localized launcher names. Put Android resources under `android` and iOS app strings under `ios.Localizable.strings`. Fuse fills missing Android defaults from `en` or the first configured translation for each string.                                                       |
| Build properties | `buildProperties.android` supports SDK levels, build tools, minification, resource shrinking, ProGuard rules and additional Maven URLs. `buildProperties.ios` supports deployment target, extra pods and framework linkage.                                                                                                                                                                          |

In an interactive terminal, prebuild prompts for any missing app identifier. Set `android.package` and `ios.bundleIdentifier` for the platforms used in CI. `init` supplies identifiers based on the Pub package name.

When `version`, `ios.version`, `android.versionCode` and `ios.buildNumber` are omitted, Fuse preserves Flutter's native placeholders (`flutter.versionName`, `flutter.versionCode`, `$(FLUTTER_BUILD_NAME)` and `$(FLUTTER_BUILD_NUMBER)`) so `pubspec.yaml` and `--build-name` / `--build-number` continue to work in CI, EAS Build and Fastlane. Setting them explicitly writes literal values to the native files.

Static configs accept plugin references by name, relative Dart path or package URI. Supply options as `[reference, options]` in JSON or YAML, or use a record with `name` or `path` and `options` in any format. A package can export `createPlugin()` from `lib/fuse_plugin.dart` or its main library. A Dart config can pass a plugin function directly. See the [camera example](examples/camera).

Use [`fuse_widgets`](packages/fuse_widgets/README.md) to add home screen widgets. Draw them in Flutter or point at a Swift or Kotlin file, per platform. See the [widgets example](examples/widgets).

Use [`fuse_native`](packages/fuse_native/README.md) to write Swift and Kotlin next to your Dart code and use them as a Dart class or a widget. See the [native modules guide](docs/native-modules.md).

Fuse discovers `lib/fuse_plugin.dart` in resolved native Pub dependencies that support a selected platform. An explicit registration for the same package takes precedence. To disable discovery for a package, list its name under `autolinking.exclude`. Android permissions can use short names such as `CAMERA` or fully qualified names.

Fuse loads `.env`, `.env.<mode>`, `.env.local` and `.env.<mode>.local` before evaluating the app config. Later files take precedence and the inherited environment takes priority. Builds default to `production`. Other commands default to `development`. Set `FUSE_ENV` to select one of those modes or `test`, which skips `.env.local`. Set `FUSE_NO_DOTENV=1` to skip dotenv loading.

Plugin code runs on the host under the current user. Review it as you would any other project dependency. Configuration can be evaluated multiple times, so keep it deterministic and reserve native changes for mods.

## Compatibility

Fuse uses Flutter SDK templates, Pub dependencies and Dart plugins. See the [plugin SDK guide](packages/fuse_plugin_sdk/README.md) for provider support.

- Targeted Flutter stable series are 3.50 and 3.47. Outside those series Fuse reports a warning.
- Fuse packages of the same minor version work together. For example, `fuse_widgets` 0.1.3 works with `fuse_cli` 0.1.0. Another minor may work, but `prebuild` and `doctor` warn about it.
- Clean runs replace selected native directories. An error after generation starts can leave partial results. Fuse reports the recovery directory containing the previous native folders from that run. Move those folders back manually if needed. They are under `.dart_tool/fuse/`, so recover them before running a tool that clears `.dart_tool/`.
- Incremental runs can retain stale plugin changes. Run clean generation to remove them.
- The default native template comes from `flutter create`. Override it with a compatible local tarball, GitHub repository or pub.dev package name. Use name@version for an exact Pub version.
- Custom templates can add missing runtime dependencies to the app's pubspec. Fuse resolves additions before discovering plugins. Existing app constraints take precedence. Use `--skip-dependency-update name,other_name` to exclude packages from the merge.
- Prebuild resolves Pub dependencies and asks Flutter to prepare SwiftPM or CocoaPods on macOS for iOS. Use `--no-install` to skip those steps. The CLI and config plugins must already resolve in Pub.

## Local development

```sh
dart pub get
./tool/smoke.sh
```

The smoke script creates a temporary Flutter app and checks plugin discovery, native generation, failure recovery, launcher artwork, deep links, entitlements and localization. Set `FUSE_SMOKE_BUILD=1` on a Mac with Android and Xcode toolchains to compile both generated projects.
