<p>
  <img alt="Fuse" src="https://raw.githubusercontent.com/thejoaov/flutter-fuse/main/assets/icon.png" width="64" height="64">
</p>

# Fuse CLI

Generate the Android and iOS folders of a Flutter app from one config file and Dart plugins.

**[Read the documentation](https://thejoaov.github.io/flutter-fuse/)**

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

Next, see the [commands](https://thejoaov.github.io/flutter-fuse/en/docs/commands/) and what you can set in the [configuration](https://thejoaov.github.io/flutter-fuse/en/docs/configuration/).

## Versions

Use the same minor version of every Fuse package.
