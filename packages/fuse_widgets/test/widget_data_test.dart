import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuse_widgets/fuse_widgets.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('fuse_widgets');
  const goals = FuseWidgetData('goals');

  late List<MethodCall> calls;

  /// The actions that wait on the native side, oldest first.
  late List<String> waiting;
  late List<String> handled;
  late List<Object> errors;

  List<Object?> entries() =>
      jsonDecode((calls.single.arguments as Map)['entries'] as String)
          as List<Object?>;

  void wait(String id) => waiting.add(
    jsonEncode({
      'id': id,
      'name': 'finish',
      'time': 1000,
      'values': {'amount': 1},
    }),
  );

  Future<void> settle() => pumpEventQueue();

  /// A widget sends an action while the app runs.
  Future<void> tap(String id) {
    wait(id);
    return binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(const MethodCall('action', 'goals')),
      (_) {},
    );
  }

  void resume() {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      binding.handleAppLifecycleStateChanged(state);
    }
  }

  setUp(() {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    calls = [];
    waiting = [];
    handled = [];
    errors = [];
    final report = FlutterError.onError;
    FlutterError.onError = (details) => errors.add(details.exception);
    addTearDown(() => FlutterError.onError = report);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      switch (call.method) {
        case 'nextAction':
          return waiting.firstOrNull;
        case 'removeAction':
          final id = (call.arguments as Map)['id'];
          waiting.removeWhere((json) => (jsonDecode(json) as Map)['id'] == id);
      }
      return null;
    });
  });
  tearDown(
    () =>
        binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null),
  );

  test('sends the data, then what comes later in order', () async {
    final first = DateTime(2030);
    final second = DateTime(2031);
    await goals.update(
      {'done': 3, 'since': first, 'next': const _Goal('Read')},
      later: {
        second: {'done': 2},
        first: {'done': 1},
      },
    );
    expect(calls.single.method, 'updateData');
    expect((calls.single.arguments as Map)['name'], 'goals');
    expect(entries(), [
      {
        'from': 0,
        'data': {
          'done': 3,
          'since': first.millisecondsSinceEpoch,
          'next': {'title': 'Read'},
        },
      },
      {
        'from': first.millisecondsSinceEpoch,
        'data': {'done': 1},
      },
      {
        'from': second.millisecondsSinceEpoch,
        'data': {'done': 2},
      },
    ]);
  });

  test('rejects data that JSON cannot hold, and saves nothing', () async {
    await expectLater(
      goals.update({'done': Object()}),
      throwsA(isA<JsonUnsupportedObjectError>()),
    );
    expect(calls, isEmpty);
  });

  test('clears by name', () async {
    await goals.clear();
    expect(
      calls.single,
      isMethodCall('clearData', arguments: {'name': 'goals'}),
    );
  });

  test('does nothing where the plugin does not exist', () async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    await goals.update({'done': 1});
    await goals.clear();
    final stop = goals.listen((action) async => handled.add(action.id));
    await settle();
    stop();
    expect(handled, isEmpty);
    expect(errors, isEmpty);
  });

  test('delivers what waited, then each new tap, once and in order', () async {
    wait('a');
    wait('b');
    final actions = <FuseWidgetAction>[];
    final stop = goals.listen((action) async => actions.add(action));
    addTearDown(stop);
    await settle();
    await tap('c');
    await settle();
    resume();
    await settle();
    expect(actions.map((action) => action.id), ['a', 'b', 'c']);
    expect(actions.first.name, 'finish');
    expect(actions.first.time, DateTime.fromMillisecondsSinceEpoch(1000));
    expect(actions.first.values, {'amount': 1});
    expect(waiting, isEmpty);
  });

  test('handles one action at a time and removes it after', () async {
    wait('a');
    final gate = Completer<void>();
    final stop = goals.listen((action) {
      handled.add(action.id);
      return action.id == 'a' ? gate.future : Future.value();
    });
    addTearDown(stop);
    await settle();
    await tap('b');
    await settle();
    expect(handled, ['a']);
    expect(waiting, hasLength(2));
    gate.complete();
    await settle();
    expect(handled, ['a', 'b']);
    expect(waiting, isEmpty);
  });

  test(
    'keeps a failed action and the ones after it for the next time',
    () async {
      var offline = true;
      wait('a');
      wait('b');
      final stop = goals.listen((action) async {
        if (offline) throw StateError('offline');
        handled.add(action.id);
      });
      addTearDown(stop);
      await settle();
      expect(errors.single, isStateError);
      expect(waiting, hasLength(2));

      offline = false;
      resume();
      await settle();
      expect(handled, ['a', 'b']);
      expect(waiting, isEmpty);
    },
  );

  test('a tap during a failure is not left behind', () async {
    wait('a');
    final gate = Completer<void>();
    var attempts = 0;
    final stop = goals.listen((action) async {
      if (attempts++ == 0) {
        await gate.future;
        throw StateError('offline');
      }
      handled.add(action.id);
    });
    addTearDown(stop);
    await settle();
    await tap('b');
    gate.complete();
    await settle();
    expect(handled, ['a', 'b']);
  });

  test('a clear from the handler drops the rest', () async {
    wait('a');
    wait('b');
    final stop = goals.listen((action) async {
      handled.add(action.id);
      waiting.clear();
    });
    addTearDown(stop);
    await settle();
    expect(handled, ['a']);
  });

  test('stops, and lets another listener take over', () async {
    final stop = goals.listen((action) async => handled.add(action.id));
    expect(() => goals.listen((_) async {}), throwsStateError);
    await settle();
    stop();
    await tap('a');
    resume();
    await settle();
    expect(handled, isEmpty);

    final next = goals.listen(
      (action) async => handled.add('next ${action.id}'),
    );
    addTearDown(next);
    // The old function has no effect on the new listener.
    stop();
    await settle();
    await tap('b');
    await settle();
    expect(handled, ['next a', 'next b']);
  });
}

final class _Goal {
  const _Goal(this.title);

  final String title;

  Map<String, Object?> toJson() => {'title': title};
}
