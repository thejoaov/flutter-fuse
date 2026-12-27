import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/services.dart';

/// Describes [error] when it comes from the browser, or returns null when it is
/// an error of Dart.
///
/// The code is the name of the error, such as `NotAllowedError`. Use it to
/// handle one kind of failure:
///
/// ```dart
/// try {
///   return (await window.navigator.clipboard.readText().toDart).toDart;
/// } catch (error) {
///   if (browserFailure(error)?.code == 'NotAllowedError') return null;
///   rethrow;
/// }
/// ```
///
/// Errors that the module does not catch arrive in the app this way already.
/// They are not a Dart [Exception], and their Dart types differ between
/// JavaScript and WebAssembly builds.
///
/// A string also counts as an error of the browser, because JavaScript builds
/// cannot tell who threw it.
PlatformException? browserFailure(Object error) {
  if (error is String) return PlatformException(code: 'Error', message: error);
  // Dart objects are never a JSObject, on both compilers.
  // ignore: invalid_runtime_check_with_js_interop_types
  if (error is! JSObject) return null;
  String? read(String property) => switch (error[property]) {
    final value? when value.isA<JSString>() => (value as JSString).toDart,
    _ => null,
  };
  return PlatformException(
    code: read('name') ?? 'Error',
    message: read('message') ?? '$error',
  );
}
