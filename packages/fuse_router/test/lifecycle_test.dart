import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fuse_router/fuse_router.dart' as f;

import 'router_test.dart' show start, screen;

void main() {
  testWidgets('anchor and modal leave parent in place on oversized dismiss', (
    t,
  ) async {
    final r = await start(
      t,
      [
        screen('index'),
        screen('order/address'),
        screen('order/pay'),
        screen('order/check'),
      ],
      initial: '/order/pay',
      layouts: [
        f.Layout(
          '',
          anchor: 'index',
          builder: (_) => const f.Stack(
            children: [
              f.StackScreen(
                name: 'order',
                options: f.StackOptions(
                  headerShown: false,
                  presentation: f.Presentation.modal,
                ),
              ),
            ],
          ),
        ),
        const f.Layout('order', anchor: 'address'),
      ],
    );
    r.push<void>('/order/check');
    await t.pumpAndSettle();
    r.dismiss(3);
    await t.pumpAndSettle();
    expect(r.uri.path, '/order/address');
    r.dismissAll();
    await t.pumpAndSettle();
    expect(r.uri.path, '/order/address');
    expect(await r.back(), true);
    await t.pumpAndSettle();
    expect(r.uri.path, '/');
  });
  testWidgets('dialogs, sheets, dependencies and app activity clean once', (
    t,
  ) async {
    final actions = <String>[];
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final r = await start(t, [
      f.Screen('index', (ctx, p) {
        final tab = p['tab'] ?? 'first';
        f.useFocusEffect(
          ctx,
          () {
            actions.add('+$tab');
            return () => actions.add('-$tab');
          },
          dependencies: [tab],
          onlyWhenAppActive: true,
        );
        return const Scaffold(body: Text('page'));
      }),
    ]);
    expect(actions, ['+first']);
    r.setParams({'x': '1'});
    await t.pumpAndSettle();
    expect(actions, ['+first']);
    r.setParams({'tab': 'next'});
    await t.pumpAndSettle();
    expect(actions, ['+first', '-first', '+next']);
    final ctx = t.element(find.text('page'));
    showDialog<void>(
      context: ctx,
      builder: (_) => const AlertDialog(title: Text('dialog')),
    );
    await t.pumpAndSettle();
    expect(actions.last, '-next');
    await r.back();
    await t.pumpAndSettle();
    expect(actions.last, '+next');
    showModalBottomSheet<void>(
      context: ctx,
      builder: (_) => const Text('sheet'),
    );
    await t.pumpAndSettle();
    expect(actions.last, '-next');
    await r.back();
    await t.pumpAndSettle();
    expect(actions.last, '+next');
    ScaffoldMessenger.of(ctx)
        .showSnackBar(const SnackBar(content: Text('tip')));
    await t.pumpAndSettle();
    expect(actions.length, 7);
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      t.binding.handleAppLifecycleStateChanged(state);
    }
    expect(actions.skip(7), ['-next', '+next']);
  });
  testWidgets('pending link, identity changes and denied entry points', (
    t,
  ) async {
    final g = f.Guard('private', loading: (_) => const Text('wait'));
    var builds = 0;
    final r = await start(
      t,
      [
        screen('index'),
        screen('help'),
        f.Screen('private', (_, p) {
          builds++;
          return const Scaffold(body: TextField());
        }),
      ],
      initial: '/private',
      guards: [g],
      layouts: [const f.Layout('', anchor: 'help')],
    );
    expect(builds, 0);
    expect(find.text('wait'), findsOneWidget);
    g.update(f.Access.allowed, sessionKey: 'a');
    await t.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await t.enterText(find.byType(TextField), 'draft');
    g.update(f.Access.pending);
    await t.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    g.update(f.Access.allowed);
    await t.pumpAndSettle();
    expect(find.text('draft'), findsOneWidget);
    g.update(f.Access.allowed, sessionKey: 'b');
    await t.pumpAndSettle();
    expect(find.text('draft', skipOffstage: false), findsNothing);
    g.update(f.Access.denied);
    await t.pumpAndSettle();
    expect(r.uri.path, '/help');
    r.navigate('/private');
    await t.pumpAndSettle();
    expect(r.uri.path, '/help');
  });
  testWidgets('restore both branches and override the destination only', (
    t,
  ) async {
    final r = await start(
      t,
      [
        for (final f in [
          '(home)/index',
          '(search)/search',
          '(home)/p/[id]',
          '(search)/p/[id]',
        ])
          screen(f),
      ],
      layouts: [const f.Layout('', kind: f.LayoutKind.tabs)],
    );
    r.push<void>('/p/42');
    await t.pumpAndSettle();
    await t.tap(find.text('(search)'));
    await t.pumpAndSettle();
    r.push<void>('/p/11?tab=q');
    await t.pumpAndSettle();
    final saved = r.routerDelegate.currentConfiguration!;
    final provider =
        r.routeInformationProvider! as PlatformRouteInformationProvider;
    await provider.didPushRouteInformation(
      RouteInformation(uri: Uri.parse('/p/99')),
    );
    await t.pumpAndSettle();
    expect(find.text('(home)/p/[id]:99'), findsOneWidget);
    await provider.didPushRouteInformation(saved);
    await t.pumpAndSettle();
    expect(find.text('(search)/p/[id]:11'), findsOneWidget);
    expect(r.uri.queryParameters['tab'], 'q');
    await provider.didPushRouteInformation(
      RouteInformation(uri: Uri.parse('/p/87')),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('(search)'));
    await t.pumpAndSettle();
    expect(find.text('(search)/p/[id]:11'), findsOneWidget);
  });
  testWidgets(
    'logout removes private screens from hidden and visible branches',
    (t) async {
      final guards = [
        for (final g in ['(a)', '(b)'])
          f.Guard('$g/private', access: f.Access.allowed),
      ];
      final r = await start(
        t,
        [
          for (final n in [
            '(a)/index',
            '(b)/b',
            '(a)/private',
            '(b)/private',
            '(b)/public',
          ])
            screen(n),
        ],
        layouts: [const f.Layout('', kind: f.LayoutKind.tabs)],
        guards: guards,
      );
      r.push<void>('/private');
      await t.pumpAndSettle();
      await t.tap(find.text('(b)'));
      await t.pumpAndSettle();
      r.push<void>('/private');
      await t.pumpAndSettle();
      final stale = r.routerDelegate.currentConfiguration!;
      r.push<void>('/public');
      await t.pumpAndSettle();
      for (final g in guards) {
        g.update(f.Access.denied);
      }
      await t.pumpAndSettle();
      expect(r.uri.path, '/public');
      expect(find.textContaining('private', skipOffstage: false), findsNothing);
      await (r.routeInformationProvider! as PlatformRouteInformationProvider)
          .didPushRouteInformation(stale);
      await t.pumpAndSettle();
      expect(find.textContaining('private', skipOffstage: false), findsNothing);
      expect(r.uri.path, '/b');
    },
  );
  testWidgets('tab order and implicit initial tab without index', (t) async {
    final r = await start(
      t,
      [screen('a'), screen('b'), screen('hidden'), screen('user/[id]')],
      layouts: [
        f.Layout(
          '',
          kind: f.LayoutKind.tabs,
          builder: (_) => const f.Tabs(
            children: [
              f.TabScreen(name: 'b'),
              f.TabScreen(name: 'hidden', options: f.TabsOptions(href: null)),
              f.TabScreen(
                name: 'user/[id]',
                options: f.TabsOptions(href: '/user/5', title: 'person'),
              ),
            ],
          ),
        ),
      ],
    );
    expect(r.uri.path, '/b');
    expect(find.text('hidden'), findsNothing);
    expect(
      t.getCenter(find.text('person')).dx,
      lessThan(t.getCenter(find.text('a').last).dx),
    );
    await t.tap(find.text('person'));
    await t.pumpAndSettle();
    expect(r.uri.path, '/user/5');
    r.navigate('/hidden');
    await t.pumpAndSettle();
    expect(r.uri.path, '/hidden');
  });
}
