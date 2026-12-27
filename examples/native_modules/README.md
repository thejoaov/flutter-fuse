# Native modules example

A battery module in a local package, and a timer view. Both have Swift, Kotlin and web code.

This folder only has the files that a person writes. Create an app around them from the root of the repository:

```sh
flutter create --platforms=web --project-name=native_modules /tmp/native_modules
rm /tmp/native_modules/test/widget_test.dart
cp -R examples/native_modules/. /tmp/native_modules
cd /tmp/native_modules
flutter pub add fuse_native web 'battery:{path: modules/battery}' dev:fuse_cli
```

Run it in the browser:

```sh
dart run fuse_cli generate
flutter run -d chrome
flutter build web --wasm
```

Run it on a device:

```sh
dart run fuse_cli prebuild
flutter run
```
