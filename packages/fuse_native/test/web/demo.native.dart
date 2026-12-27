import 'dart:typed_data';

import 'package:fuse_native/fuse_native.dart';

/// Uses every kind of parameter and result.
@NativeModule(web: true)
abstract class VaultSpec {
  Future<int> add(int value, {int times = 1});
  Future<Map<String, Uint8List>?> open(List<String> names, [String? hint]);

  /// Fails with `Locked`.
  Future<void> lock();
  Future<void> throwList();
  Future<void> browserFailure({required bool later});

  /// Rejects a promise with the value of [source], in JavaScript.
  Future<void> reject(String source);

  /// Fails with `InvalidAddress`.
  Future<String> host(String address);
}

/// Has members called like the names that Fuse uses.
@NativeModule(web: true)
abstract class SensorSpec {
  Future<bool> isSupported();
  Future<bool> kIsWeb();
  Future<String> read({required bool kIsWeb, int? defaultTargetPlatform});
}

/// Is called like a class of Fuse, and its constructor fails on the web.
@NativeModule(web: true)
abstract class WebModuleSpec {
  Future<void> run();
}

/// Has no code for the web.
@NativeModule()
abstract class RadioSpec {
  Future<void> start();
  Future<bool> kIsWeb();
}

@NativeView(web: true)
abstract class BadgeSpec {
  String get context;
  int? get count;
  void onTapped(int count);
}
