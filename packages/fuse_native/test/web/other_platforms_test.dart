@TestOn('vm')
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'demo.g.dart';

/// Code generated with a web implementation still calls Swift and Kotlin.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('calls the native side', () async {
    const channel = MethodChannel('fuse/Vault');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.arguments, {'value': 2, 'times': 1});
      return 7;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    expect(await const Vault().add(2), 7);
  });

  test('says where it runs', () {
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    for (final platform in TargetPlatform.values) {
      debugDefaultTargetPlatformOverride = platform;
      expect(
        Vault.isSupported,
        platform == TargetPlatform.iOS || platform == TargetPlatform.android,
      );
      // It has no Kotlin file.
      expect(Radio.isSupported, platform == TargetPlatform.iOS);
    }
  });

  test('a missing platform fails with an error and an exception', () {
    // Tests run as Android.
    expect(const Radio().start(), throwsUnsupportedError);
    expect(const Radio().start(), throwsException);
  });
}
