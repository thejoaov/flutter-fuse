import 'dart:convert';
import 'dart:io';

import 'package:fuse_cli/config.dart';
import 'package:fuse_cli/src/config_io.dart';
import 'package:fuse_cli/src/fingerprint.dart';
import 'package:fuse_cli/src/install.dart';
import 'package:fuse_cli/src/profiles.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory root;
  File write(String name, String contents) =>
      File(p.join(root.path, name))
        ..createSync(recursive: true)
        ..writeAsStringSync(contents);
  setUp(() {
    root = Directory.systemTemp.createTempSync('fuse-profiles-');
    write('pubspec.yaml', 'name: demo\n');
  });
  tearDown(() => root.deleteSync(recursive: true));

  test('profile layers preserve omission and delete inherited values', () {
    write('fuse.yaml', '''
android:
  package: com.demo.app
  permissions: [CAMERA]
ios:
  bundleIdentifier: com.demo.app
extra:
  value: remove
profiles:
  common:
    abstract: true
    identifierSuffix: .internal
    android:
      permissions: [LOCATION]
    extra:
      value: null
  development:
    extends: common
    ios:
      bundleIdentifier: net.demo.dev
  production:
    name: Release
''');
    final catalog = ProfileCatalog(staticMap(root));
    final dev = catalog.select(null, inherited: {});
    final config = resolveConfig(root, dev.request, null);
    expect(config.android.permissions, ['LOCATION']);
    expect(config.android.package, 'com.demo.app.internal');
    expect(config.ios.bundleIdentifier, 'net.demo.dev');
    expect(config.extra, isEmpty);
    expect(catalog.select(null, build: true, inherited: {}).name, 'production');
    expect(() => catalog.select('common'), throwsFormatException);
    expect(
      () =>
          catalog.select('development', inherited: {'FUSE_ENV': 'production'}),
      throwsFormatException,
    );
  });

  test('TOML JSON and yml select the same profile', () {
    for (final (ext, source) in [
      ('toml', '[profiles.preview]\nname="Preview"'),
      ('json', '{"profiles":{"preview":{"name":"Preview"}}}'),
      ('yml', 'profiles:\n  preview:\n    name: Preview'),
    ]) {
      final file = write('fuse.$ext', source);
      final profile = ProfileCatalog(staticMap(root)).select('preview');
      expect(resolveConfig(root, profile.request, null).name, 'Preview');
      file.deleteSync();
    }
  });

  test('Dart catalog and old configure see the selected profile', () {
    FuseProject configure() => FuseProject(
      config: const FuseConfig(android: AndroidConfig(package: 'dev.example')),
      profiles: const {'qa': FuseProfile(identifierSuffix: '.qa', name: 'QA')},
      resolve: (ctx) => ctx.config.copyWith(name: ctx.environment),
    );
    final out = write('catalog.json', '');
    writeCatalog(configure, out.path);
    final catalog = ProfileCatalog(
      {},
      objectMap(jsonDecode(out.readAsStringSync()), 'catalog'),
    );
    final request = catalog.select('qa').request;
    final resolved = resolveConfig(root, request, configure);
    expect(resolved.name, 'qa');
    expect(resolved.android.package, 'dev.example.qa');
    FuseConfig legacy(FuseConfigContext ctx) =>
        ctx.config.copyWith(name: ctx.profile);
    expect(resolveConfig(root, request, legacy).name, 'qa');
  });

  test('cycles, unknown ancestors, duplicate names and unsafe names fail', () {
    for (final profiles in [
      {
        'a': {'extends': 'b'},
        'b': {'extends': 'a'},
      },
      {
        'a': {'extends': 'missing'},
      },
      {'../escape': <String, Object?>{}},
    ]) {
      expect(
        () => ProfileCatalog({'profiles': profiles}),
        throwsFormatException,
      );
    }
    final map = {
      'profiles': {'a': <String, Object?>{}},
    };
    expect(() => ProfileCatalog(map, map), throwsFormatException);
  });

  test('dimension order and Flutter flags stay independent of dotenv', () {
    write('.env.staging', 'FUSE_TEST_URL=public\nPRIVATE_TEST_VALUE=hidden\n');
    final catalog = ProfileCatalog({
      'android': {
        'strategy': 'generated',
        'flavorDimensions': ['brand', 'env'],
      },
      'profiles': {
        'acme-preview': {
          'environment': 'staging',
          'target': 'lib/qa.dart',
          'android': {
            'flavors': {'env': 'preview', 'brand': 'acme'},
          },
          'dartDefines': {'API': r'${FUSE_TEST_URL}'},
        },
      },
    });
    final selection = catalog.select('acme-preview');
    expect(selection.flutterArgs(root, 'android', ['--profile']), [
      '--flavor=acmePreview',
      '--target=lib/qa.dart',
      '--dart-define=API=public',
      '--profile',
    ]);
    for (final flags in [
      ['--flavor', 'beta'],
      ['--dart-define=API=other'],
      ['-t', 'lib/wrong.dart'],
      ['-tlib/wrong.dart'],
      ['-DAPI=private'],
      ['-D', 'API=private'],
      ['--dart-defines=API=private'],
    ]) {
      expect(
        () => selection.flutterArgs(root, 'android', flags),
        throwsFormatException,
      );
    }
    expect(
      selection.flutterArgs(root, 'web', []),
      isNot(contains('--flavor=acmePreview')),
    );
  });

  test('only local complete, unmodified generation can skip', () {
    NativeState state(String id) => NativeState(
      root,
      'android',
      'single',
      {'profile': id},
      opaque: false,
      portable: true,
    );
    write('android/build.gradle', 'base');
    expect(() => state('a').protect(explicit: false), throwsFormatException);
    state('a').promote();
    expect(state('a').unchanged, isTrue);
    expect(state('b').unchanged, isFalse);
    state('b').promote();
    expect(state('a').unchanged, isFalse);
    final ref = state('b').snapshot;
    write('android/app/new.kt', 'manual');
    expect(state('b').compare(ref)['status'], 'unchanged');
    expect(state('b').unchanged, isFalse);
    expect(() => state('b').protect(explicit: false), throwsFormatException);
    expect(() => state('b').protect(explicit: true), returnsNormally);
  });

  test('sharing requires proven native equivalence', () {
    Values entry(String name, String hash, {bool opaque = false}) => {
      'android': {
        'profile': name,
        'flavor': 'group',
        'strategy': 'generated',
        'inputs': {'hash': hash},
        'opaque': opaque,
        'portable': true,
      },
    };
    final a = entry('a', 'one');
    Map<String, NativeState> pair(Values b) => collectStates(root, {
      'siblings': [b],
    }, a);
    expect(pair(entry('b', 'one')).keys, ['android']);
    expect(() => pair(entry('b', 'two')), throwsFormatException);
    expect(() => pair(entry('b', 'one', opaque: true)), throwsFormatException);
  });

  test('Firebase must include the final identifier', () {
    write(
      'google.json',
      '{"client":[{"client_info":{"android_client_info":{"package_name":"dev.app"}}}]}',
    );
    const wrong = FuseConfig(
      android: AndroidConfig(
        package: 'dev.app.qa',
        googleServicesFile: 'google.json',
      ),
    );
    expect(
      () => validateFirebase(root, 'android', wrong),
      throwsFormatException,
    );
    expect(
      () => validateFirebase(
        root,
        'android',
        wrong.copyWith(android: wrong.android.withIdentifier('dev.app')),
      ),
      returnsNormally,
    );
  });

  test('a single declared dimension can use the short flavor spelling', () {
    final profile = ProfileCatalog({
      'android': {
        'strategy': 'generated',
        'flavorDimensions': ['brand'],
      },
      'profiles': {
        'development': {
          'android': {'flavor': 'acme'},
        },
      },
    }).select(null, inherited: const {});
    expect(profile.flavor('android'), 'acme');
    expect((profile.request['android'] as Values)['flavors'], {
      'brand': 'acme',
    });
  });

  test('install companions respect the app generator choice', () {
    final issues = dependencyIssues({
      'dependencies': {'fuse_router': 'any', 'build_runner': 'any'},
    }, null);
    expect(issues, contains('Missing dev dependency fuse_router_builder.'));
    expect(issues.join(), isNot(contains('fuse_router_generator')));
  });

  test(
    'existing Android checks every dimension without editing the project',
    () {
      final file = write(
        'android/app/build.gradle.kts',
        'productFlavors { create("acme") {}\ncreate("preview") {} }',
      );
      final state = NativeState(
        root,
        'android',
        'existing',
        {},
        opaque: false,
        portable: false,
      );
      validateExisting(state, 'acmePreview', ['acme', 'preview']);
      expect(
        () => validateExisting(state, 'acmeProd', ['acme', 'prod']),
        throwsFormatException,
      );
      expect(file.readAsStringSync(), contains('create("preview")'));
    },
  );
}
