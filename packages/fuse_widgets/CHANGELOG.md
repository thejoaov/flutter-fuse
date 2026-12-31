# Changelog

## 0.2.3

- Declare native inputs for managed prebuilds.

## 0.2.2

- Do nothing on the web, without the "Root isolate not identifiable" message in the console.

## 0.2.1

- Send data from Dart to widgets in Swift, Kotlin and Java with `FuseWidgetData` and the `data` option. One update reloads every widget that reads it, and `later` schedules changes with the app closed.
- Handle buttons of native widgets in Dart. A widget keeps each tap with `send`, shows the result at once with `change`, and the app gets it from `listen`, also after it was closed.
- Put all the iOS widgets in one extension with `iosBundle`.

## 0.2.0

- **Breaking on Android:** the package is now `com.fuse.fuse_widgets`. Widgets drawn in Flutter leave the home screen when people update the app, and they have to add them again. Widgets in Kotlin or Java stay.
- Fix release builds with a Glance widget, which closed on launch with Android Gradle Plugin 9.
- Use `^0.2.0` for every Fuse package, then run `dart run fuse_cli prebuild`.

## 0.1.0

- Use the native source support of `fuse_plugin_sdk`. Widgets and their configuration do not change.
- Packages of the same minor version now work together, and each one can release its own patches.

## 0.0.5

- Show a sample of each widget in the widget gallery with the `preview` option, on iOS and Android.
- On Android 15 and later, a widget with a `preview` shows its last drawing in the widget picker. `clear` brings the sample back.

## 0.0.4

- Draw home screen widgets in Flutter with `FuseWidget`. The app renders them as images for each size, in light and dark.
- Choose the source of each platform with `ios` and `android`. A `.dart` file is drawn in Flutter. Swift, Kotlin and Java files are compiled where they are. A platform without a source gets no widget.
- **Breaking:** `path` and the `ios/` and `android/` folder layout are gone. Give each widget a `name` and point `ios` and `android` at its files. See the README for the steps.
- **Breaking:** the package is a Flutter plugin now and needs Flutter 3.29 or later.

## 0.0.3

- Attach WidgetKit extensions and Android app widgets from folders in the app.
- Run `home_widget_cli` on a Dart schema after each prebuild.
- Follow the version of `fuse_cli` and `fuse_plugin_sdk`, starting at 0.0.3.
