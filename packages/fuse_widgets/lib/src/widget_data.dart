import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Data that the app shares with widgets written in Swift or Kotlin.
///
/// List the [name] in `data` of every widget that reads it, in the Fuse config.
/// On a platform where no widget reads it, such as the web, [update] and [clear]
/// do nothing and [listen] never gets an action.
final class FuseWidgetData {
  /// Refers to the data called [name] in the Fuse config.
  const FuseWidgetData(this.name);

  /// The name of the data in the Fuse config.
  final String name;

  static const _channel = MethodChannel('fuse_widgets');
  static final _listeners = <String, _Listener>{};

  /// Saves [data] and reloads every widget that reads it.
  ///
  /// [data] holds what JSON can: numbers, strings, booleans, lists and maps
  /// with string keys, or objects with a `toJson` method. A [DateTime] becomes
  /// the milliseconds since the Unix epoch.
  ///
  /// Use [later] for changes known in advance, such as a new day. The system
  /// switches to each one around its time, even with the app closed.
  ///
  /// This replaces all the data of the last call, and what the widgets changed
  /// in it. It also works in a background isolate.
  Future<void> update(
    Map<String, Object?> data, {
    Map<DateTime, Map<String, Object?>> later = const {},
  }) async {
    if (kIsWeb) return;
    final entries = [
      (from: 0, data: data),
      for (final MapEntry(:key, :value) in later.entries)
        (from: key.millisecondsSinceEpoch, data: value),
    ]..sort((a, b) => a.from.compareTo(b.from));
    await _invoke<void>('updateData', {
      'entries': jsonEncode([
        for (final entry in entries) {'from': entry.from, 'data': entry.data},
      ], toEncodable: _encode),
    });
  }

  /// Removes the data, for example when the person signs out.
  ///
  /// It also drops the actions that are waiting. A tap that arrives before the
  /// next [update] is ignored, so an action never reaches another account.
  Future<void> clear() => _invoke<void>('clearData');

  /// Calls [onAction] for each tap that a widget sent with this data.
  ///
  /// It gets the actions that are waiting, then the new ones, one at a time and
  /// in order. An action is removed when [onAction] completes. When it throws,
  /// that action and the ones after it wait for the next tap, or for the app to
  /// come back to the foreground.
  ///
  /// The app can close before an action is removed, and then it arrives again.
  /// Use [FuseWidgetAction.id] to recognize it.
  ///
  /// Returns a function that stops listening. Each name takes one listener.
  VoidCallback listen(Future<void> Function(FuseWidgetAction action) onAction) {
    if (kIsWeb) return () {};
    WidgetsFlutterBinding.ensureInitialized();
    if (_listeners.containsKey(name)) {
      throw StateError('Something already listens to the actions of "$name".');
    }
    final listener = _listeners[name] = _Listener(this, onAction);
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'action') _listeners[call.arguments]?.deliver();
    });
    listener.deliver();
    return () {
      listener.stop();
      if (identical(_listeners[name], listener)) _listeners.remove(name);
    };
  }

  Future<FuseWidgetAction?> _next() async {
    final json = await _invoke<String>('nextAction');
    if (json == null) return null;
    final action = jsonDecode(json) as Map<String, Object?>;
    return FuseWidgetAction._(
      id: action['id']! as String,
      name: action['name']! as String,
      time: DateTime.fromMillisecondsSinceEpoch(
        (action['time']! as num).toInt(),
      ),
      values: action['values']! as Map<String, Object?>,
    );
  }

  Future<T?> _invoke<T>(
    String method, [
    Map<String, Object?> arguments = const {},
  ]) async {
    // Browsers have no home screen widgets.
    if (kIsWeb) return null;
    // Other isolates have no binding, and send through the root isolate.
    if (RootIsolateToken.instance != null) {
      WidgetsFlutterBinding.ensureInitialized();
    }
    try {
      return await _channel.invokeMethod<T>(method, {
        'name': name,
        ...arguments,
      });
    } on MissingPluginException {
      return null;
    }
  }

  static Object? _encode(Object? value) =>
      value is DateTime
          ? value.millisecondsSinceEpoch
          : (value as dynamic).toJson();
}

/// A tap on a button of a widget.
final class FuseWidgetAction {
  const FuseWidgetAction._({
    required this.id,
    required this.name,
    required this.time,
    required this.values,
  });

  /// Tells this action from every other one. It stays the same when the action
  /// arrives again.
  final String id;

  /// The name that the widget gave to the action.
  final String name;

  /// When the person tapped.
  final DateTime time;

  /// What the widget sent with the action.
  final Map<String, Object?> values;

  @override
  String toString() => 'FuseWidgetAction($name, $values, $id)';
}

/// Hands the waiting actions to the app, one at a time.
final class _Listener {
  _Listener(this.data, this.onAction) {
    _lifecycle = AppLifecycleListener(onResume: deliver);
  }

  final FuseWidgetData data;
  final Future<void> Function(FuseWidgetAction action) onAction;

  late final AppLifecycleListener _lifecycle;
  bool _stopped = false;
  bool _delivering = false;
  bool _again = false;

  void stop() {
    if (_stopped) return;
    _stopped = true;
    _lifecycle.dispose();
  }

  Future<void> deliver() async {
    _again = true;
    if (_delivering) return;
    _delivering = true;
    try {
      while (_again && !_stopped) {
        _again = false;
        // Asks for one at a time, because a sign-out can drop the others.
        while (!_stopped) {
          final action = await data._next();
          if (action == null || _stopped) break;
          await onAction(action);
          await data._invoke<void>('removeAction', {'id': action.id});
        }
      }
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'fuse_widgets',
          context: ErrorDescription(
            'while handling an action of the widget data "${data.name}"',
          ),
        ),
      );
    } finally {
      _delivering = false;
      // A tap that arrived while the last action failed.
      if (_again && !_stopped) unawaited(deliver());
    }
  }
}
