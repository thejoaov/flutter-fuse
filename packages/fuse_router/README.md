# Fuse Router

Build Flutter navigation from files under `lib/app/`. Fuse Router owns route matching, stacks, tab history and restoration. It uses Flutter's `Router` and `Navigator` directly. The package includes native iOS and Android controls.

## Start with an app

Use Flutter 3.47 or newer with Dart 3.13 or newer. See the [getting started guide](https://thejoaov.github.io/flutter-fuse/en/docs/router/) and the [example](https://github.com/thejoaov/flutter-fuse/tree/main/examples/router).

```sh
flutter pub add fuse_router dev:fuse_router_generator
```

Create `lib/app/index.dart` and `lib/app/profile/[id].dart`. Each file should declare one public widget with an unnamed constructor. If several widgets are public, mark the page with `@fuse.Route()`. A screen can read its parameters from the constructor, the context or both.

```dart
import 'package:flutter/widgets.dart';
import 'package:fuse_router/fuse_router.dart' as fuse;

class Profile extends StatelessWidget {
  const Profile({
    super.key,
    required this.id,
    @fuse.Query() this.tab = 'overview',
  });

  final String id;
  final String tab;

  @override
  Widget build(BuildContext context) {
    final params = fuse.useLocalSearchParams(context);
    return Text('$id • $tab • ${params.getAll("tag").join(", ")}');
  }
}
```

Generate `lib/routes.g.dart` with `dart run fuse_router_generator`. Add `--watch` to watch for changes. The [Fuse CLI](https://pub.dev/packages/fuse_cli) also provides `dart run fuse_cli routes --watch` and runs the generator during `run:android`, `run:ios`, `build` and `generate`. Projects using `build_runner` can use the [builder](https://pub.dev/packages/fuse_router_builder) instead. Generation works without prebuild.

In `lib/main.dart`, pass the generated configuration to the app.

```dart
import 'package:flutter/widgets.dart';
import 'package:fuse_router/fuse_router.dart' as fuse;
import 'routes.g.dart';

void main() {
  runApp(fuse.FuseApp(
    routerConfig: fuseRouter,
    restorationScopeId: 'app',
  ));
}

void openProfile() {
  fuse.router.push<void>(Routes.profile(id: '0042', tab: 'posts'));
}
```

You can also pass `fuseRouter` to `MaterialApp.router`, `CupertinoApp.router` or `WidgetsApp.router`. `FuseApp` uses Cupertino on iOS and macOS. Use `FuseApp.material` or `FuseApp.cupertino` for a fixed style. App widgets still need their own Material or Cupertino ancestors.

Dart initializes globals lazily. Read the generated `fuseRouter` to register the primary instance before using `fuse.router` or the zero-argument `FuseApp()`. For isolated routers, use `createFuseRouter(initialLocation: '/profile/42')` and `fuse.useRouter(context)`. Dispose isolated instances when their host unmounts.

## Routes and layouts

| File under `lib/app/` | Public path or behavior |
| --- | --- |
| `index.dart` | `/` |
| `docs/new.dart` | `/docs/new` wins over dynamic segments |
| `docs/[id].dart` | One segment, supplied as a string |
| `docs/[...slug].dart` | One or more segments, supplied as an ordered list of strings |
| `(home,search)/profile/[id].dart` | Both groups own an independent instance at `/profile/42` |
| `_layout.dart` | A widget hosting the child routes |
| `+not-found.dart` | Fallback for unrecognized URLs |

Query arguments require `@fuse.Query()` and a nullable type or a default. A string reads the first value, a list reads all values. In a collision, `params['id']` reads the path and `params.query['id']` reads the query. `useGlobalSearchParams` follows the active URL.

In a layout, return `fuse.Stack()`, `fuse.Tabs()`, `fuse.NativeTabs()` or `fuse.Drawer()`. Use `fuse.Slot()` inside a custom wrapper. The generator detects the layout from its widget declaration. A top-level `const anchor = 'index';` in the layout defines a background destination for direct links.

```dart
const fuse.Tabs(children: [
  fuse.TabScreen(name: 'search', options: fuse.TabsOptions(title: 'Search')),
  fuse.TabScreen(name: 'profile/[id]', options: fuse.TabsOptions(href: null)),
])
```

Omitted screens remain available. A null href hides a button. A dynamic tab can supply a concrete href. Tapping the current tab returns to its root. Use `/(search)/profile/42` to select a group explicitly. The public URL omits the group.

Use `fuse.StackScreen` with `fuse.StackOptions` to set a title, modal presentation or `nativeToolbar: true`. A page may also render `fuse.NativeToolbar` directly. The plugin registers through Flutter. iOS uses UITabBar and UIToolbar. Android uses TabLayout and Toolbar. The web and experimental desktop targets use Flutter controls.

## Navigation

| Operation | Effect |
| --- | --- |
| `push<T>(href)` | Create an instance. Await its result or cancellation with null. |
| `back(result: value)` | Close the active route or delegate to its parent. A blocked attempt counts as handled. |
| `navigate(href)` | Reuse the nearest matching destination and replace its query, or push it. |
| `replace(href)` | Recreate the top entry, even at the same URL. |
| `dismissTo(href)` | Reuse a matching entry, otherwise replace the top entry. |
| `dismiss(n)`, `dismissAll()` | Stop at the innermost stack root or a blocked screen. |
| `setParams(changes)` | Patch the query. Null removes a key. Changing a path parameter recreates the page. |

Use Flutter's `PopScope` to protect drafts. Use `fuse.useFocusEffect(context, callback, dependencies: [id])` in a page's build method. Return cleanup from the callback. Give multiple effects in the same context distinct `key` values. Set `onlyWhenAppActive: true` to require the resumed lifecycle state.

## SwiftUI and Compose screens

Use `fuse_native: ^0.2.2` in dependencies and `fuse_cli: ^0.2.2` in dev dependencies. In an existing Flutter project run `dart run fuse_cli native setup` to preview changes, then repeat with `--apply`. Fuse prebuild installs the hooks automatically. Keep layouts in Dart. Place a SwiftUI view in `lib/app/search.swift` and a composable in `lib/app/search.kt`. Both implement `/search`. An optional `search.dart` handles platforms without a native implementation. A platform with no implementation omits this route. Check availability with `router.canOpen(Routes.search())`. Guards are evaluated on navigation.

See the [runnable example](https://github.com/thejoaov/flutter-fuse/tree/main/examples/native_routes) for query injection, typed results, focus and exit confirmation. During a pending access check, the router removes the native surface and its command channel. Reauthorization mounts a new surface. Persist unsaved data in the app if it must survive that step.

## Sessions and links

```dart
final account = fuse.Guard('(account)', redirectTo: '/login');
final config = fuse.setPrimaryRouter(createFuseRouter(guards: [account]));
// Pass config to the host. Update the guard when the session resolves.
account.update(fuse.Access.allowed, sessionKey: 'account-42');
```

Use the expanded file path or group prefix in a guard, without a leading slash or extension. A guard begins pending. A pending destination waits for authorization. Rechecking an authorized page hides it while retaining its state. Denial and identity changes clear protected history across tabs, including blocked pages. Choose a stable, non-secret identity string. The router saves paths, parameters and identity markers in restoration and browser state. Enforce authorization in the data service too.

Configure URL schemes and associated domains in the host projects or through [Fuse configuration](https://thejoaov.github.io/flutter-fuse/en/docs/configuration/). Domain association files belong on your site. For path URLs on web, call `usePathUrlStrategy()` before starting the app and serve the Flutter entry document for application paths. The example includes the Flutter web setup.

See the [v1 specification](https://github.com/thejoaov/flutter-fuse/blob/main/docs/router-spec.md) for the detailed contract and [validation notes](https://github.com/thejoaov/flutter-fuse/blob/main/docs/router-validation.md) for the tests.
