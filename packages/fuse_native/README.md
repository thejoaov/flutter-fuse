<p>
  <img alt="Fuse" src="https://raw.githubusercontent.com/thejoaov/flutter-fuse/main/assets/icon.png" width="64" height="64">
</p>

# Fuse native

Write Swift and Kotlin next to your Dart code, and use them as a Dart class or a widget. [Fuse](https://pub.dev/packages/fuse_cli) generates the code that connects both sides.

**[Read the documentation](https://thejoaov.github.io/flutter-fuse/en/docs/native-modules/)**

```sh
flutter pub add fuse_native dev:fuse_cli
```

Describe the interface in Dart:

```dart
// lib/battery/battery.native.dart
import 'package:fuse_native/fuse_native.dart';

@NativeModule()
abstract class BatterySpec {
  Future<int> level();
}
```

Implement it in `Battery.swift` and `Battery.kt`, in the same folder:

```swift
import UIKit

final class Battery: BatterySpec {
  func level() -> Int {
    UIDevice.current.isBatteryMonitoringEnabled = true
    return Int(UIDevice.current.batteryLevel * 100)
  }
}
```

```kotlin
package com.example.battery

import android.content.Context
import android.os.BatteryManager

class Battery(private val context: Context) : BatterySpec {
    override suspend fun level(): Long =
        context.getSystemService(BatteryManager::class.java)
            .getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY).toLong()
}
```

For a project managed by Fuse, run `dart run fuse_cli prebuild`. For an existing Flutter project, preview the edits with `dart run fuse_cli native setup`, then install them with `dart run fuse_cli native setup --apply`. Both workflows synchronize contracts, native sources and [optional file-based screens](../../examples/native_routes) before the mobile build. Keep `fuse_cli` in dev dependencies.

Call the generated module from Dart.

```dart
import 'battery/battery.g.dart';

final level = await const Battery().level();
```

Use `@NativeView()` to turn a SwiftUI view and a composable into one Flutter widget, with properties and events. To run in the browser too, use `@NativeModule(web: true)` and implement the contract in Dart in `battery.web.dart`, next to it. See [Support the web](https://thejoaov.github.io/flutter-fuse/en/docs/native-modules/web/).

See the documentation for [views](https://thejoaov.github.io/flutter-fuse/en/docs/native-modules/views/), [supported types](https://thejoaov.github.io/flutter-fuse/en/docs/native-modules/types/) and [local modules](https://thejoaov.github.io/flutter-fuse/en/docs/native-modules/local-modules/), or the [complete example](https://github.com/thejoaov/flutter-fuse/tree/main/examples/native_modules).

This package needs an app that generates its native projects with Fuse. It requires Flutter 3.29 and iOS 13 or later. Views need Kotlin 2.0 or later.

## Versions

Use the same minor version of every Fuse package. For example, any 0.2.x of `fuse_native` works with any 0.2.x of `fuse_cli`.
