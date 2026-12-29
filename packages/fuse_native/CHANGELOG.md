# Changelog

## Unreleased

- Support recoverable platform view creation failures through `NativeViewHost.onError`. The router uses this to retry the same screen.

## 0.2.1

- Implement a module or a view for the web in Dart, in a `*.web.dart` file next to its contract. Turn it on with `@NativeModule(web: true)` or `@NativeView(web: true)`. It works in JavaScript and WebAssembly builds, and needs `fuse_cli` 0.2.1.
- Errors of the browser arrive as a `PlatformException`, like the ones of Swift and Kotlin. Read them inside a module with `browserFailure`, from `package:fuse_native/web.dart`.
- Catch a module without code for the platform with `on Exception`. The error is still an `UnsupportedError`.

## 0.2.0

- **Breaking on Android:** the package is now `com.fuse.fuse_native`. If your Kotlin code uses `NativeContext`, import `com.fuse.fuse_native.NativeContext`.
- Use `^0.2.0` for every Fuse package, then run `dart run fuse_cli prebuild`.

## 0.1.0

- Call Swift and Kotlin functions from Dart with a `@NativeModule` contract.
- Show SwiftUI and Jetpack Compose views as a Flutter widget with a `@NativeView` contract.
