# SwiftUI and Compose routes

The profile at `/profile/0042` is implemented in three files under [lib/app/profile](lib/app/profile). The router uses SwiftUI on iOS, Compose on Android and Flutter on the web. Only iOS shows Search. Only Android shows Settings.

## Run from this directory

Use the Flutter and Dart versions required by [Fuse Router](../../packages/fuse_router). Create the platform folders once in this example, which uses local dependencies.

```sh
flutter create --no-pub --platforms=ios,android,web --project-name fuse_integration .
flutter pub get
dart run fuse_cli native setup
dart run fuse_cli native setup --apply
flutter run
```

If your project uses Fuse prebuild, `dart run fuse_cli prebuild` installs the same hooks. To target one existing project, append `--platform ios` or `--platform android` to setup. The preview leaves the project files unchanged. The iOS hook runs before Flutter's Xcode build phase. Android uses the `fuseNativeSync` task before compilation. Both invoke `dart run fuse_cli native sync` for the selected platform. A normal mobile build picks up additions, renames and removals. Rebuild after native edits. To update just the Dart manifest, including before an independent web build, run `dart run fuse_cli routes` or use the builder.

## Try the round trip

1. Open the profile. Check the leading zeros, default tab and repeated tags.
2. Choose **Select city** to open Flutter and select Fortaleza. The profile receives that result.
3. Choose **Select in SwiftUI** or **Select in Compose** and select Recife on the next native screen.
4. Choose **Lock exit**, then **Return to Flutter**. **Confirm exit** retries the original operation with the chosen city. The home screen displays the result.

## Write a screen

- Declare one accessible SwiftUI `struct …: View` or top-level Kotlin `@Composable` function. To select among several, put `// @FuseRoute` just before the declaration and its annotations. Use `_components/` for shared files and native contracts. Keep `_layout.dart` in Dart.
- Each Kotlin file without a `package` under `lib/app/` gets its own package in the build copy. Two screens can both declare `private data class UiState` and `private object Defaults`. Fuse imports the router API and unpackaged `_components/` helpers automatically. Put shared declarations there and give them `internal` or public visibility.
- Explicit Kotlin packages retain their names and imports. Use `import com.fuse.fuse_native.generated.*` for the router API and give shared helpers an explicit package when importing them from an explicit package. Top-level classes and objects in the same explicit package still need distinct names.
- Swift files share the app module and retain their own file scope. Two screens can each define a `private struct Row` or a `fileprivate func label()`. Types visible across the module still need distinct names. When upgrading a project configured with the previous single-file generator, rerun `dart run fuse_cli native setup --apply` or regenerate the project with prebuild once.
- A path argument named `id` is a string. A catch-all receives a string list. Only `@FuseQuery` parameters are injected from the query. Make them nullable or provide a default. Read `router.params["id"]`, `router.query["id"]`, `router.params.getAll("tag")` or `router.path` through the environment or composition local. The path wins in the combined view.
- Use `router.push(href)` to open a destination. Pass a completion callback for errors. Use Swift `try await router.push(href, as: String.self)` or Kotlin `router.pushForResult<String>(href)` for a result. Return it with `router.back(result: value)` in Swift or `router.back(result = value)` in Kotlin. Closing without a value yields nil or null. Handle `unfocused`, `rejected`, `cancelled` and `typeMismatch` separately. Cancelling the waiting task leaves the destination open.
- The context exposes `focused`, `active`, `padding` and `keyboard`. Insets are in logical pixels, ordered left, top, right, bottom on Android. Use `.fuseFocusEffect` or `FuseFocusEffect` with dependencies and optional `onlyWhenAppActive`. Return cleanup from the effect. Local presentations keep focus unless you opt into `.fuseSuspendFocus` or `FuseSuspendFocus`.
- Use `.fuseCanPop` or `FuseCanPop` for forms. A blocked exit delivers a single-use attempt. Losing focus or changing session invalidates it. Treat `pending` as a possible remount. You can set `fuseRouter.nativeRouteErrorBuilder` to render a creation error and a retry action.

Run [the integration fixture](../../tool/native_routes/run.sh) with a device ID from the repository root. It creates an isolated Flutter app with a module, a view and native routes and checks setup idempotence before running the integration test.

```sh
./tool/native_routes/run.sh -d DEVICE_ID
```
