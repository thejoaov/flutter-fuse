# Changelog

## 0.2.4

- Give new apps Home, Playground and Commands tabs with light and dark themes. Use Fuse Router by default or local navigation with `--no-router`.
- Add the global launcher, create, start, install, JSON diagnostics, build profiles, managed variants, native fingerprints and an optional CI cache.

## 0.2.3

- Add `fuse test`, which runs the tests of a Flutter package. It offers to add the experimental `fuse_test`, a native runner that keeps compiled code between runs, and uses `flutter test` without it. Pass files or folders to run only those, choose tests with `--name`, `--plain-name` and tags, and configure the runner with the `tests` key of the Fuse config.

## 0.2.2

- Isolate Kotlin routes and components without an explicit package so private class and object names can repeat. Import shared components and use the router generator's package for inline contracts.

- Compile Swift routes, components and modules in separate files so `private` and `fileprivate` helpers can reuse names across files. Rerun `fuse native setup --apply` or prebuild to update existing projects.

- Add `fuse native setup` for existing iOS and Android projects. Use `--apply` to install the same build-time sync as prebuild. Generate registrations for SwiftUI and Compose routes alongside module and view contracts.

- Add `fuse routes` and `fuse routes --watch`. Generate file-based routes during development when the app uses the Fuse Router generator.

## 0.2.1

- Use the `*.web.dart` file next to a contract with `web: true` on the web. It needs `fuse_native` 0.2.1.
- Add `isSupported` to every generated module and view. It says whether they have code for the platform the app runs on.

## 0.2.0

- Generate Kotlin code for the new Android package of `fuse_native` 0.2.0.
- Use `^0.2.0` for every Fuse package.

## 0.1.0

- Find `*.native.dart` contracts of `fuse_native` in the app and its local packages, and generate the Dart, Swift and Kotlin code that connects them.
- Add `fuse generate`, which updates that code without recreating the native projects.
- Warn in `prebuild` and `doctor` when a Fuse package has another minor version.
- Packages of the same minor version now work together, and each one can release its own patches.

## 0.0.5

- Release in lockstep with `fuse_widgets` 0.0.5.

## 0.0.4

- Release in lockstep with `fuse_widgets` 0.0.4.

## 0.0.3

- Add `example/main.dart` demonstrating a typed `fuse.config.dart` plugin configuration.
- Support latest stable `package_config` (`>=2.2.0 <4.0.0`), `toml` (`>=0.16.0 <0.19.0`) and `xml` (`>=6.5.0 <8.0.0`).
- Use cross-version XML namespace lookup and `XmlBuilder` for `<uses-permission>` elements so both `xml 6.x` and `7.x` work without deprecation warnings.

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
