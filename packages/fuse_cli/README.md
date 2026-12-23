<p>
  <img alt="Fuse" src="https://raw.githubusercontent.com/thejoaov/flutter-fuse/main/assets/icon.png" width="64" height="64">
</p>

# Fuse CLI

Generate Flutter native projects from app configuration and Dart plugins.

Add `fuse_cli` as a development dependency in a Flutter app and run `flutter pub get`. Run `dart run fuse_cli init` to create a config and `dart run fuse_cli prebuild` to generate Android and iOS. Use `dart run fuse_cli --help` for all commands.

Prebuild regenerates the selected projects by default. Save changes from existing native directories before running the command. Use `--no-clean` for incremental updates and `--platform android` or `--platform ios` for a single target.

`generate` updates the code of native modules after a `*.native.dart` contract changes. See the [native modules guide](https://github.com/thejoaov/flutter-fuse/blob/main/docs/native-modules.md).

`build <apk|appbundle|ios|ipa>`, `run:android` and `run:ios` generate missing native projects before invoking Flutter. Place Flutter arguments after `--`.

Dart configuration imports `package:fuse_cli/config.dart`. Plugins can use `fuse_plugin_sdk` directly.
