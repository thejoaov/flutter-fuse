import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fuse_router/fuse_router.dart' as f;

f.Screen screen(String file) =>
    f.Screen(file, (context, p) => Text('$file:${p["id"] ?? ""}'));
Future<f.FuseRouter> start(
  WidgetTester t,
  List<f.Screen> pages, {
  String initial = '/',
  List<f.Layout> layouts = const [],
  List<f.Guard> guards = const [],
}) async {
  final router = f.FuseRouter(
    f.RouteManifest(screens: pages, layouts: layouts),
    initialLocation: initial,
    guards: guards,
  );
  await t.pumpWidget(MaterialApp.router(routerConfig: router));
  await t.pumpAndSettle();
  addTearDown(router.dispose);
  return router;
}

void main() {
  test('file priority, grouped paths and encoding', () {
    final m = f.Matcher([
      'docs/[...slug]',
      'docs/[id]',
      'docs/new',
      '(home)/p/[id]',
      '(search)/p/[id]',
    ]);
    expect(m.match(Uri.parse('/docs')), isNull);
    expect(m.match(Uri.parse('/docs/new'))!.file, 'docs/new');
    expect(m.match(Uri.parse('/docs/1'))!.file, 'docs/[id]');
    expect(m.match(Uri.parse('/docs/a/b'))!.params.getAll('slug'), ['a', 'b']);
    final d = m.match(Uri.parse('/(search)/p/0042?id=99&tag=a&tag=b'))!;
    expect(d.file, '(search)/p/[id]');
    expect(d.uri.path, '/p/0042');
    expect(d.params.getAll('tag'), ['a', 'b']);
    expect(d.params['id'], '0042');
    expect(d.params.query['id'], '99');
    expect(f.buildHref('p/[id]', {'id': 'a/b'}), '/p/a%2Fb');
  });
  testWidgets('push, navigate, replace, params and result', (t) async {
    final r = await start(t, [
      screen('index'),
      screen('profile/[id]'),
      screen('settings'),
    ]);
    final first = r.push<String>('/profile/42?tab=likes');
    await t.pumpAndSettle();
    expect(find.text('profile/[id]:42'), findsOneWidget);
    final second = r.push<String>('/profile/42');
    await t.pumpAndSettle();
    r.push<void>('/settings');
    await t.pumpAndSettle();
    r.navigate('/profile/42?q=dart&page=3');
    await t.pumpAndSettle();
    r.setParams({'q': 'x', 'page': null, 'empty': ''});
    await t.pumpAndSettle();
    expect(r.uri.toString(), '/profile/42?q=x&empty=');
    expect(() => r.setParams({'id': null, 'q': 'y'}), throwsArgumentError);
    expect(r.uri.queryParameters['q'], 'x');
    expect(await r.back(result: 'ok'), isTrue);
    await t.pumpAndSettle();
    expect(await second, 'ok');
    expect(r.uri.queryParameters['tab'], 'likes');
    r.setParams({'id': '99'});
    await t.pumpAndSettle();
    expect(await first, isNull);
    expect(find.text('profile/[id]:99'), findsOneWidget);
    r.dismissTo('/settings');
    await t.pumpAndSettle();
    expect(find.text('settings:'), findsOneWidget);
    r.dismissAll();
    await t.pumpAndSettle();
    expect(await r.back(), false);
  });
  testWidgets('shared groups switch and retain independent stacks', (t) async {
    final r = await start(
      t,
      [
        for (final n in [
          '(home)/index',
          '(search)/search',
          '(home)/profile/[id]',
          '(search)/profile/[id]',
        ])
          screen(n),
      ],
      layouts: [const f.Layout('', kind: f.LayoutKind.tabs)],
    );
    r.push<void>('/profile/42');
    await t.pumpAndSettle();
    expect(find.text('(home)/profile/[id]:42'), findsOneWidget);
    await t.tap(find.text('(search)'));
    await t.pumpAndSettle();
    r.push<void>('/profile/42');
    await t.pumpAndSettle();
    expect(find.text('(search)/profile/[id]:42'), findsOneWidget);
    await t.tap(find.text('(search)'));
    await t.pumpAndSettle();
    expect(find.text('(search)/search:'), findsOneWidget);
    await r.back();
    await t.pumpAndSettle();
    expect(find.text('(home)/profile/[id]:42'), findsOneWidget);
    await r.back();
    await t.pumpAndSettle();
    expect(r.uri.path, '/');
  });
  testWidgets('focus, pending and logout revoke even a blocked form', (
    t,
  ) async {
    final guard = f.Guard('private');
    int starts = 0, stops = 0;
    final r = await start(
      t,
      [
        screen('index'),
        screen('public'),
        f.Screen('private', (context, p) {
          f.useFocusEffect(context, () {
            starts++;
            return () {
              stops++;
            };
          });
          return const PopScope(canPop: false, child: Text('private'));
        }),
      ],
      guards: [guard],
    );
    r.push<void>('/private');
    await t.pump();
    expect(starts, 0);
    guard.update(f.Access.allowed);
    await t.pumpAndSettle();
    expect(starts, 1);
    expect(await r.back(), true);
    await t.pumpAndSettle();
    expect(r.uri.path, '/private');
    r.replace('/public');
    await t.pumpAndSettle();
    expect(r.uri.path, '/private');
    guard.update(f.Access.pending);
    await t.pump();
    expect(stops, 1);
    guard.update(f.Access.allowed);
    await t.pumpAndSettle();
    expect(starts, 2);
    r.push<void>('/public');
    await t.pumpAndSettle();
    expect(stops, 2);
    r.dismissAll();
    await t.pumpAndSettle();
    expect(r.uri.path, '/private');
    r.push<void>('/public');
    await t.pumpAndSettle();
    guard.update(f.Access.denied);
    await t.pumpAndSettle();
    expect(find.text('private', skipOffstage: false), findsNothing);
    await r.back();
    await t.pumpAndSettle();
    expect(r.uri.path, '/');
  });
}
