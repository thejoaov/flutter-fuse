import 'package:fuse_native/fuse_native.dart';

/// Reads the battery of the device.
///
/// Save this contract as `lib/battery/battery.native.dart`, with
/// `Battery.swift` and `Battery.kt` in the same folder. After
/// `dart run fuse_cli prebuild`, the app imports `battery.g.dart` and calls
/// `await const Battery().level()`.
@NativeModule()
abstract class BatterySpec {
  /// The charge, from 0 to 100, or null when the device does not report it.
  Future<int?> level();
}

/// A SwiftUI view and a composable, shown as the `Player` widget.
@NativeView()
abstract class PlayerSpec {
  /// The text above the progress bar.
  String get title;

  /// Runs when the time is over.
  void onEnded(int seconds);
}
