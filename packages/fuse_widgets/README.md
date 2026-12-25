<p>
  <img alt="Fuse" src="https://raw.githubusercontent.com/thejoaov/flutter-fuse/main/assets/icon.png" width="64" height="64">
</p>

# Fuse widgets

Add home screen widgets to the Android and iOS projects that [Fuse](https://pub.dev/packages/fuse_cli) generates. Draw them in Flutter, or point at a Swift or Kotlin file. You choose per platform, and the plugin does the Xcode and Gradle setup on every prebuild.

**[Read the documentation](https://thejoaov.github.io/flutter-fuse/en/docs/widgets/)**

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

Continue with the documentation:

- [Draw a widget in Flutter](https://thejoaov.github.io/flutter-fuse/en/docs/widgets/flutter/), and what an image cannot do.
- [Update the data](https://thejoaov.github.io/flutter-fuse/en/docs/widgets/data/), also at a time you know in advance.
- [Use Swift or Kotlin](https://thejoaov.github.io/flutter-fuse/en/docs/widgets/native/) on one platform or both, and send it data from Dart.
- [Add a button](https://thejoaov.github.io/flutter-fuse/en/docs/widgets/buttons/) that works with the app closed.
- [Show a sample in the widget gallery](https://thejoaov.github.io/flutter-fuse/en/docs/widgets/gallery/).
- [Sign for release](https://thejoaov.github.io/flutter-fuse/en/docs/widgets/signing/).
- [Every option](https://thejoaov.github.io/flutter-fuse/en/docs/widgets/options/).
- [Move from 0.0.3](https://thejoaov.github.io/flutter-fuse/en/docs/widgets/migration/).

## Versions

Use the same minor version of every Fuse package. For example, any 0.2.x of `fuse_widgets` works with any 0.2.x of `fuse_cli`.
