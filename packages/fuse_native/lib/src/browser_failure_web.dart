import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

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
/// JavaScript can throw any value. One that is not an error has the code
/// `Error`. JavaScript builds share text, numbers and lists with Dart, so they
/// cannot tell who threw them. In a module, throw an exception instead.
PlatformException? browserFailure(Object error) {
  if (error is NullRejectionException) {
    // Dart 3.7 WebAssembly always sets `isUndefined` to false, so return no
    // message for both `null` and `undefined` rejections.
    return PlatformException(code: 'Error');
  }
  if (error is String || error is num || error is bool) {
    return PlatformException(code: 'Error', message: '$error');
  }
  // In JavaScript, Dart lists and typed data are JS arrays, so leave them
  // alone instead of rewriting a thrown Dart value into a PlatformException.
  if (error is List || error is TypedData || error is ByteBuffer) return null;
  // In JavaScript, symbols and BigInts are primitives rather than JSObject.
  // In WebAssembly, they already pass the JSObject check below.
  if (identical(0, 0.0)) {
    // ignore: invalid_runtime_check_with_js_interop_types
    final value = error as JSAny;
    if (value.typeofEquals('symbol') || value.typeofEquals('bigint')) {
      return PlatformException(code: 'Error', message: _describe(error));
    }
  }
  // Dart objects other than the shared types above are never a JSObject.
  // ignore: invalid_runtime_check_with_js_interop_types
  if (error is! JSObject) return null;
  String? read(String property) {
    try {
      return switch (error[property]) {
        final value? when value.isA<JSString>() => (value as JSString).toDart,
        _ => null,
      };
    } catch (_) {
      return null;
    }
  }

  return PlatformException(
    code: read('name') ?? 'Error',
    // An object may have no text. Primitive values get here in WebAssembly.
    message:
        read('message') ??
        (error.typeofEquals('object') ? null : _describe(error)),
  );
}

String? _describe(Object error) {
  try {
    return '$error';
  } catch (_) {
    return null;
  }
}
