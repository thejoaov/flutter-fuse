<p>
  <img alt="Fuse" src="https://raw.githubusercontent.com/thejoaov/flutter-fuse/main/assets/icon.png" width="64" height="64">
</p>

# Fuse widgets

Add home screen widgets to the Android and iOS projects that [Fuse](https://pub.dev/packages/fuse_cli) generates. Draw them in Flutter, or point at a Swift or Kotlin file. You choose per platform, and the plugin does the Xcode and Gradle setup on every prebuild.

## Quick start

```sh
flutter pub add fuse_widgets dev:fuse_cli
```

Declare the widget anywhere in `lib/`:

```dart
// lib/features/streak/streak_widget.dart
import 'package:flutter/widgets.dart';
import 'package:fuse_widgets/fuse_widgets.dart';

final streakWidget = FuseWidget<int>(
  name: 'Streak',
  url: 'example://streak',
  semanticLabel: (days) => '$days days in a row',
  builder: (context, days, size) => Center(
    child: Text('$days days', style: const TextStyle(fontSize: 28)),
  ),
);
```

Register it in `fuse.yaml` with the same name:

```yaml
plugins:
  - name: fuse_widgets
    options:
      appGroup: group.com.example.app
      widgets:
        - name: Streak
          ios: lib/features/streak/streak_widget.dart
          android: lib/features/streak/streak_widget.dart
```

Generate the native projects, then update the widget whenever its data changes:

```sh
dart run fuse_cli prebuild
```

```dart
await streakWidget.update(12);
```

See the [complete example](https://github.com/thejoaov/flutter-fuse/tree/main/examples/widgets).

## Pick a source per platform

The file extension says how a widget is built.

```yaml
widgets:
  # Flutter on iOS, Kotlin on Android.
  - name: Streak
    ios: lib/features/streak/streak_widget.dart
    android: lib/features/streak/StreakWidget.kt

  # Only on iOS.
  - name: Goals
    ios: lib/features/goals/GoalsWidget.swift
```

| Source | Result |
| --- | --- |
| `.dart` | The app draws the widget with `FuseWidget`. |
| `.swift` | Your WidgetKit code, compiled where it is. |
| `.kt`, `.java` | Your Glance or RemoteViews code, compiled where it is. |
| A folder or a list | Native code in several files. |
| No key | No widget on that platform. |

Where a widget has no Dart source, `update` and `clear` do nothing, so the same app code runs on both platforms.

## Widgets drawn in Flutter

The app draws the widget as an image for every size, in light and dark, and the system shows the image. That sets a few limits:

- The drawing changes only when the app calls `update`. Use `later` for changes you know in advance.
- A widget cannot animate, scroll or hold buttons. A tap anywhere opens `url`. iOS may fade between two drawings.
- Only the first frame is drawn. Images load before it, for up to five seconds.
- `builder` runs outside your app's tree. Wrap the result in the `Theme`, localizations or providers it needs. `MediaQuery` has the size and the brightness to draw for.

Set the color behind the drawing with `background` and `darkBackground`, not in `builder`. iOS replaces the background on a tinted or clear home screen and paints the drawing in one color. Use opacity to keep a shape apart from its track there.

```dart
// Show zero after midnight, even with the app closed.
await streakWidget.update(today, later: {midnight: tomorrow});

// Remove the data when the person signs out.
await streakWidget.clear();
```

Android can delay a `later` drawing to save battery.

`update` needs a running Flutter engine with a view, so call it from the app and not from a background isolate.

## Widget gallery

`preview` sets the sample people see before they add the widget. Give it one PNG per size, with an optional dark version:

```yaml
- name: Streak
  sizes: [medium, small]
  preview:
    medium:
      light: assets/widgets/streak_medium.png
      dark: assets/widgets/streak_medium_dark.png
    small: assets/widgets/streak_small.png
  ios: lib/features/streak/streak_widget.dart
  android: lib/features/streak/streak_widget.dart
```

`preview: assets/widgets/streak.png` is short for the first size. Draw the whole widget, background included, with square corners and made-up data. The system rounds the corners, and crops an image with other proportions. Three pixels per point is enough: about 1050 by 510 for medium and 510 by 510 for small.

| | Before the app draws the widget, or after `clear` | After the app draws it |
| --- | --- | --- |
| iOS | The sample of each size | The last drawing |
| Android 15 and later | The sample of the first size | The last drawing |
| Android 14 and earlier | The sample of the first size | The same sample |

The sample never appears on the home screen, where an empty widget shows its `placeholder`. Android accepts about two new drawings an hour in the picker, so that one can be older than the widget. iOS keeps the picture of its gallery for about two minutes, also after `clear`.

Swift widgets draw their own sample in `getSnapshot`. A native Android widget uses `preview` unless it brings its own `appwidget-provider` XML.

## Native widgets

Keep the files next to the feature they belong to. Xcode and Android Studio open them in place, so edits land in your sources and a clean prebuild keeps them.

**iOS** gets a WidgetKit extension target named after the widget, with the team, version and deployment target of the app. The Swift source declares the `@main` widget.

**Android** gets the receiver in the manifest, and the Compose compiler and Glance when the source imports `androidx.glance`. Fuse writes the `appwidget-provider` XML from `sizes` and `description`. Set `android.resources` to bring your own.

The plugin does not send data to native widgets. Use [`home_widget`](https://pub.dev/packages/home_widget), or write to the App Group and SharedPreferences from your own platform channel.

## Options

| Option | Description |
| --- | --- |
| `appGroup` | App Group shared by the app and its widgets on iOS. Starts with `group.`. Required for a `.dart` source on iOS. |
| `widgets` | The widgets, with the fields below. |
| `schema` | A [`home_widget_generator`](https://pub.dev/packages/home_widget_generator) schema file or folder. |

| Widget field | Description |
| --- | --- |
| `name` | Required. Letters and digits. Names the Xcode target and the bundle identifier, as in `<app id>.StreakWidget`. |
| `ios`, `android` | The source: a path, a list of paths, or a map with `source` and the fields below. |
| `displayName` | The title in the widget gallery. Defaults to `name`. |
| `description` | The text in the widget gallery. |
| `sizes` | `small`, `medium` and `large`. Defaults to small and medium. Android starts with the first one. |
| `placeholder` | What a Flutter widget shows before the first `update`. |
| `preview` | The sample in the [widget gallery](#widget-gallery): a PNG path, a map with `light` and `dark`, or either of them per size. |
| `ios.deploymentTarget` | Defaults to the app's `ios.deploymentTarget`. |
| `ios.buildSettings` | Extra Xcode build settings for the extension. |
| `android.resources` | A `res` folder for native sources. |
| `android.receiver` | The receiver class, when the sources have more than one. |
| `android.info` | The `appwidget-provider` resource, when there is more than one. |

## One Dart schema for both platforms

`home_widget_cli` can generate SwiftUI and Glance from a Dart schema. Add `home_widget`, `home_widget_generator` and `home_widget_cli` to your app and point `schema` at the source. The plugin runs the generator after each prebuild.

```yaml
plugins:
  - name: fuse_widgets
    options:
      schema: ./home_widget
```

The schema declares its own App Group.

## Signing for release

Each iOS widget is a separate App ID. Register it with the App Group on your Apple account and provide a provisioning profile for it. Xcode does this for you with automatic signing. A CI job that exports with manual profiles needs one entry per widget.

## Moving from 0.0.3

Version 0.0.3 took a folder per widget in `path`. Now each widget has a `name` and one source per platform:

```yaml
# Before
- ./widgets/streak

# After
- name: Streak
  ios: widgets/streak/ios
  android:
    source: widgets/streak/android/kotlin
    resources: widgets/streak/android/res
```

Keep the same target name to keep your App ID and the widgets people already added.

## Versions

Use the same minor version of every Fuse package. For example, any 0.1.x of `fuse_widgets` works with any 0.1.x of `fuse_cli`.
