# Changelog

## Web support

`fuse_cli` 0.2.1, `fuse_native` 0.2.1 and `fuse_widgets` 0.2.2:

- Implement a native module or view for the web in Dart, next to its Swift and Kotlin files. See [Support the web](https://thejoaov.github.io/flutter-fuse/en/docs/native-modules/web/).
- Check `isSupported` on a generated class before you use it on a platform that may have no code for it.
- `fuse_widgets` does nothing on the web, without a message in the console.

## 0.2.0

- **Breaking on Android:** rename the packages of `fuse_native` and `fuse_widgets` to `com.fuse.fuse_native` and `com.fuse.fuse_widgets`. This removes the widgets drawn in Flutter that people already have on the home screen. See [Move from 0.1 to 0.2](https://thejoaov.github.io/flutter-fuse/en/docs/versions/#move-to-0-2).
- Fix release builds with a Glance widget, which closed on launch with Android Gradle Plugin 9.

## 0.1.0

- Write Swift and Kotlin next to your Dart code with the new `fuse_native` package. Fuse generates the Dart class or widget, compiles the native files and connects them. See the [native modules guide](https://thejoaov.github.io/flutter-fuse/en/docs/native-modules/).
- Keep native code in local packages, such as `modules/battery`, without a podspec, `build.gradle` or plugin class.
- Add `fuse generate`, which updates the generated code after a contract changes.
- Change the version policy. Packages of the same minor version now work together, and each one can release its own patches. Prebuild and `fuse doctor` warn about packages of another minor.

## 0.0.5

- Show a sample of each widget in the widget gallery with the `preview` option of `fuse_widgets`. See the [package changelog](packages/fuse_widgets/CHANGELOG.md).

## 0.0.4

- Draw home screen widgets in Flutter with `fuse_widgets`, or point at a Swift or Kotlin file, per platform. This breaks the 0.0.3 widget format. See the [package changelog](packages/fuse_widgets/CHANGELOG.md).

## 0.0.3

- Add the `fuse_widgets` plugin, which attaches home screen widget code to the generated Android and iOS projects.
- Add `example/main.dart` to both `fuse_cli` and `fuse_plugin_sdk` packages.
- Widen dependency constraints to support latest stable `package_config` (`3.x`), `toml` (`0.18.x`) and `xml` (`7.x`) while remaining compatible with older Dart SDKs (`>=3.7.0`).
- Replace `xml` deprecated/removed namespace helpers with cross-version `namespacedAttribute` and `usesPermissionElement` helpers backed by `XmlBuilder`.

## 0.0.2

- Preserve Flutter's native version and build number placeholders (`flutter.versionName`, `flutter.versionCode`, `$(FLUTTER_BUILD_NAME)`, `$(FLUTTER_BUILD_NUMBER)`) when `version`, `ios.version`, `android.versionCode` and `ios.buildNumber` are omitted from Fuse config, so `pubspec.yaml` and `--build-name` / `--build-number` continue to work in CI, EAS Build and Fastlane.
- Document omitted vs explicit version and build number behavior in `README.md` and `docs/configuration.md`.
- Add Fuse brand icons, wordmark and monogram assets to the repository and package READMEs.

## 0.0.1

- Generate Android and iOS projects from the selected Flutter SDK.
- Resolve YAML, TOML, JSON and typed Dart configuration.
- Configure URL schemes and interface orientation on Android and iOS.
- Execute project-local Dart plugins with structured, dangerous and finalized mods.
- Inspect configuration and supported mod results without generating projects.
- Add a project-local executable and a launcher that delegates to the app's version.
- Keep previous native directories available for recovery after a failed clean prebuild.
- Respect project-local SDK settings and warn on unknown static config keys.
