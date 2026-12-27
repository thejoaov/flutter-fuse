import 'package:fuse_native/fuse_native.dart';

/// Reads the battery of the device.
@NativeModule(web: true)
abstract class BatterySpec {
  /// The charge, from 0 to 100, or null when the device does not report it.
  Future<int?> level();
}
