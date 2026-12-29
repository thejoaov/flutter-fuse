import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fuse_router/fuse_router.dart' as f;

import 'router_test.dart' show start, screen;

class Host {
  late Map<String, Object?> props;
  late ValueChanged<Object> fail;
  String get port => props['port']! as String;
  f.Screen get page => f.Screen(
    'p/[id]',
    (context, p) => f.NativeRoute(
      view: (data, onError) {
        props = data;
        fail = onError;
        return const Text('native');
      },
    ),
  );

  Future<Object?> call(String method, [Map<String, Object?> args = const {}]) {
    final completer = Completer<Object?>();
    const codec = StandardMethodCodec();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          port,
          codec.encodeMethodCall(MethodCall(method, args)),
          (reply) {
            if (reply == null) {
              completer.complete('closed');
              return;
            }
            try {
              completer.complete(codec.decodeEnvelope(reply));
            } on PlatformException catch (e) {
              completer.complete(e.code);
            }
          },
        );
    return completer.future;
  }

  Future<f.FuseRouter> mount(
    WidgetTester t, {
    List<f.Guard> guards = const [],
  }) async {
    final r = await start(t, [
      screen('index'),
      page,
      screen('city'),
      screen('private'),
    ], guards: guards);
    r.push<void>('/p/0042?id=99&tag=a&tag=b');
    await t.pumpAndSettle();
    return r;
  }
}

void main() {
  for (final revoke in [true, false]) {
    testWidgets(
      'a blocked confirmation expires on ${revoke ? "denial" : "identity change"}',
      (t) async {
        final h = Host();
        final guard = f.Guard(
          'p',
          access: f.Access.allowed,
          sessionKey: 'first',
        );
        final r = await h.mount(t, guards: [guard]);
        final previous = h.port;
        await h.call('canPop', {'value': false});
        await t.pumpAndSettle();
        r.replace('/city');
        await t.pumpAndSettle();
        final id = h.props['attempt'];
        expect(id, isNotNull);
        guard.update(
          revoke ? f.Access.denied : f.Access.allowed,
          sessionKey: 'next',
        );
        expect(await h.call('retry', {'attempt': id}), 'cancelled');
        expect(await h.call('push', {'href': '/city'}), 'cancelled');
        await t.pumpAndSettle();
        expect(r.uri.path, '/');
        guard.update(f.Access.allowed);
        r.push<void>('/p/0042');
        await t.pumpAndSettle();
        expect(h.port, isNot(previous));
        expect(await h.call('retry', {'attempt': id}), 'expired');
        expect(r.uri.path, '/p/0042');
      },
    );
  }
  testWidgets(
    'a native form mounts only after authorization and leaves no surface after denial',
    (t) async {
      final h = Host();
      final guard = f.Guard('p', loading: (_) => const Text('checking'));
      final r = await start(t, [screen('index'), h.page], guards: [guard]);
      r.push<void>('/p/42');
      await t.pumpAndSettle();
      expect(find.text('checking'), findsOneWidget);
      expect(find.text('native', skipOffstage: false), findsNothing);
      guard.update(f.Access.allowed);
      await t.pumpAndSettle();
      expect(h.props['focused'], true);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await t.pump();
      expect(h.props['active'], false);
      expect(h.props['focused'], true);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pump();
      expect(h.props['active'], true);
      guard.update(f.Access.pending);
      expect(await h.call('push', {'href': '/'}), 'unfocused');
      await t.pumpAndSettle();
      expect(find.text('native', skipOffstage: false), findsNothing);
      guard.update(f.Access.denied);
      await t.pumpAndSettle();
      expect(r.uri.path, '/');
      expect(find.text('native', skipOffstage: false), findsNothing);
    },
  );

  testWidgets(
    'only residual padding and keyboard insets reach the native view',
    (t) async {
      final h = Host();
      final page = f.Screen(
        'index',
        (context, p) => MediaQuery(
          data: const MediaQueryData(
            padding: EdgeInsets.fromLTRB(4, 40, 6, 0),
            viewPadding: EdgeInsets.fromLTRB(4, 40, 6, 0),
            viewInsets: EdgeInsets.only(bottom: 275),
          ),
          child: SafeArea(
            left: false,
            right: false,
            child: f.NativeRoute(
              view: (data, failed) {
                h.props = data;
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      );
      await start(t, [page]);
      expect(h.props['padding'], [4, 0, 6, 0]);
      expect(h.props['keyboard'], [0, 0, 0, 275]);
    },
  );

  testWidgets(
    'a native body keeps center drags, the Cupertino edge handles back',
    (t) async {
      var slides = 0;
      final focus = <bool>[];
      final r = f.FuseRouter(
        f.RouteManifest(
          screens: [
            screen('index'),
            f.Screen(
              'detail',
              (context, p) => f.NativeRoute(
                view: (data, failed) {
                  focus.add(data['focused'] as bool);
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragStart: (_) => slides++,
                  );
                },
              ),
            ),
          ],
        ),
        initialLocation: '/',
      );
      addTearDown(r.dispose);
      await t.pumpWidget(f.FuseApp.cupertino(routerConfig: r));
      await t.pumpAndSettle();
      r.push<void>('/detail');
      await t.pumpAndSettle();
      await t.dragFrom(const Offset(200, 250), const Offset(240, 0));
      await t.pumpAndSettle();
      expect(slides, 1);
      final cancelled = await t.startGesture(const Offset(1, 240));
      await cancelled.moveBy(const Offset(65, 0));
      await t.pump();
      await cancelled.cancel();
      await t.pumpAndSettle();
      expect(focus, everyElement(true));
      await t.flingFrom(const Offset(2, 240), const Offset(670, 0), 1800);
      await t.pumpAndSettle();
      expect(r.uri.path, '/');
      expect(slides, 1);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'separate routers keep identical native URLs and focus independent',
    (t) async {
      final a = Host(), b = Host();
      f.FuseRouter create(Host host) {
        final router = f.FuseRouter(
          f.RouteManifest(screens: [host.page, screen('city')]),
          initialLocation: '/p/1',
        );
        addTearDown(router.dispose);
        return router;
      }

      final left = create(a), right = create(b);
      await t.pumpWidget(
        Row(
          textDirection: TextDirection.ltr,
          children: [
            Expanded(child: MaterialApp.router(routerConfig: left)),
            Expanded(child: MaterialApp.router(routerConfig: right)),
          ],
        ),
      );
      await t.pumpAndSettle();
      expect(a.port, isNot(b.port));
      await b.call('push', {'href': '/city'});
      await t.pumpAndSettle();
      expect(left.uri.path, '/p/1');
      expect(right.uri.path, '/city');
      expect(a.props['focused'], true);
      expect(b.props['focused'], false);
      expect(await b.call('replace', {'href': '/p/2'}), 'unfocused');
      expect(right.uri.path, '/city');
    },
  );

  testWidgets(
    'a Flutter dialog suspends the native port and a blocked back preserves the result',
    (t) async {
      final h = Host();
      final r = await start(t, [screen('index'), h.page]);
      final result = r.push<String>('/p/3');
      await t.pumpAndSettle();
      final context = t.element(find.text('native'));
      showDialog<void>(context: context, builder: (_) => const Text('dialog'));
      await t.pumpAndSettle();
      expect(h.props['focused'], false);
      expect(await h.call('back'), 'unfocused');
      await r.back();
      await t.pumpAndSettle();
      expect(h.props['focused'], true);
      await h.call('canPop', {'value': false});
      await t.pumpAndSettle();
      await h.call('back', {'result': 'Recife'});
      await t.pumpAndSettle();
      expect(r.uri.path, '/p/3');
      final attempt = {'attempt': h.props['attempt']};
      final response = h.call('retry', attempt);
      expect(await h.call('retry', attempt), 'expired');
      await t.pumpAndSettle();
      expect(await response, isNull);
      expect(await result, 'Recife');
    },
  );

  testWidgets(
    'an inactive tab retains the waiting native origin and rejects late commands',
    (t) async {
      final h = Host();
      final r = await start(
        t,
        [screen('index'), h.page, screen('p/city')],
        initial: '/p/0042',
        layouts: [
          const f.Layout('', kind: f.LayoutKind.tabs),
          const f.Layout('p'),
        ],
      );
      final original = h.port;
      final reply = h.call('select', {'request': '1', 'href': '/p/city'});
      await t.pumpAndSettle();
      r.navigate('/');
      await t.pumpAndSettle();
      expect(await h.call('push', {'href': '/p/9'}), 'unfocused');
      expect(r.uri.path, '/');
      r.navigate('/p/city');
      await t.pumpAndSettle();
      await r.back(result: 'ok');
      await t.pumpAndSettle();
      expect(await reply, 'ok');
      expect(h.port, original);
    },
  );

  testWidgets(
    'native context uses the hosting router and retains raw parameters',
    (t) async {
      final h = Host();
      final guard = f.Guard('private', access: f.Access.denied);
      final r = await h.mount(t, guards: [guard]);
      expect(h.props['path'], {
        'id': ['0042'],
      });
      expect(h.props['query'], {
        'id': ['99'],
        'tag': ['a', 'b'],
      });
      expect(h.props['focused'], true);
      expect(r.canOpen('/private'), true);
      expect(r.canOpen('/missing'), false);
      expect(
        await h.call('select', {'href': '/private', 'request': 'a'}),
        'rejected',
      );
      final value = h.call('select', {'href': '/city', 'request': 'b'});
      await t.pumpAndSettle();
      expect(h.props['focused'], false);
      expect(await h.call('push', {'href': '/'}), 'unfocused');
      expect(r.uri.path, '/city');
      await r.back(
        result: {
          'data': [
            Uint8List.fromList([3]),
            null,
          ],
        },
      );
      await t.pumpAndSettle();
      expect(await value, {
        'data': [
          [3],
          null,
        ],
      });
      expect(h.props['focused'], true);
      await h.call('setParams', {
        'changes': {
          'tag': ['c', 'd'],
        },
      });
      await t.pumpAndSettle();
      expect(r.uri.queryParametersAll['tag'], ['c', 'd']);
    },
  );

  testWidgets(
    'cancel only the waiter, distinguish closing, invalid values and revoked sessions',
    (t) async {
      final h = Host();
      final guard = f.Guard('p', access: f.Access.allowed, sessionKey: 'A');
      final r = await h.mount(t, guards: [guard]);
      Future<Object?> select() =>
          h.call('select', {'request': 'id', 'href': '/city'});
      final first = select();
      await t.pumpAndSettle();
      await h.call('cancel', {'request': 'id'});
      expect(await first, 'cancelled');
      expect(r.uri.path, '/city');
      await r.back(result: 'late');
      await t.pumpAndSettle();
      for (final v in [Object(), null]) {
        final pending = select();
        await t.pumpAndSettle();
        await r.back(result: v);
        await t.pumpAndSettle();
        expect(await pending, v == null ? null : 'typeMismatch');
      }
      final revoked = select();
      await t.pumpAndSettle();
      guard.update(f.Access.allowed, sessionKey: 'B');
      expect(await revoked, 'cancelled');
      await t.pumpAndSettle();
      await r.back(result: 'private');
      await t.pumpAndSettle();
      expect(r.uri.path, '/');
    },
  );

  testWidgets('retry consumes only remaining dismissals and expires on blur', (
    t,
  ) async {
    final h = Host();
    final r = await h.mount(t);
    await h.call('canPop', {'value': false});
    await t.pumpAndSettle();
    r.replace('/city');
    await t.pumpAndSettle();
    final stale = h.props['attempt'];
    expect(stale, isNotNull);
    r.push<void>('/city');
    await t.pumpAndSettle();
    await r.back();
    await t.pumpAndSettle();
    expect(await h.call('retry', {'attempt': stale}), 'expired');
    r.push<void>('/city');
    await t.pumpAndSettle();
    r.dismissAll();
    await t.pumpAndSettle();
    expect(r.uri.path, '/p/0042');
    final id = h.props['attempt'];
    expect(id, isNotNull);
    final response = h.call('retry', {'attempt': id});
    await t.pumpAndSettle();
    expect(await response, isNull);
    expect(r.uri.path, '/');
  });
  testWidgets('a blocked path update resumes the original changes', (t) async {
    final h = Host();
    final r = await h.mount(t);
    await h.call('canPop', {'value': false});
    await t.pumpAndSettle();
    r.setParams({'id': '99', 'tag': 'changed'});
    await t.pumpAndSettle();
    expect(r.uri.path, '/p/0042');
    final retry = h.call('retry', {'attempt': h.props['attempt']});
    await t.pumpAndSettle();
    expect(await retry, isNull);
    expect(r.uri.path, '/p/99');
    expect(r.uri.queryParameters['tag'], 'changed');
  });
  testWidgets(
    'suspension and recoverable errors preserve the URL, pending removes the platform surface',
    (t) async {
      final h = Host();
      final guard = f.Guard('p', access: f.Access.allowed);
      final r = await h.mount(t, guards: [guard]);
      await h.call('suspend', {'value': true});
      await t.pumpAndSettle();
      expect(h.props['focused'], false);
      await h.call('suspend', {'value': false});
      await t.pumpAndSettle();
      h.fail(StateError('creation'));
      await t.pumpAndSettle();
      await t.tap(find.textContaining('Tap to retry'));
      await t.pumpAndSettle();
      expect(find.text('native'), findsOneWidget);
      final old = h.port;
      guard.update(f.Access.pending);
      await t.pump();
      expect(find.text('native', skipOffstage: false), findsNothing);
      guard.update(f.Access.allowed);
      await t.pumpAndSettle();
      expect(find.text('native'), findsOneWidget);
      expect(r.uri.path, '/p/0042');
      expect(h.port, isNot(old));
    },
  );
}
