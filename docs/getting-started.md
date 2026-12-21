<p>
  <a href="../README.md">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="../assets/monogram-dark.svg">
      <source media="(prefers-color-scheme: light)" srcset="../assets/monogram-light.svg">
      <img alt="Fuse" src="../assets/monogram-light.svg" height="32">
    </picture>
  </a>
</p>

# Getting started

Fuse generates the Android and iOS projects of a Flutter app from configuration and Dart plugins. This guide installs Fuse 0.0.3 from pub.dev in a fresh Flutter app.

## Set up a Flutter app

Install a Flutter SDK and check the toolchain for the platform you plan to build. Fuse is tested with Flutter 3.47 and 3.50. Android builds require the Android toolchain. iOS builds require macOS and Xcode.

Create a Flutter app and add Fuse as a development dependency.

```sh
flutter doctor
flutter create --platforms=android,ios fuse_demo
cd fuse_demo
flutter pub add 'dev:fuse_cli@^0.0.3'
```

## Generate the native project

```sh
dart run fuse_cli doctor
dart run fuse_cli init
```

`init` writes `fuse.yaml` with an app name and platform identifiers based on the Pub package name. Before shipping an app, set `android.package` and `ios.bundleIdentifier` to the IDs you intend to use.

Replace the generated config with the example below, or edit its `name` and keep the generated IDs for this demo.

```yaml
name: Fuse Demo
android:
  package: dev.example.fusedemo
ios:
  bundleIdentifier: dev.example.fusedemo
```

Generate Android and inspect the resolved configuration.

```sh
dart run fuse_cli prebuild --platform android
dart run fuse_cli config --type prebuild --json
```

The prebuild writes `android/` using the selected Flutter SDK. On macOS, use `--platform ios` to generate `ios/`. The default platform selection is `all`.

## Build or run

```sh
dart run fuse_cli build apk -- --debug
```

Arguments after `--` are passed to Flutter. The APK is written to `build/app/outputs/flutter-apk/app-debug.apk`. Use `build appbundle` for an Android app bundle, or `build ios` and `build ipa` for iOS builds on macOS.

To run the app, connect an Android device or start an emulator.

```sh
flutter devices
dart run fuse_cli run:android -d DEVICE_ID
```

Replace `DEVICE_ID` with the ID reported by Flutter. Use `run:ios` for an iOS device or simulator. You can omit `-d` when Flutter reports exactly one supported device for the selected platform.

`build` and `run` generate the selected native project if its directory is missing. They reuse existing native projects. After editing `fuse.yaml` or a plugin, run `prebuild` explicitly to apply the change to an existing native project.

## Find the selected SDK

`dart run fuse_cli doctor` reports the Flutter and Dart executables, the config file and the app's Pub resolution. Fuse uses `FUSE_FLUTTER` when set, then checks the app's FVM link and its own Flutter entry in `.tool-versions` before falling back to `PATH`. Run the local Dart command with the SDK that matches the app.

For an app with existing native customizations, start with [Adopt Fuse in an existing app](adopting-fuse.md). To change this example, see the [configuration reference](configuration.md) and [plugin guide](writing-plugins.md).

## Use a source checkout

When working on Fuse itself, point the app's `pubspec.yaml` at your checkout. This example assumes the app and `flutter-fuse/` are sibling directories. Merge these entries into the app's existing dependency sections.

```yaml
dev_dependencies:
  fuse_cli:
    path: ../flutter-fuse/packages/fuse_cli

dependency_overrides:
  fuse_plugin_sdk:
    path: ../flutter-fuse/packages/fuse_plugin_sdk
```

Run `flutter pub get` in the app to resolve the checkout.
