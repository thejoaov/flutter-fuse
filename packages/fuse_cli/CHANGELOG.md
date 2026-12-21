# Changelog

## 0.0.2

- Preserve Flutter's native version and build number placeholders (`flutter.versionName`, `flutter.versionCode`, `$(FLUTTER_BUILD_NAME)`, `$(FLUTTER_BUILD_NUMBER)`) when `version`, `ios.version`, `android.versionCode` and `ios.buildNumber` are omitted, instead of falling back to `pubspec.yaml` or literal defaults.
- Add Fuse brand icon to the package README.

## 0.0.1

- Generate Android and iOS projects from the selected Flutter SDK.
- Resolve YAML, TOML, JSON and typed Dart configuration.
- Configure URL schemes and interface orientation on Android and iOS.
- Execute project-local Dart plugins with structured, dangerous and finalized mods.
- Inspect configuration and supported mod results without generating projects.
- Add a project-local executable and a launcher that delegates to the app's version.
- Keep previous native directories available for recovery after a failed clean prebuild.
- Respect project-local SDK settings and warn on unknown static config keys.
