import 'package:flutter_test/flutter_test.dart';
import 'package:fuse_router/fuse_router.dart' as fuse;
import 'package:fuse_router_example/app/(home,search)/profile/%5Bid%5D.dart';
import 'package:fuse_router_example/routes.g.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('generated helpers encode path and query values separately', () {
    expect(Routes.profile(id: '42'), '/profile/42');
    final uri = Uri.parse(Routes.profile(id: 'a /?#b', tab: 'one & two'));
    expect(uri.pathSegments, ['profile', 'a /?#b']);
    expect(uri.queryParameters, {'tab': 'one & two'});
  });
  testWidgets('generated constructor and context keep path values textual', (
    t,
  ) async {
    final r = createFuseRouter(
      initialLocation: '/profile/0042?id=99&tag=a&tag=b&tab=posts&tab=likes',
    );
    addTearDown(r.dispose);
    await t.pumpWidget(MaterialApp.router(routerConfig: r));
    await t.pumpAndSettle();
    final page = t.widget<Profile>(find.byType(Profile));
    expect(page.id, '0042');
    expect(page.tab, 'posts');
    final p = fuse.useLocalSearchParams(t.element(find.byType(Profile)));
    expect(p['id'], '0042');
    expect(p.getAll('id'), ['0042']);
    expect(p.query['id'], '99');
    expect(p.getAll('tag'), ['a', 'b']);
    expect(p.getAll('absent'), isEmpty);
    r.navigate('/(search)/profile/0042');
    await t.pumpAndSettle();
    expect(r.uri.toString(), '/profile/0042');
    expect(find.text('(search) / overview'), findsOneWidget);
    expect(t.widget<Profile>(find.byType(Profile)).tab, 'overview');
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}
