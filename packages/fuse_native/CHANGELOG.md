# Changelog

## 0.1.1

- **Breaking on Android:** the package is now `com.fuse.fuse_native`. If your Kotlin code uses `NativeContext`, import `com.fuse.fuse_native.NativeContext`.
- This version needs `fuse_cli` 0.1.1 or later. Update both, then run `dart run fuse_cli prebuild`.

## 0.1.0

- Call Swift and Kotlin functions from Dart with a `@NativeModule` contract.
- Show SwiftUI and Jetpack Compose views as a Flutter widget with a `@NativeView` contract.
