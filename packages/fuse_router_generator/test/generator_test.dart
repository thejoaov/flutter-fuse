import 'package:fuse_router_generator/fuse_router_generator.dart';
import 'package:test/test.dart';

const basic = 'class Page extends StatelessWidget {}';
String single(String file, String source) =>
    generateRoutes({'lib/app/$file.dart': source});
void main() {
  test('private query defaults remain in the screen library', () {
    final code = single('page/[id]', """
const _fallback = ['one','two'];
class Page extends StatelessWidget {
  Page({required String id,@Query() List<String> tags=_fallback});
}
""");
    expect(code, contains('if (p.query.containsKey("tags")) #tags:'));
    expect(code, isNot(contains('_fallback')));
    expect(code, contains('#id: p.path["id"]!'));
  });
  test('layout parameters are resolved in the layout scope', () {
    final code = single(
      'team/[team]/_layout',
      'class Layout extends StatelessWidget { Layout({required String team}); }',
    );
    expect(code, contains('final p = fuse.useLocalSearchParams(context)'));
    expect(code, contains('team: p.path["team"]!'));
  });
  test('directory indexes use the same signature as sibling files', () {
    final warnings = <String>[];
    final code = generateRoutes({
      'lib/app/users/index.dart': basic,
      'lib/app/users.dart': basic,
    }, warning: warnings.add);
    expect(warnings.single, contains('Using lib/app/users.dart'));
    expect(code, isNot(contains('users/index')));
  });
  test('public candidates, explicit selection and diagnostics', () {
    expect(
      single('index', '$basic class _Other extends StatefulWidget {}'),
      contains('r0.Page()'),
    );
    const ambiguous = '$basic class Other extends StatefulWidget {}';
    expect(() => single('index', ambiguous), throwsFormatException);
    expect(single('index', '@fuse.Route() $ambiguous'), contains('r0.Page()'));
  });
  test('ties are stable warnings rather than duplicate constructors', () {
    final warnings = <String>[];
    final files = {
      'lib/app/users/[name].dart': basic,
      'lib/app/users/[id].dart': basic,
    };
    final a = generateRoutes(files, warning: warnings.add);
    expect(warnings.single, contains('Using lib/app/users/[id].dart'));
    expect(a, generateRoutes(Map.fromEntries(files.entries.toList().reversed)));
    expect(a, isNot(contains('[name]')));
  });
  test('group expansion, named path, repeated query and default', () {
    final code = single('(home,search)/profile/[id]', """
class Profile extends StatelessWidget {
 const Profile({super.key,required this.id,@fuse.Query() this.tag,@fuse.Query() this.tab='all',this.internal});
 final String id;
 final String? internal;
 final List<String>? tag;
 final String tab;
}
""");
    expect(code, contains('(home)/profile/[id]'));
    expect(code, contains('(search)/profile/[id]'));
    expect(
      code,
      contains(
        'String profile({required String id, List<String>? tag, String? tab})',
      ),
    );
    expect(code, contains('p.query.getAll("tag")'));
    expect(code, contains(": 'all'"));
    expect(code, isNot(contains('internal')));
  });
  test('reject required query and invalid path types', () {
    expect(
      () => single(
        'search',
        'class Q extends StatelessWidget { Q({@Query() required String filter}); }',
      ),
      throwsFormatException,
    );
    expect(
      () => single(
        '[id]',
        'class Q extends StatelessWidget { Q({required int id}); }',
      ),
      throwsFormatException,
    );
    expect(
      () => single(
        '[...slug]',
        'class Q extends StatelessWidget { Q({required String slug}); }',
      ),
      throwsFormatException,
    );
    expect(
      single(
        '[...slug]',
        'class Q extends StatelessWidget { Q({required List<String> slug}); }',
      ),
      contains('p.path.getAll'),
    );
  });
}
