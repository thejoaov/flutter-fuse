<p>
  <a href="../README.md">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="../assets/monogram-dark.svg">
      <source media="(prefers-color-scheme: light)" srcset="../assets/monogram-light.svg">
      <img alt="Fuse" src="../assets/monogram-light.svg" height="32">
    </picture>
  </a>
</p>

# Configuration reference

Put the configuration files next to the app's `pubspec.yaml`. The following rules describe the Fuse 0.0.5.

## File selection and defaults

Fuse looks for `fuse.yaml`, `fuse.yml`, `fuse.toml`, and `fuse.json` in that order and selects the first file it finds. Fields come from that one static file. If `fuse.config.dart` is present, its synchronous `configure` function receives the resolved static values and returns the configuration for the run.

| Setting | Default when omitted |
| --- | --- |
| `name` | The Pub package name in `pubspec.yaml`. |
| `version` | Preserves Flutter's native placeholders (`flutter.versionName` on Android and `$(FLUTTER_BUILD_NAME)` on iOS) so `pubspec.yaml` and `--build-name` keep working. Set an explicit version string to write a literal value to both platforms. |
| `ios.version` | Falls back to `version` when set; otherwise preserves `$(FLUTTER_BUILD_NAME)` in `Info.plist`. |
| `android.versionCode` | Preserves `flutter.versionCode` in Gradle so `pubspec.yaml` and `--build-number` keep working. Set an explicit positive integer to override it. |
| `ios.buildNumber` | Preserves `$(FLUTTER_BUILD_NUMBER)` in `Info.plist` so `pubspec.yaml` and `--build-number` keep working. Set an explicit string to override it. |
| `platforms` | Android and iOS. The `--platform` option selects a platform for an invocation. |
| `orientation` | The native project's settings. Set `default`, `portrait` or `landscape` explicitly to configure it. |
| `android.package` and `ios.bundleIdentifier` | `init` writes suggested IDs. Supply explicit IDs for the platforms you generate in CI. An interactive prebuild prompts for missing IDs. |

The following examples express the same settings. Choose one file format.

### YAML

```yaml
name: Fuse Demo
scheme: fusedemo
android:
  package: dev.example.fusedemo
ios:
  bundleIdentifier: dev.example.fusedemo
```

### TOML

```toml
name = "Fuse Demo"
scheme = "fusedemo"

[android]
package = "dev.example.fusedemo"

[ios]
bundleIdentifier = "dev.example.fusedemo"
```

### JSON

```json
{
  "name": "Fuse Demo",
  "scheme": "fusedemo",
  "android": {"package": "dev.example.fusedemo"},
  "ios": {"bundleIdentifier": "dev.example.fusedemo"}
}
```

## Common fields

| Area | Fields |
| --- | --- |
| App metadata | `name`, `version`, `scheme`, `orientation`, `platforms` and `extra`. `scheme` accepts a string or a list. Add platform-specific schemes with `android.scheme` or `ios.scheme`. |
| Android | `package`, `versionCode`, `permissions`, `blockedPermissions`, `intentFilters`, `allowBackup`, `predictiveBackGestureEnabled`, `softwareKeyboardLayoutMode` and `googleServicesFile`. Permissions accept short names such as `CAMERA` or qualified names. |
| iOS | `bundleIdentifier`, `buildNumber`, `version`, `target`, `appleTeamId`, `infoPlist`, `entitlements`, `associatedDomains`, `privacyManifests`, `googleServicesFile`, `deploymentTarget`, `supportsTablet`, `isTabletOnly`, `requireFullScreen`, `usesNonExemptEncryption` and `userInterfaceStyle`. |
| Artwork | `icon`, `splash` and `primaryColor`. Android supports `android.icon`, `android.adaptiveIcon` and `android.splash`. iOS supports `ios.icon` and `ios.splash`. `splash.resizeMode` accepts `contain` and `cover` on iOS and also `native` on Android. The default resize mode is `contain`. |
| Localization | `locales` maps language tags to objects or to app-relative JSON files. Set `android.app_name` and `ios.CFBundleDisplayName` for a translated launcher name. Use `android` for Android string keys and `ios.Localizable.strings` for iOS app strings. |
| Plugins | `plugins` lists explicit registrations. `autolinking.exclude` lists native Pub packages to skip during automatic discovery. See [Writing plugins](writing-plugins.md). |

App-relative artwork and asset paths resolve from the Flutter app directory. Keep any files your config references with the app so another checkout can regenerate the same projects.

### Native build settings

| Section | Supported fields |
| --- | --- |
| `buildProperties.android` | `minSdkVersion`, `targetSdkVersion`, `compileSdkVersion`, `buildToolsVersion`, `enableMinifyInReleaseBuilds`, `enableShrinkResourcesInReleaseBuilds`, `extraProguardRules` and `extraMavenRepos`. SDK levels are positive integers. Maven repositories are configured by URL. |
| `buildProperties.ios` | `deploymentTarget`, `useFrameworks` (`static` or `dynamic`) and `extraPods`. Each additional pod needs a `name`. |

## Dynamic configuration and environment

Use `copyWith` to change a value while carrying the static config into the result.

```dart
import 'dart:io';

import 'package:fuse_cli/config.dart';

FuseConfig configure(FuseConfigContext context) {
  return context.config.copyWith(
    name: Platform.environment['FUSE_APP_NAME'] ?? context.config.name,
  );
}
```

For example, a `.env.local` file can set `FUSE_APP_NAME="Fuse Demo Local"`. Read environment values from Dart when you want them to drive the config.

Fuse loads `.env`, `.env.<mode>`, `.env.local` and `.env.<mode>.local` in that order. Later files override earlier files. An existing process environment variable takes precedence over all four. `build` defaults to `production`. `prebuild`, `config` and `run` default to `development`. Set `FUSE_ENV` to `development`, `production` or `test`. Test mode skips `.env.local`. Set `FUSE_NO_DOTENV=1` to skip dotenv loading.

## Inspect the result

```sh
dart run fuse_cli config --type public --json
dart run fuse_cli config --type prebuild --json
dart run fuse_cli config --type introspect --json
```

| View | Result |
| --- | --- |
| `public` | Resolved configuration with selected native fields and plugin registrations omitted. |
| `prebuild` | Configuration after plugin registration, with a summary of registered mods. |
| `introspect` | The prebuild view plus results from providers that support inspection. Fuse evaluates those providers without writing native projects. |

Use `--full` when you need project metadata and config paths. Keep credentials out of `extra` and plugin options when sharing printed config output. The public view can still contain values supplied by the app.
