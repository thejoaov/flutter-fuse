<p>
  <img alt="Fuse" src="https://raw.githubusercontent.com/thejoaov/flutter-fuse/main/assets/icon.png" width="64" height="64">
</p>

# Fuse CLI

Generate the Android and iOS folders of a Flutter app from one config file and Dart plugins.

**[Read the documentation](https://thejoaov.github.io/flutter-fuse/)**

```sh
flutter pub add 'dev:fuse_cli@^0.2.0'
dart run fuse_cli init
```

Review the application IDs in `fuse.yaml`, then generate the native projects:

```sh
dart run fuse_cli prebuild
```

Prebuild replaces the native projects you already have. If yours has native changes, follow [Use Fuse in an existing app](https://thejoaov.github.io/flutter-fuse/en/docs/existing-app/) first.

Next, see the [commands](https://thejoaov.github.io/flutter-fuse/en/docs/commands/) and what you can set in the [configuration](https://thejoaov.github.io/flutter-fuse/en/docs/configuration/).

## Versions

Use the same minor version of every Fuse package.
