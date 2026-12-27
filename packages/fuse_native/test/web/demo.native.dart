import 'dart:typed_data';

import 'package:fuse_native/fuse_native.dart';

/// Uses every kind of parameter and result.
@NativeModule()
abstract class VaultSpec {
  Future<int> add(int value, {int times = 1});
  Future<Map<String, Uint8List>?> open(List<String> names, [String? hint]);

  /// Fails with `Locked`.
  Future<void> lock();
  Future<void> browserFailure({required bool later});
}

/// Has a member called like the one Fuse generates.
@NativeModule()
abstract class SensorSpec {
  Future<bool> isSupported();
}

/// Has no code for the web.
@NativeModule()
abstract class RadioSpec {
  Future<void> start();
}

@NativeView()
abstract class BadgeSpec {
  String get context;
  int? get count;
  void onTapped(int count);
}
