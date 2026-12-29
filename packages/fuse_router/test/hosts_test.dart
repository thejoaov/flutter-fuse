import 'package:cupertino_ui/cupertino_ui.dart' as c;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fuse_router/fuse_router.dart' as f;

import 'router_test.dart' show screen, start;

void main() {
  testWidgets(
    'new router restores saved sibling tabs while opening a fresh deep link',
    (t) async {
      final manifest = f.RouteManifest(
        screens: [
          for (final s in ['(a)/index', '(a)/p/[id]', '(b)/b', '(b)/other'])
            screen(s),
        ],
        layouts: [
          const f.Layout('', kind: f.LayoutKind.tabs),
          const f.Layout('(a)', anchor: 'index'),
        ],
      );
      final instances = <f.FuseRouter>[];
      String startup = '/';
      await t.pumpWidget(
        _RestartHost(() {
          final r = f.FuseRouter(manifest, initialLocation: startup);
          instances.add(r);
          return r;
        }),
      );
      await t.pumpAndSettle();
      instances.last.push<void>('/p/1');
      await t.pumpAndSettle();
      await t.tap(find.text('(b)'));
      await t.pumpAndSettle();
      instances.last.push<void>('/other?x=2');
      await t.pumpAndSettle();
      startup = '/p/3';
      await t.restartAndRestore();
      await t.pumpAndSettle();
      expect(instances, hasLength(2));
      final r = instances.last;
      expect(r.uri.path, '/p/3');
      await r.back();
      await t.pumpAndSettle();
      expect(r.uri.path, '/');
      await t.tap(find.text('(b)'));
      await t.pumpAndSettle();
      expect(r.uri.toString(), '/other?x=2');
    },
  );
  testWidgets('router hosts and primary stay independent', (t) async {
    final manifest = f.RouteManifest(
      screens: [screen('index'), screen('p/[id]')],
    );
    final primary = f.setPrimaryRouter(
      f.FuseRouter(manifest, initialLocation: '/'),
    );
    addTearDown(primary.dispose);
    await t.pumpWidget(const f.FuseApp());
    await t.pumpAndSettle();
    f.router.push<void>('/p/42');
    await t.pumpAndSettle();
    expect(find.text('p/[id]:42'), findsOneWidget);
    for (final host in <Widget Function(f.FuseRouter)>[
      (r) => MaterialApp.router(routerConfig: r),
      (r) => c.CupertinoApp.router(routerConfig: r),
      (r) => WidgetsApp.router(color: const Color(0xff000000), routerConfig: r),
      (r) => f.FuseApp.material(routerConfig: r),
      (r) => f.FuseApp.cupertino(routerConfig: r),
    ]) {
      final other = f.FuseRouter(manifest, initialLocation: '/p/73');
      await t.pumpWidget(host(other));
      await t.pumpAndSettle();
      final ctx = t.element(find.text('p/[id]:73'));
      expect(f.useRouter(ctx), same(other));
      f.useRouter(ctx).replace('/p/11');
      await t.pumpAndSettle();
      expect(other.uri.path, '/p/11');
      expect(f.router.uri.path, '/p/42');
      await t.pumpWidget(const SizedBox());
      other.dispose();
      expect(f.router, same(primary));
    }
  });

  testWidgets(
    'adaptive Cupertino edge gestures transfer focus only on commit',
    (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        final log = <String>[];
        final r = f.FuseRouter(
          f.RouteManifest(
            screens: [
              for (final n in ['index', 'two'])
                f.Screen(n, (context, p) {
                  f.useFocusEffect(context, () {
                    log.add('+$n');
                    return () => log.add('-$n');
                  });
                  return Text(n);
                }),
            ],
          ),
          initialLocation: '/',
        );
        addTearDown(r.dispose);
        await t.pumpWidget(f.FuseApp(routerConfig: r));
        await t.pumpAndSettle();
        expect(find.byType(c.CupertinoApp), findsOneWidget);
        r.push<void>('/two');
        await t.pumpAndSettle();
        final original = List.of(log);
        final drag = await t.startGesture(const Offset(1, 280));
        await drag.moveBy(const Offset(70, 0));
        await t.pump();
        await drag.moveBy(const Offset(60, 0));
        await t.pump(const Duration(milliseconds: 350));
        await drag.cancel();
        await t.pumpAndSettle();
        expect(log, original);
        expect(r.uri.path, '/two');
        await t.flingFrom(const Offset(2, 240), const Offset(660, 0), 1800);
        await t.pumpAndSettle();
        expect(r.uri.path, '/');
        expect(log.where((s) => s == '-two'), hasLength(1));
        expect(log.where((s) => s == '+index'), hasLength(2));
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets('nested slot, stack, drawer and tabs resolve automatically', (
    t,
  ) async {
    final r = await start(
      t,
      [
        screen('index'),
        screen('more/index'),
        screen('more/choices/index'),
        screen('more/choices/b'),
      ],
      layouts: [
        f.Layout(
          '',
          kind: f.LayoutKind.slot,
          builder: (_) => const Scaffold(body: f.Slot()),
        ),
        const f.Layout('more', kind: f.LayoutKind.drawer),
        const f.Layout('more/choices', kind: f.LayoutKind.tabs),
      ],
    );
    r.push<void>('/more/choices/b');
    await t.pumpAndSettle();
    expect(find.byType(f.Drawer), findsOneWidget);
    expect(find.byType(f.Tabs), findsOneWidget);
    expect(find.text('more/choices/b:'), findsOneWidget);
    await r.back();
    await t.pumpAndSettle();
    expect(r.uri.path, '/more/choices');
    await r.back();
    await t.pumpAndSettle();
    expect(r.uri.path, '/more');
    await r.back();
    await t.pumpAndSettle();
    expect(r.uri.path, '/');
  });

  testWidgets('unknown path differs from a widget build error', (t) async {
    final r = f.FuseRouter(
      f.RouteManifest(
        screens: [
          f.Screen('error', (_, p) => throw StateError('builder failed')),
          screen('index'),
        ],
        notFound: (_, p) => const Text('missing'),
      ),
      initialLocation: '/unknown',
    );
    addTearDown(r.dispose);
    await t.pumpWidget(f.FuseApp.material(routerConfig: r));
    await t.pumpAndSettle();
    expect(find.text('missing'), findsOneWidget);
    r.replace('/error');
    await t.pump();
    expect(t.takeException(), isA<StateError>());
    expect(r.uri.path, '/error');
  });

  testWidgets('Flutter restores tab histories after restart', (t) async {
    final manifest = f.RouteManifest(
      screens: [
        for (final name in ['(a)/index', '(a)/detail', '(b)/b', '(b)/other'])
          screen(name),
      ],
      layouts: [const f.Layout('', kind: f.LayoutKind.tabs)],
    );
    final r = f.FuseRouter(manifest, initialLocation: '/');
    addTearDown(r.dispose);
    await t.pumpWidget(
      f.FuseApp.material(routerConfig: r, restorationScopeId: 'host'),
    );
    await t.pumpAndSettle();
    r.push<void>('/detail?q=one');
    await t.pumpAndSettle();
    await t.tap(find.text('(b)'));
    await t.pumpAndSettle();
    r.push<void>('/other?q=two');
    await t.pumpAndSettle();
    await t.restartAndRestore();
    await t.pumpAndSettle();
    expect(r.uri.toString(), '/other?q=two');
    await t.tap(find.text('(a)'));
    await t.pumpAndSettle();
    expect(r.uri.toString(), '/detail?q=one');
  });
}

class _RestartHost extends StatefulWidget {
  const _RestartHost(this.create);
  final f.FuseRouter Function() create;
  @override
  State<_RestartHost> createState() => _RestartState();
}

class _RestartState extends State<_RestartHost> {
  late final router = widget.create();
  @override
  Widget build(BuildContext context) =>
      MaterialApp.router(routerConfig: router, restorationScopeId: 'restart');
  @override
  void dispose() {
    router.dispose();
    super.dispose();
  }
}
