<p>
  <a href="../README.md">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="../assets/monogram-dark.svg">
      <source media="(prefers-color-scheme: light)" srcset="../assets/monogram-light.svg">
      <img alt="Fuse" src="../assets/monogram-light.svg" height="32">
    </picture>
  </a>
</p>

# Native modules and views

Write Swift and Kotlin next to your Dart code and use them as a Dart class or a widget. You describe the interface once in Dart. Fuse generates the code that connects both sides and adds your files to the Xcode and Gradle projects.

```sh
flutter pub add fuse_native
```

`fuse_native` is a regular dependency because the app needs it at run time. The complete code of this guide is in the [native modules example](../examples/native_modules).

## Call native functions

Put three files in any folder of `lib/`:

```
lib/battery/
  battery.native.dart
  Battery.swift
  Battery.kt
```

The contract says which functions exist. Its name ends in `Spec`:

```dart
// lib/battery/battery.native.dart
import 'package:fuse_native/fuse_native.dart';

@NativeModule()
abstract class BatterySpec {
  /// The charge, from 0 to 100, or null when the device does not report it.
  Future<int?> level();
}
```

Each platform implements it in a class without the suffix:

```swift
// lib/battery/Battery.swift
import UIKit

final class Battery: BatterySpec {
  func level() -> Int? {
    let device = UIDevice.current
    device.isBatteryMonitoringEnabled = true
    return device.batteryLevel < 0 ? nil : Int(device.batteryLevel * 100)
  }
}
```

```kotlin
// lib/battery/Battery.kt
package com.example.battery

import android.content.Context
import android.os.BatteryManager

class Battery(private val context: Context) : BatterySpec {
    override suspend fun level(): Long? {
        val manager = context.getSystemService(BatteryManager::class.java)
        return manager.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY).toLong()
    }
}
```

Run prebuild. It writes `battery.g.dart` next to the contract:

```sh
dart run fuse_cli prebuild
```

```dart
import 'battery/battery.g.dart';

final level = await const Battery().level();
```

The names connect the three files: `BatterySpec` in Dart looks for `Battery.swift` and `Battery.kt`, and those files must declare `Battery`. If one side misses a function of the contract, the app does not compile on that platform.

Functions run on the main thread and can suspend with `async` in Swift and `suspend` in Kotlin. Move long work to another thread or dispatcher. Fuse creates one object per module and keeps it while the Flutter engine lives. An error you throw arrives in Dart as a `PlatformException`.

The Kotlin constructor takes a `Context` or nothing. When you need the activity, take a `NativeContext` from `com.thejoaov.fuse_native` and read its `activity`, which is null while the app has none.

## Show a native view

A view contract has getters for the properties and `void` methods for the events:

```dart
// lib/player/player.native.dart
import 'package:fuse_native/fuse_native.dart';

@NativeView()
abstract class PlayerSpec {
  String get title;
  int get duration;
  void onEnded(int seconds);
}
```

Draw it with SwiftUI and Jetpack Compose. Fuse generates `PlayerProps` with the properties and events:

```swift
// lib/player/Player.swift
import SwiftUI

struct Player: View {
  let props: PlayerProps

  var body: some View {
    Button(props.title) { props.onEnded(props.duration) }
  }
}
```

```kotlin
// lib/player/Player.kt
package com.example.player

import androidx.compose.material3.Button
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable

@Composable
fun Player(props: PlayerProps) {
    Button(onClick = { props.onEnded(props.duration) }) { Text(props.title) }
}
```

After a prebuild, `Player` is a widget:

```dart
SizedBox(
  height: 200,
  child: Player(
    title: title,
    duration: 30,
    onEnded: (seconds) => print('Ended at $seconds'),
  ),
)
```

Flutter decides the size, so give the view a bounded width and height. For a whole native screen, make it the body of a route. When a property changes, the view updates and keeps its state. You can show any number of instances.

Views need Kotlin 2.0 or later. Fuse adds the Compose compiler, UI, Foundation and Material 3. To use other versions, declare them in the Gradle file with a config plugin.

## Types

| Dart | Swift | Kotlin |
| --- | --- | --- |
| `bool` | `Bool` | `Boolean` |
| `int` | `Int` | `Long` |
| `double` | `Double` | `Double` |
| `String` | `String` | `String` |
| `Uint8List` | `Data` | `ByteArray` |
| `List<T>` | `[T]` | `List<T>` |
| `Map<String, T>` | `[String: T]` | `Map<String, T>` |

Any of them can be nullable. Parameters can be named, optional and have default values. Classes of your own, enums and streams are not supported yet, and Fuse points at the line that uses one.

## Reuse code with a local module

Move the code to a package in `modules/` to share it between features or keep it apart from the app. The contract, the Swift file and the Kotlin file stay the same:

```
modules/battery/
  pubspec.yaml
  lib/battery.dart
  lib/src/battery.native.dart
  ios/Battery.swift
  android/Battery.kt
```

```yaml
# modules/battery/pubspec.yaml
name: battery
publish_to: none
environment:
  sdk: ^3.7.0
dependencies:
  flutter:
    sdk: flutter
  fuse_native: ^0.1.0
```

```dart
// modules/battery/lib/battery.dart
export 'src/battery.g.dart';
```

Add it to the app and generate the native projects again:

```sh
flutter pub add 'battery:{path: modules/battery}'
dart run fuse_cli prebuild
```

Fuse compiles everything in `ios/` and `android/` of the module into the app, so it can have more files, images and an Android `res` folder. The module needs no podspec, `Package.swift`, `build.gradle` or plugin class.

## After a change

| You changed | Do this |
| --- | --- |
| Swift or Kotlin code | Build the app again. Hot reload only covers Dart. |
| A contract | Run `dart run fuse_cli generate`, then build again. |
| Which native files exist | Run `dart run fuse_cli prebuild`. |

`generate` tells you when a prebuild is needed. Commit the `*.g.dart` files, so the app analyzes and tests without a prebuild.

If a contract has no file for one platform, Fuse warns, the app still builds, and using the module on that platform throws an `UnsupportedError`.

Tests on your computer have no native code. Mock the method channel of the module, such as `fuse/Battery`, or hide the module behind your own interface.

## Limits

- Local modules cannot declare permissions or native dependencies yet. Set permissions in `fuse.yaml` and add dependencies with a [config plugin](writing-plugins.md).
- Every view is a platform view. A long list of them costs more than the same list in Flutter.
- On Windows, Fuse links Kotlin files from `lib/` into the Android project, which needs Developer Mode.
