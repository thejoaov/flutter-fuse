import 'package:fuse_router_generator/fuse_router_generator.dart';
import 'package:test/test.dart';

const profile = '''
import SwiftUI
private struct Row: View { var body: some View { EmptyView() } }
struct Profile: View {
    let id: String
    @FuseQuery var tag: [String]?
    @FuseQuery var tab: String = "overview"
    var body: some View { Text(id) }
}
''';
const compose = '''
package demo
@Composable private fun Row() {}
@Composable fun Profile(id: String, @FuseQuery tag: List<String>? = null) {}
''';
const page = 'class Page extends StatelessWidget {}';
void main() {
  test(
    'native siblings share one URL and merge arguments across languages',
    () {
      final native = NativeRoutes();
      final code = generateRoutes({
        'lib/app/profile/[id].dart': page,
        'lib/app/profile/[id].swift': profile,
        'lib/app/profile/[id].kt': compose,
        'lib/app/_components/unrelated.dart': 'invalid',
        'lib/app/_components/private/NoScreen.kt': 'invalid',
        'lib/app/data.native.dart': 'invalid',
      }, native: native);
      expect('fuse.Screen('.allMatches(code).length, 1);
      expect(
        code,
        contains('TargetPlatform.iOS, native.TargetPlatform.android'),
      );
      expect(code, contains('r0.Page()'));
      expect(code, contains('List<String>? tag, String? tab'));
      expect(
        (native.toJson()['swiftAdapters'] as Map)['lib/app/profile/[id].swift'],
        contains('route.query.first("tab") ?? "overview"'),
      );
      expect(native.entries['kt']!.single, contains('demo.Profile('));
      expect(native.entries['kt']!.single, isNot(contains('"tab"')));
      for (final helpers in native.helpers.values) {
        expect(helpers.single, contains('"tab"'));
        expect(helpers.single, contains('"tag"'));
      }
    },
  );

  test('Swift defaults and private views stay local to each index.swift', () {
    final native = NativeRoutes();
    final sources = {
      for (final screen in ['Home', 'Search'])
        'lib/app/($screen)/index.swift':
            '''
private let defaultTab = "$screen"
fileprivate
struct Row: View { var body: some View { Text(defaultTab) } }
struct ${screen}Screen: View {
  @FuseQuery var tab: String = defaultTab
  var body: some View { Row() }
}
''',
    };
    generateRoutes(sources, native: native);
    final adapters = native.toJson()['swiftAdapters'] as Map;
    expect(adapters.keys, unorderedEquals(sources.keys));
    for (final (i, name) in ['Home', 'Search'].indexed) {
      expect(
        adapters['lib/app/($name)/index.swift'],
        contains('${name}Screen(tab: route.query.first("tab") ?? defaultTab)'),
      );
      expect(
        native.entries['swift']![i],
        contains('fuseRouteAdapter$i(route)'),
      );
    }
    expect(native.entries['swift']!.join(), isNot(contains('defaultTab')));
  });

  test(
    'implicit Kotlin packages isolate equal names and follow source paths',
    () {
      const home = 'lib/app/(home)/index.kt';
      const search = 'lib/app/(search)/index.kt';
      const helper = 'lib/app/_components/Title.kt';
      const explicit = 'lib/app/shop.kt';
      const source = '''
/*
package ignored
*/
private data class UiState(val title: String)
private object Defaults { const val title = "home" }
@Composable fun Screen(@FuseQuery title: String = Defaults.title) {}
''';
      final files = {
        home: source,
        search: source,
        helper: 'private object Defaults',
        explicit: 'package example.shop\n@Composable fun Shop() {}',
      };
      final native = NativeRoutes();
      generateRoutes(files, native: native);
      final packages = native.toJson()['kotlinPackages'] as Map;
      expect(packages.keys, unorderedEquals([home, search, helper]));
      expect(packages.values.toSet(), hasLength(3));
      expect(native.entries['kt'], hasLength(3));
      final entries = native.entries['kt']!.join();
      expect(entries, contains('example.shop.Shop()'));
      for (final path in [home, search]) {
        expect(entries, contains('${packages[path]}.FuseRouteAdapter'));
        final adapter = (native.toJson()['kotlinAdapters'] as Map)[path];
        expect(adapter, contains('?: Defaults.title'));
      }
      final updated = NativeRoutes();
      generateRoutes({
        for (final e in files.entries)
          if (e.key != search && e.key != home) e.key: e.value,
        'lib/app/a.kt': source,
        home: source.replaceAll('home', 'updated'),
      }, native: updated);
      final next = updated.toJson()['kotlinPackages'] as Map;
      expect(next[home], packages[home]);
      expect(next[helper], packages[helper]);
      expect(next.values, isNot(contains(packages[search])));
    },
  );

  test('native-only routes stay gated and helpers remain cross-platform', () {
    final native = NativeRoutes();
    final code = generateRoutes({
      'lib/app/(one,two)/docs/[...slug].kt':
          '@Composable fun Docs(slug: List<String>) {}',
      'lib/app/search.swift': 'struct Search: View {}',
    }, native: native);
    expect('if (fuse.supportsNativeRoute('.allMatches(code).length, 3);
    expect(native.entries['kt']!.single, contains('route.path.all("slug")!!'));
    expect(native.helpers['swift'], hasLength(2));
    expect(code, contains('required List<String> slug'));
    expect(
      generateRoutes({'lib/app/index.dart': page}),
      isNot(contains('fuse_native')),
    );
    expect(
      () => generateRoutes({
        'lib/app/search.swift': profile,
      }, hasNativeDependency: false),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'action',
          contains('fuse native setup'),
        ),
      ),
    );
  });
  test('explicit selection ignores comments, private helpers and literal declarations', () {
    for (final swift in [true, false]) {
      final file = swift ? 'lib/app/x.swift' : 'lib/app/x.kt';
      final a = swift ? 'struct A: View {}' : '@Composable fun A() {}';
      final b = swift ? 'struct B: View {}' : '@Composable fun B() {}';
      for (final source in [
        '// $a',
        '$a\n$b',
        '// @FuseRoute\n$a\n// @FuseRoute\n$b',
      ]) {
        expect(() => generateRoutes({file: source}), throwsFormatException);
      }
      final out = NativeRoutes();
      generateRoutes({file: '/* $b */\n$a\n// @FuseRoute\n$b'}, native: out);
      expect(out.entries[swift ? 'swift' : 'kt']!.single, contains('B()'));
    }
  });
  test(
    'Swift type collisions and query shape conflicts identify both inputs',
    () {
      for (final pair in [
        {
          'lib/app/(a)/index.swift': profile,
          'lib/app/(b)/index.swift': profile,
        },
        {
          'lib/app/x.swift': profile,
          'lib/app/x.kt': compose.replaceAll('List<String>', 'String'),
        },
      ]) {
        expect(
          () => generateRoutes(pair),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'files',
              allOf(contains(pair.keys.first), contains(pair.keys.last)),
            ),
          ),
        );
      }
    },
  );
  test(
    'native entry validation rejects unsupported layouts and argument types',
    () {
      for (final file in [
        {'lib/app/_layout.swift': profile},
        {'lib/app/_layout.kt': compose},
        {'lib/app/[id].kt': compose.replaceAll('id: String', 'id: Int')},
        {'lib/app/[...id].swift': profile},
        {'lib/app/[id].swift': profile.replaceAll('[String]?', '[String]')},
        {'lib/app/[id].kt': compose.replaceAll('? = null', '')},
      ]) {
        expect(() => generateRoutes(file), throwsFormatException);
      }
    },
  );
}
