# Fuse Router builder

Add `fuse_router_builder` and `build_runner` as development dependencies of an app using [Fuse Router](https://pub.dev/packages/fuse_router). Run `dart run build_runner build` once or `dart run build_runner watch` during development.

The builder reads Dart, Swift and Kotlin screens in `lib/app/` and writes `lib/routes.g.dart` with the [shared generator](https://pub.dev/packages/fuse_router_generator). Run one watcher at a time. Apps with [native screens](https://github.com/thejoaov/flutter-fuse/tree/main/examples/native_routes) also need `fuse_native` and the Xcode and Gradle setup. The mobile build hooks use the same generator for route registration and skip rewriting identical Dart output.

When testing from this checkout, point the builder dependency at the local package and add a dependency override for the local `fuse_router_generator`. See [the paired integration test](https://github.com/thejoaov/flutter-fuse/blob/main/tool/test_router_generation.sh).
