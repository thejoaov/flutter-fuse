import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'battery.native.dart';

@JS('navigator')
external _Navigator get _navigator;

extension type _Navigator(JSObject _) implements JSObject {
  external JSPromise<_BatteryManager> getBattery();
}

extension type _BatteryManager(JSObject _) implements JSObject {
  external double get level;
}

class Battery implements BatterySpec {
  @override
  Future<int?> level() async {
    // Only browsers based on Chromium report the battery.
    if (!_navigator.has('getBattery')) return null;
    final battery = await _navigator.getBattery().toDart;
    return (battery.level * 100).round();
  }
}
