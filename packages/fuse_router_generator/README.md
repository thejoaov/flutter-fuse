# Fuse Router generator

Add this package as a development dependency of an app using [Fuse Router](https://pub.dev/packages/fuse_router). Run from the Flutter package root.

```sh
dart run fuse_router_generator
dart run fuse_router_generator --watch
```

The generator reads Dart, SwiftUI and Compose declarations under `lib/app/` and writes `lib/routes.g.dart`. The output exports `routeManifest`, `fuseRouter`, `createFuseRouter()` and typed `Routes` helpers. Store shared code in `_components/` at any depth. The generator skips those folders when declaring destinations. Swift and Kotlin screens need the [native setup](https://github.com/thejoaov/flutter-fuse/tree/main/examples/native_routes). Use an unnamed constructor with named parameters. The generator recognizes public classes extending types whose names end in `Widget`. Mark other widget subclasses or disambiguate multiple candidates with `@fuse.Route()`.

Use `String` for path parameters and `List<String>` for catch-all parameters. Mark query parameters with `@fuse.Query()` and make them nullable or supply defaults. The generator reports invalid constructors and selects the alphabetically first file with a warning for equivalent paths in a group.

The CLI and [optional builder](https://pub.dev/packages/fuse_router_builder) call the same `generateRoutes` function.
