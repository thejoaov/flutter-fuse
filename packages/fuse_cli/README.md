<p>
  <img alt="Fuse" src="https://raw.githubusercontent.com/thejoaov/flutter-fuse/main/assets/icon.png" width="64" height="64">
</p>

# Fuse CLI

Generate the Android and iOS folders of a Flutter app from one config file and Dart plugins.

**[Read the documentation](https://thejoaov.github.io/flutter-fuse/)**

On Dart 3.10 or newer, start with the global launcher. For Dart 3.7 through 3.9, use `dart pub global activate fuse_cli`. For `dart install`, add the directory printed by Dart to PATH (`$DART_DATA_HOME/install/bin` when set). Pub defaults to `$HOME/.pub-cache/bin` on macOS and Linux and `%LOCALAPPDATA%\Pub\Cache\bin` on Windows.

```sh
dart install fuse_cli
fuse create my_app
cd my_app
fuse
```

Open **Home** for editing tips, try the flight controls in **Playground** or copy a CLI command from **Commands**. Start editing in `lib/app/index.dart`. The tabs live in `lib/app/_layout.dart`.

The app includes [three profiles](https://thejoaov.github.io/flutter-fuse/en/docs/profiles/), web and Fuse Router. Router requires Flutter 3.47 and Dart 3.13. Use `fuse create my_app --no-router` to keep the same tabs with local Flutter navigation. To set up an app manually, follow the steps below.

```sh
flutter pub add 'dev:fuse_cli@^0.2.4'
dart run fuse_cli init
```

Review the application IDs in `fuse.yaml`, then generate the native projects:

```sh
dart run fuse_cli prebuild --clean
```

Prebuild replaces the native projects you already have. If yours has native changes, follow [Use Fuse in an existing app](https://thejoaov.github.io/flutter-fuse/en/docs/existing-app/) first.

Next, see the [commands](https://thejoaov.github.io/flutter-fuse/en/docs/commands/) and what you can set in the [configuration](https://thejoaov.github.io/flutter-fuse/en/docs/configuration/).

## Versions

Use the same minor version of every Fuse package.
