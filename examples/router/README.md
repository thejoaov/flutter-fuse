# Router example

Run from this directory with Flutter 3.47 or newer.

```sh
flutter pub get
dart run fuse_router_generator
flutter test
```

To run the app, generate the desired platform hosts in a fresh copy of the example with `flutter create --platforms=android,ios,web --project-name=fuse_router_example .`. Keep the relative package paths pointing to this checkout. Then use `flutter run`. For a web deployment, configure a fallback to `index.html` on route requests.

Open profile 42 from Home. Switch to Search, enter a query, and open the same profile. Posts changes its query string. The two groups have independent stacks. Tapping the active tab returns to its root.

See the [router guide](../../packages/fuse_router) and [validation instructions](../../docs/router-validation.md).
