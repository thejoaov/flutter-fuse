import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuse_router/fuse_router.dart' as f;
import 'package:material_ui/material_ui.dart';

import 'router_test.dart' show screen, start;

void main() {
  testWidgets(
    'navigate and dismissTo keep widget identity while replace resets it',
    (t) async {
      final r = await start(t, [
        screen('index'),
        screen('preview'),
        f.Screen('p/[id]', (ctx, p) => const Scaffold(body: TextField())),
      ]);
      r.push<void>('/p/42?page=3');
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'first');
      r.push<void>('/p/42');
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'second');
      r.push<void>('/preview');
      await t.pumpAndSettle();
      r.dismissTo('/p/42?tab=likes');
      await t.pumpAndSettle();
      expect(find.text('second'), findsOneWidget);
      r.navigate('/p/42?tab=posts');
      await t.pumpAndSettle();
      expect(find.text('second'), findsOneWidget);
      r.replace('/p/42?tab=posts');
      await t.pumpAndSettle();
      expect(find.text('second'), findsNothing);
      await r.back();
      await t.pumpAndSettle();
      expect(find.text('first'), findsOneWidget);
      expect(r.uri.queryParameters['page'], '3');
    },
  );
  testWidgets('transparent modals and sheets suspend only navigation focus', (
    t,
  ) async {
    final events = <String>[];
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final r = await start(
      t,
      [
        f.Screen('index', (ctx, p) {
          f.useFocusEffect(ctx, () {
            events.add('+');
            return () => events.add('-');
          });
          return const Text('root');
        }),
        screen('dialog'),
        screen('sheet'),
      ],
      layouts: [
        f.Layout(
          '',
          builder: (_) => const f.Stack(
            children: [
              f.StackScreen(
                name: 'dialog',
                options: f.StackOptions(
                  headerShown: false,
                  presentation: f.Presentation.transparentModal,
                ),
              ),
              f.StackScreen(
                name: 'sheet',
                options: f.StackOptions(
                  headerShown: false,
                  presentation: f.Presentation.formSheet,
                ),
              ),
            ],
          ),
        ),
      ],
    );
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(events, ['+']);
    for (final path in ['/dialog', '/sheet']) {
      r.push<void>(path);
      await t.pumpAndSettle();
      expect(events.last, '-');
      await r.back();
      await t.pumpAndSettle();
    }
    expect(events, ['+', '-', '+', '-', '+']);
  });
  testWidgets('catch-all updates reject the entire invalid change', (t) async {
    final r = await start(t, [
      screen('docs/[...slug]'),
      screen('docs/index'),
    ], initial: '/docs/a/b?tag=old');
    expect(
      () => r.setParams({'slug': <String>[], 'tag': 'new'}),
      throwsArgumentError,
    );
    expect(r.uri.toString(), '/docs/a/b?tag=old');
    r.setParams({
      'slug': ['x', 'y/z'],
    });
    await t.pumpAndSettle();
    expect(r.uri.toString(), '/docs/x/y%2Fz?tag=old');
    r.navigate('/docs');
    await t.pumpAndSettle();
    expect(find.text('docs/index:'), findsOneWidget);
  });
  testWidgets('pending restoration checks the saved owner before building', (
    t,
  ) async {
    final guard = f.Guard(
      'private',
      access: f.Access.allowed,
      sessionKey: 'A',
      loading: (_) => const Text('wait'),
    );
    final r = await start(
      t,
      [screen('index'), screen('private')],
      guards: [guard],
    );
    r.push<void>('/private?q=old');
    await t.pumpAndSettle();
    final saved = r.routerDelegate.currentConfiguration!;
    for (final account in ['A', 'B']) {
      guard.update(f.Access.pending, sessionKey: null);
      await t.pumpAndSettle();
      await (r.routeInformationProvider! as PlatformRouteInformationProvider)
          .didPushRouteInformation(saved);
      await t.pumpAndSettle();
      expect(find.text('wait'), findsOneWidget);
      expect(find.text('private:', skipOffstage: false), findsNothing);
      guard.update(f.Access.allowed, sessionKey: account);
      await t.pumpAndSettle();
      expect(r.uri.toString(), account == 'A' ? '/private?q=old' : '/');
    }
  });
  testWidgets('a dynamic layout passes its own segments to sibling tabs', (
    t,
  ) async {
    final r = await start(
      t,
      [screen('team/[team]/index'), screen('team/[team]/settings')],
      initial: '/team/0042',
      layouts: [const f.Layout('team/[team]', kind: f.LayoutKind.tabs)],
    );
    await t.tap(find.text('settings'));
    await t.pumpAndSettle();
    expect(r.uri.path, '/team/0042/settings');
    await r.back();
    await t.pumpAndSettle();
    expect(r.uri.path, '/team/0042');
  });
  testWidgets('declared tabs precede index and automatically sorted children', (
    t,
  ) async {
    final r = await start(
      t,
      [
        for (final name in [
          'settings',
          'index',
          'favorites',
          'search',
          'profile',
          'person/[id]',
        ])
          screen(name),
      ],
      layouts: [
        f.Layout(
          '',
          kind: f.LayoutKind.tabs,
          builder: (_) => const f.Tabs(
            children: [
              f.TabScreen(name: 'search'),
              f.TabScreen(name: 'profile'),
              f.TabScreen(
                name: 'person/[id]',
                options: f.TabsOptions(href: null),
              ),
            ],
          ),
        ),
      ],
    );
    final bar = t.widget<BottomNavigationBar>(find.byType(BottomNavigationBar));
    expect(bar.items.map((item) => item.label), [
      'search',
      'profile',
      'index',
      'favorites',
      'settings',
    ]);
    expect(bar.currentIndex, 2);
    r.push<void>('/person/42');
    await t.pumpAndSettle();
    expect(r.uri.path, '/person/42');
  });
  testWidgets('predictive gesture can cancel, commit and respect PopScope', (
    t,
  ) async {
    final log = <String>[];
    final r = await start(t, [
      screen('index'),
      f.Screen('open', (ctx, p) {
        f.useFocusEffect(ctx, () {
          log.add('start');
          return () => log.add('stop');
        });
        return const Text('open');
      }),
      f.Screen(
        'locked',
        (_, p) => const PopScope(canPop: false, child: Text('locked')),
      ),
    ]);
    Future<void> gesture(String method, [double progress = 0]) async {
      final data = const StandardMethodCodec().encodeMethodCall(
        MethodCall(method, {
          'touchOffset': [10.0, 200.0],
          'progress': progress,
          'swipeEdge': 0,
        }),
      );
      await t.binding.defaultBinaryMessenger.handlePlatformMessage(
        'flutter/backgesture',
        data,
        (_) {},
      );
      await t.pump();
    }

    r.push<void>('/open');
    await t.pumpAndSettle();
    final nav = Navigator.of(t.element(find.text('open')));
    await gesture('startBackGesture');
    expect(nav.userGestureInProgress, isTrue);
    await gesture('updateBackGestureProgress', .4);
    await gesture('cancelBackGesture');
    await t.pumpAndSettle();
    expect(log, ['start']);
    expect(r.uri.path, '/open');
    await gesture('startBackGesture');
    await gesture('updateBackGestureProgress', .8);
    await gesture('commitBackGesture');
    await t.pumpAndSettle();
    expect(log, ['start', 'stop']);
    expect(r.uri.path, '/');
    r.push<void>('/locked');
    await t.pumpAndSettle();
    await gesture('startBackGesture');
    expect(nav.userGestureInProgress, isFalse);
    await gesture('commitBackGesture');
    await t.pumpAndSettle();
    expect(r.uri.path, '/locked');
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
    'every multi-pop stops at the blocked entry and keeps its result',
    (t) async {
      final allow = ValueNotifier(false);
      var denied = 0;
      final r = await start(t, [
        screen('index'),
        screen('preview'),
        f.Screen(
          'form/[id]',
          (_, p) => ValueListenableBuilder<bool>(
            valueListenable: allow,
            builder: (ctx, ok, child) => PopScope<Object?>(
              canPop: ok,
              onPopInvokedWithResult: (popped, result) {
                if (!popped) denied++;
              },
              child: Text(p['id']!),
            ),
          ),
        ),
      ]);
      var resolved = false;
      final result = r.push<String>('/form/42')..then((_) => resolved = true);
      await t.pumpAndSettle();
      for (final action in <VoidCallback>[
        r.dismissAll,
        () => r.dismiss(3),
        () => r.dismissTo('/'),
        () => r.navigate('/'),
      ]) {
        r.push<void>('/preview');
        await t.pumpAndSettle();
        action();
        await t.pumpAndSettle();
        expect(r.uri.path, '/form/42');
      }
      expect(await r.back(), isTrue);
      r.replace('/preview');
      r.dismissTo('/preview');
      r.setParams({'id': '43'});
      r.setParams({'tab': 'likes'});
      await t.pumpAndSettle();
      expect(r.uri.toString(), '/form/42?tab=likes');
      expect(resolved, isFalse);
      expect(denied, 8);
      allow.value = true;
      await t.pumpAndSettle();
      await r.back(result: 'Fortaleza');
      await t.pumpAndSettle();
      expect(await result, 'Fortaleza');
      allow.dispose();
    },
  );

  testWidgets('cold denial, redirect and revalidation on another account', (
    t,
  ) async {
    final guard = f.Guard(
      'private',
      access: f.Access.denied,
      redirectTo: '/login',
    );
    final r = await start(
      t,
      [screen('index'), screen('login'), screen('private')],
      initial: '/private',
      guards: [guard],
    );
    expect(r.uri.path, '/login');
    guard.update(f.Access.allowed, sessionKey: 'accountA');
    r.push<void>('/private?draft=old');
    await t.pumpAndSettle();
    final saved = r.routerDelegate.currentConfiguration!;
    guard.update(f.Access.allowed, sessionKey: 'accountB');
    await t.pumpAndSettle();
    await (r.routeInformationProvider! as PlatformRouteInformationProvider)
        .didPushRouteInformation(saved);
    await t.pumpAndSettle();
    expect(r.uri.path, '/login');
    r.push<void>('/private');
    await t.pumpAndSettle();
    guard.update(f.Access.denied);
    await t.pumpAndSettle();
    expect(r.uri.path, '/login');
  });

  testWidgets('inactive tabs preserve scroll and forms between visits', (
    t,
  ) async {
    final scroll = ScrollController();
    var visited = false;
    final r = await start(
      t,
      [
        f.Screen(
          'index',
          (_, p) => Scaffold(
            body: Column(
              children: [
                const TextField(),
                Expanded(
                  child: ListView(
                    controller: scroll,
                    children: [for (int i = 0; i < 100; i++) Text('row $i')],
                  ),
                ),
              ],
            ),
          ),
        ),
        f.Screen('search', (_, p) {
          visited = true;
          return const Text('searching');
        }),
      ],
      layouts: [const f.Layout('', kind: f.LayoutKind.tabs)],
    );
    expect(visited, isFalse);
    await t.enterText(find.byType(TextField), 'draft');
    scroll.jumpTo(260);
    await t.pumpAndSettle();
    await t.tap(find.text('search'));
    await t.pumpAndSettle();
    expect(visited, isTrue);
    await r.back();
    await t.pumpAndSettle();
    expect(scroll.offset, 260);
    expect(find.text('draft'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    scroll.dispose();
  });

  testWidgets('modal layout forwards a typed result to the caller', (t) async {
    final r = await start(
      t,
      [screen('index'), screen('select/city')],
      layouts: [const f.Layout('select')],
    );
    final result = r.push<String>('/select/city');
    await t.pumpAndSettle();
    await r.back(result: 'Fortaleza');
    await t.pumpAndSettle();
    expect(await result, 'Fortaleza');
  });
}
