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
/// JavaScript can throw any value. Values shared between Dart and JavaScript
/// follow a fixed policy on both compilers where detectable:
///
/// - `null` and `undefined` promise rejections become `PlatformException(code: 'Error')`
///   with no message.
/// - `String`, `num`, `bool`, `Symbol`, and `BigInt` become
///   `PlatformException(code: 'Error')` with their text as message. In
///   JavaScript builds, this also applies to strings, numbers, and booleans
///   thrown by Dart because both share one representation.
/// - Values Dart recognizes as [List], [TypedData], or [ByteBuffer] are left
///   as they are so throwing a Dart list or byte buffer in JavaScript does not
///   get rewritten. JS typed arrays that Dart does not recognize as [TypedData]
///   (such as `BigInt64Array`, `BigUint64Array`, and `Float16Array`) become
///   `PlatformException(code: 'Error')`.
/// - Browser errors (`DOMException`, `Error`, and other JS objects) become
///   `PlatformException(code: name ?? 'Error', message: message)`.
///
/// Always throw a `PlatformException` or another Dart `Exception`/`Error` from
/// a web module for predictable failures across JS and WebAssembly.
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
