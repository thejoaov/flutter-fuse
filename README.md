<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/logo-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="assets/logo-light.svg">
    <img alt="Fuse" src="assets/logo-light.svg" height="48">
  </picture>
</p>

Generate the Android and iOS folders for your Flutter app from configuration and Dart plugins.

Fuse was inspired by Expo Prebuild and aims to match its SDK 58 features wherever they apply to Flutter.

**[Read the documentation](https://thejoaov.github.io/flutter-fuse/)**, in English and Portuguese.

## Quick start

Check your SDK with `flutter --version` first. The default starter includes Fuse Router, which requires Flutter 3.47 or newer with Dart 3.13 or newer. Fuse is tested with Flutter 3.47 and 3.50. To try the starter without Router, run `fuse create my_app --no-router` instead. See [Versions and compatibility](https://thejoaov.github.io/flutter-fuse/en/docs/versions/) for details.

On Dart 3.10 or newer, install the global launcher with `dart install fuse_cli`. For Dart 3.7 through 3.9, use `dart pub global activate fuse_cli` instead. Add the executable directory printed by Dart to PATH (`$DART_DATA_HOME/install/bin` for the new installer when set, or the Pub cache's `bin` directory for global activation). Pub defaults to `$HOME/.pub-cache/bin` on macOS and Linux and `%LOCALAPPDATA%\Pub\Cache\bin` on Windows.

```sh
dart install fuse_cli
# Add the printed executable directory to PATH before continuing.
fuse --version
fuse create my_app
cd my_app
fuse
```

Open **Home** for editing tips, try the flight controls in **Playground** or copy a CLI command from **Commands**. Start editing in `lib/app/index.dart`. The tabs live in `lib/app/_layout.dart`.

The app includes [three profiles](https://thejoaov.github.io/flutter-fuse/en/docs/profiles/), web and optional Fuse Router. Android builds need the Android toolchain, and iOS builds need macOS with Xcode. Run `flutter doctor` to check your setup.

## Try prebuild without Router

To see what Fuse generates without installing a global launcher or adding Router, start with a disposable Flutter app.

```sh
flutter create --platforms=web fuse_demo
cd fuse_demo
flutter pub add 'dev:fuse_cli@^0.2.4'
dart run fuse_cli init
```

Review the application IDs in `fuse.yaml`, then generate Android from that configuration. **Prebuild replaces native projects; for an existing app with native changes, first follow [Use Fuse in an existing app](https://thejoaov.github.io/flutter-fuse/en/docs/existing-app/) on a clean branch.**

```sh
dart run fuse_cli prebuild --clean --platform android
```

Open `android/app/src/main/AndroidManifest.xml` and check the application's label. Change `name` in `fuse.yaml` to `Fuse Demo`, run the same prebuild command again and check that the label changed without editing the generated manifest. On macOS, use `--platform ios` for iOS and check `ios/Runner/Info.plist`. Generating the native files is not a device build.

## What you can do

- [Navigate by file path](packages/fuse_router) with typed URLs, protected screens and native tabs.
- [Mix Flutter, SwiftUI and Compose screens](examples/native_routes) under `lib/app/` with the same navigation stack.
- [Configure both platforms](https://thejoaov.github.io/flutter-fuse/en/docs/configuration/) in one file: name, icon, splash, permissions, links and build settings.
- [Add home screen widgets](https://thejoaov.github.io/flutter-fuse/en/docs/widgets/) drawn in Flutter, or written in Swift and Kotlin.
- [Add Live Activities](https://thejoaov.github.io/flutter-fuse/en/docs/live-activities/) with local timers and actions on the lock screen.
- [Call Swift and Kotlin](https://thejoaov.github.io/flutter-fuse/en/docs/native-modules/) from files next to your Dart code, with a [web version](https://thejoaov.github.io/flutter-fuse/en/docs/native-modules/web/) in Dart.
- [Run your tests faster](https://thejoaov.github.io/flutter-fuse/en/docs/testing/) with `fuse test` and the experimental `fuse_test`.
- [Change any native file](https://thejoaov.github.io/flutter-fuse/en/docs/plugins/) with a Dart plugin.

## Packages

| Package | Purpose |
| --- | --- |
| [`fuse_cli`](packages/fuse_cli) | Runs the launcher, development session, build profiles and native generation. |
| [`fuse_router`](packages/fuse_router) | File-based routing and native navigation controls. |
| [`fuse_router_generator`](packages/fuse_router_generator) | CLI and shared Dart code generator. |
| [`fuse_router_builder`](packages/fuse_router_builder) | Optional build_runner integration. |
| [`fuse_widgets`](packages/fuse_widgets) | Home screen widgets. |
| [`fuse_live_activities`](packages/fuse_live_activities) | Local Live Activities and Android Live Updates. |
| [`fuse_native`](packages/fuse_native) | Swift and Kotlin next to your Dart code. |
| [`fuse_plugin_sdk`](packages/fuse_plugin_sdk) | The API for config plugins. |
| [`fuse_test`](packages/fuse_test) | Experimental native runner for `fuse test`. |

Packages of the same minor version work together. See [Versions and compatibility](https://thejoaov.github.io/flutter-fuse/en/docs/versions/) for the supported Flutter versions.

## Examples

- [CI cache](examples/ci/native-cache.yml), using actions/cache directly on Android and iOS. The [composite Action](.github/actions/native-cache/action.yml) is also available.
- [Router](examples/router), with a shared profile and separate tab histories.
- [Camera](examples/camera), with a config plugin.
- [Widgets](examples/widgets), drawn in Flutter.
- [Tea timer](packages/fuse_live_activities/example), with a Live Activity and both Android layouts.
- [Native modules](examples/native_modules), with a function and a view, on iOS, Android and the web.

## Local development

```sh
dart pub get
./tool/smoke.sh
./tool/profile_smoke.sh
```

The smoke script creates a temporary Flutter app and checks plugin discovery, native generation, failure recovery, launcher artwork, deep links, entitlements and localization. Set `FUSE_SMOKE_BUILD=1` on a Mac with Android and Xcode toolchains to compile both generated projects.

The profile smoke test generates two checkouts, restores both platforms, switches profiles, checks manual edits and tests plugins in separate environments.

To try a checkout before its packages reach pub.dev, run `dart pub get` in the repository and define this shell function there. It uses the workspace's package resolution. A starter created this way points at the local CLI and SDK in `pubspec_overrides.yaml`.

```sh
fuse_repo=$PWD
fuse_checkout() {
  dart --packages="$fuse_repo/.dart_tool/package_config.json" \
    "$fuse_repo/packages/fuse_cli/bin/fuse_cli.dart" "$@"
}
fuse_checkout --version
```

The documentation is in [`apps/docs`](apps/docs). Every page has an English file and a Portuguese one.

```sh
cd apps/docs
pnpm install
pnpm dev
```
