import 'dart:io';

import 'package:fuse_cli/src/compatibility.dart';
import 'package:fuse_cli/src/config_io.dart';
import 'package:fuse_cli/src/native_modules/contract.dart';
import 'package:fuse_cli/src/native_modules/dart_writer.dart';
import 'package:fuse_cli/src/native_modules/discovery.dart';
import 'package:fuse_cli/src/native_modules/generate.dart';
import 'package:fuse_cli/src/native_modules/kotlin_writer.dart';
import 'package:fuse_cli/src/native_modules/native_modules.dart'
    hide NativeModuleSet, discoverNativeModules;
import 'package:fuse_cli/src/native_modules/swift_writer.dart';
import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';
import 'package:package_config/package_config.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _import = "import 'package:fuse_native/fuse_native.dart';\n";
const _battery = '''
$_import
/// Reads the battery.
@NativeModule()
abstract class BatterySpec {
  /// From 0 to 100.
  Future<int?> level({bool exact = false});
}
''';
const _player = '''
$_import
@NativeView()
abstract class PlayerSpec {
  String get context;
  List<double>? get in_;
  void onEnded(int seconds);
  void event();
}
''';

NativeContract _one(String members, {bool view = false}) =>
    parseContracts(
      '@Native${view ? 'View' : 'Module'}()\nabstract class DemoSpec {\n$members\n}',
      path: 'demo.native.dart',
    ).single;

Matcher _fails(String message) => throwsA(
  isA<FormatException>().having(
    (error) => error.message,
    'message',
    contains(message),
  ),
);

void main() {
  late Directory root;

  File file(String path) => File(p.join(root.path, path));
  File write(String path, String content) =>
      file(path)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(content);
  PackageConfig packages([List<String> local = const []]) => PackageConfig([
    for (final path in local)
      Package(p.basename(path), Directory(p.join(root.path, path)).uri),
  ]);
  NativeModuleSet discover([List<String> local = const []]) =>
      discoverNativeModules(root, packages(local));

  setUp(() {
    root = Directory.systemTemp.createTempSync('fuse_modules.');
    write('pubspec.yaml', 'name: app\ndependencies:\n  fuse_native: any\n');
  });
  tearDown(() => root.deleteSync(recursive: true));

  void writeBattery([String folder = 'lib/battery']) {
    write('$folder/battery.native.dart', _battery);
    write('$folder/Battery.swift', 'final class Battery: BatterySpec {}');
    write(
      '$folder/Battery.kt',
      'package dev.app.battery\n\nclass Battery(private val context: Context) : BatterySpec',
    );
  }

  void writePlayer() {
    write('lib/player/player.native.dart', _player);
    write('lib/player/Player.swift', 'struct Player: View {}');
    write(
      'lib/player/Player.kt',
      'package dev.app.player\n\n@Composable\nfun Player(props: PlayerProps) {}',
    );
  }

  group('a contract', () {
    test('has functions with every kind of parameter', () {
      final contract = _one('''
  /// Joins.
  Future<Map<String, List<int?>>> join(
    String first, {
    required Uint8List bytes, // a comment; with ) and }
    String last = 'a, }b',
    double? ratio,
  });
  Future<void> stop([int code = 0]);''');
      expect(contract.name, 'Demo');
      expect(contract.isView, isFalse);
      final [join, stop] = contract.methods;
      expect(join.returns!.dart, 'Map<String, List<int?>>');
      expect(join.docs, ['/// Joins.']);
      expect(
        [for (final it in join.parameters) (it.name, it.named, it.optional)],
        [
          ('first', false, false),
          ('bytes', true, false),
          ('last', true, true),
          ('ratio', true, true),
        ],
      );
      expect(join.parameters[2].defaultValue, "'a, }b'");
      expect(stop.returns, isNull);
      expect(stop.parameters.single.defaultValue, '0');
    });

    test('ignores annotations in comments and strings', () {
      final contracts = parseContracts('''
/* @NativeModule() */
const text = '@NativeModule() abstract class NoSpec {}';
@native.NativeModule()
abstract interface class DemoSpec { Future<int> one(); }
''', path: 'demo.native.dart');
      expect(contracts.single.name, 'Demo');
    });

    for (final (members, view, message) in [
      ('int level();', false, 'demo.native.dart:3: Functions of a module'),
      ('Future<DateTime> now();', false, 'DateTime is not supported'),
      ('Future<Map<int, int>> all();', false, 'must be String'),
      ('Future<int> get level;', false, 'Use a method'),
      ('Future<int> level() async => 1;', false, 'cannot have a body'),
      ('Future<int> _level();', false, 'cannot be private'),
      (r'Future<int> a$b();', false, 'dollar sign'),
      ('Future<int> a();\nFuture<int> a();', false, 'two members named a'),
      ('Future<int> a([int b]);', false, 'b needs a default value'),
      ('static int a = 1;', false, 'can only have methods'),
      ('DemoSpec();', false, 'Remove the constructor'),
      ('', false, 'has no functions'),
      ('int level();', true, 'Properties are getters'),
      ('String get key;', true, 'Flutter widgets already have it'),
    ]) {
      test('refuses "$members" in a ${view ? 'view' : 'module'}', () {
        expect(() => _one(members, view: view), _fails(message));
      });
    }

    test('needs an abstract class named like BatterySpec', () {
      List<NativeContract> parse(String source) =>
          parseContracts(source, path: 'demo.native.dart');
      expect(
        () => parse('@NativeModule() class ASpec {}'),
        _fails('must be an abstract class'),
      );
      expect(
        () => parse('@NativeModule() abstract class Battery {}'),
        _fails('ending in Spec'),
      );
      expect(() => parse('class A {}'), _fails('Found no contract'));
    });
  });

  group('discovery', () {
    test('pairs a contract with the files next to it', () {
      writeBattery();
      writePlayer();
      final modules = discover();
      expect(
        describeNativeModules(modules),
        'Battery (iOS, Android), Player (iOS, Android)',
      );
      expect(modules.warnings, isEmpty);
      expect(
        modules.units.first.generated.path,
        file('lib/battery/battery.g.dart').path,
      );
      expect(modules.androidFiles.keys, ['Battery', 'Player']);
    });

    test('uses ios/ and android/ of a local package', () {
      const module = 'modules/battery';
      write(
        '$module/pubspec.yaml',
        'name: battery\ndependencies:\n  fuse_native: any\n',
      );
      write('$module/lib/src/battery.native.dart', _battery);
      write('$module/ios/Battery.swift', 'class Battery {}');
      write('$module/android/Battery.kt', 'package a\nclass Battery');
      write('$module/android/res/values/strings.xml', '<resources/>');

      expect(discover([module]).warnings.single, contains('not in the app'));
      write(
        'pubspec.yaml',
        'name: app\ndependencies:\n  fuse_native: any\n  battery: any\n',
      );
      final modules = discover([module]);
      expect(modules.warnings, isEmpty);
      expect(modules.iosEntries.single.path, file('$module/ios').path);
      expect(modules.androidFolders.single.path, file('$module/android').path);
      expect(modules.androidResources, hasLength(1));
      expect(modules.androidFiles, isEmpty);
    });

    test('warns about a platform without native code', () {
      writeBattery();
      file('lib/battery/Battery.kt').deleteSync();
      expect(discover().warnings.single, contains('Battery.kt is missing'));
      expect(
        discoverNativeModules(
          root,
          packages(),
          platforms: [FusePlatform.ios],
        ).warnings,
        isEmpty,
      );
      expect(
        dartLibrary(discover().units),
        contains('platforms: {TargetPlatform.iOS}'),
      );
    });

    test('explains what is missing', () {
      writeBattery();
      write('lib/battery/Battery.swift', 'class Other {}');
      expect(discover, _fails('must declare "class Battery: BatterySpec"'));
      writeBattery();
      writeBattery('lib/other');
      expect(discover, _fails('is also in'));
      Directory(p.join(root.path, 'lib/other')).deleteSync(recursive: true);
      write(
        'pubspec.yaml',
        'name: app\ndev_dependencies:\n  fuse_native: any\n',
      );
      expect(discover, _fails('flutter pub add fuse_native'));
      file('lib/battery/Battery.swift').deleteSync();
      file('lib/battery/Battery.kt').deleteSync();
      write('pubspec.yaml', 'name: app\ndependencies:\n  fuse_native: any\n');
      expect(discover, _fails('has no native code'));
    });

    test('leaves other packages with *.native.dart files alone', () {
      write('lib/other.native.dart', 'class Unrelated {}');
      expect(discover().units, isEmpty);
    });
  });

  group('the web', () {
    const web =
        "import 'battery.native.dart';\nclass Battery implements BatterySpec {}";

    test('uses the Dart file next to the contract', () {
      writeBattery();
      expect(dartLibrary(discover().units), isNot(contains('battery.web')));
      write('lib/battery/battery.web.dart', web);
      final modules = discover();
      expect(describeNativeModules(modules), 'Battery (iOS, Android, web)');
      expect(modules.warnings, isEmpty);
      expect(
        dartLibrary(modules.units),
        contains(
          "import 'battery.g.dart' "
          r"if (dart.library.js_interop) 'battery.web.dart' as $web;",
        ),
      );
    });

    test('can be the only platform', () {
      write('lib/battery/battery.native.dart', _battery);
      expect(discover, _fails('or battery.web.dart next to it'));
      write('lib/battery/battery.web.dart', web);
      expect(describeNativeModules(discover()), 'Battery (web)');
      expect(writeDartModules(discover()), hasLength(1));
    });

    test('works in a local package', () {
      const module = 'modules/battery';
      const pubspec = '\ndependencies:\n  fuse_native: any\n';
      write('pubspec.yaml', 'name: app$pubspec  battery: any\n');
      write('$module/pubspec.yaml', 'name: battery$pubspec');
      write('$module/lib/src/battery.native.dart', _battery);
      write('$module/lib/src/battery.web.dart', web);
      write('$module/ios/Battery.swift', 'class Battery {}');
      expect(describeNativeModules(discover([module])), 'Battery (iOS, web)');
    });

    test('finds a class with any modifiers', () {
      expect(
        declaredClasses(
          'final class A {} class const B(); mixin class C {} '
          "final label = '\${'class Fake {}'}';",
        ),
        {'A', 'B', 'C'},
      );
    });

    test('verifies that a web class matches the contract', () {
      final module = _one('Future<void> run();');
      final view = _one('String get label;', view: true);
      bool isDemo(String uri) => uri == 'demo.native.dart';
      Set<String> check(String source, List<NativeContract> contracts) =>
          webImplementations(source, contracts, isContractImport: isDemo);

      expect(
        check(
          "import 'demo.native.dart';\n"
          'final label = "\${\'class Demo implements DemoSpec {}\'}";',
          [module],
        ),
        isEmpty,
      );
      expect(
        check("import 'demo.native.dart';\nclass Demo {}", [module]),
        isEmpty,
      );
      expect(
        check("import 'other.dart';\nclass Demo implements DemoSpec {}", [
          module,
        ]),
        isEmpty,
      );
      expect(
        check(
          "import 'other.dart' as site;\n"
          'class Demo implements site.DemoSpec {}',
          [module],
        ),
        isEmpty,
      );
      expect(
        check(
          "import 'demo.native.dart';\n"
          "import 'other.dart' as site;\n"
          'class Demo implements site.DemoSpec {}',
          [module],
        ),
        isEmpty,
      );
      expect(
        check(
          "import 'demo.native.dart' hide DemoSpec;\n"
          'class Demo implements DemoSpec {}',
          [module],
        ),
        isEmpty,
      );
      expect(
        check(
          "import 'demo.native.dart' show OtherSpec;\n"
          'class Demo implements DemoSpec {}',
          [module],
        ),
        isEmpty,
      );
      expect(
        check(
          "import 'demo.native.dart';\nclass Demo implements OtherSpec {}",
          [module],
        ),
        isEmpty,
      );
      expect(
        check("import 'demo.native.dart';\nclass Demo<T extends DemoSpec> {}", [
          module,
        ]),
        isEmpty,
      );
      expect(
        check(
          "import 'demo.native.dart';\n"
          'abstract class Demo implements DemoSpec {}',
          [module],
        ),
        isEmpty,
      );
      expect(
        check(
          "import 'demo.native.dart';\n"
          'sealed class Demo implements DemoSpec {}',
          [module],
        ),
        isEmpty,
      );
      expect(
        check(
          "import 'demo.native.dart' as spec;\n"
          'final class Demo implements spec.DemoSpec {}',
          [module],
        ),
        {'Demo'},
      );
      expect(
        check(
          "import 'demo.native.dart';\n"
          'abstract class Base implements DemoSpec {}\n'
          'class Demo extends Base {}',
          [module],
        ),
        {'Demo'},
      );
      expect(
        check(
          "import 'demo.native.dart' if (dart.library.js_interop) 'other.dart';\n"
          'class Demo implements DemoSpec {}',
          [module],
        ),
        isEmpty,
      );
      expect(
        check(
          "import 'other.dart' if (dart.library.js_interop) 'demo.native.dart';\n"
          'class Demo implements DemoSpec {}',
          [module],
        ),
        {'Demo'},
      );
      expect(
        check(
          "import 'demo.native.dart' if (dart.library.io) 'other.dart';\n"
          'class Demo implements DemoSpec {}',
          [module],
        ),
        {'Demo'},
      );
      expect(
        check(
          "import 'demo.native.dart' if (dart.library.html) 'other.dart';\n"
          'class Demo implements DemoSpec {}',
          [module],
        ),
        isEmpty,
      );
      expect(
        check(
          "import 'demo.native.dart';\n"
          'abstract class DemoSpec {}\n'
          'class Demo implements DemoSpec {}',
          [module],
        ),
        isEmpty,
      );
      expect(
        check(
          "import 'demo.native.dart' as spec;\n"
          'abstract class DemoSpec {}\n'
          'class Demo implements spec.DemoSpec {}',
          [module],
        ),
        {'Demo'},
      );
      expect(
        check(
          "import 'other.dart' if (dart.library.js_interop == 'true') 'demo.native.dart';\n"
          'class Demo implements DemoSpec {}',
          [module],
        ),
        {'Demo'},
      );
      expect(
        check(
          "import 'demo.native.dart' if (dart.library.js_interop == 'false') 'other.dart';\n"
          'class Demo implements DemoSpec {}',
          [module],
        ),
        {'Demo'},
      );
      expect(
        check(
          "import 'demo.native.dart' if (dart.library.io == 'false') 'other.dart';\n"
          'class Demo implements DemoSpec {}',
          [module],
        ),
        {'Demo'},
      );
      expect(
        check(
          "import 'demo.native.dart' if (dart.library.io == 'other') 'other.dart';\n"
          'class Demo implements DemoSpec {}',
          [module],
        ),
        {'Demo'},
      );
      expect(
        check(
          "import 'demo.' 'native.dart';\nclass Demo implements DemoSpec {}",
          [module],
        ),
        {'Demo'},
      );
      expect(
        check(
          "import 'demo.native.dart';\n"
          'class Demo implements DemoSpec { new named(); }',
          [module],
        ),
        isEmpty,
      );
      expect(
        check(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  new({required this.label});\n'
          '  final String label;\n'
          '}',
          [view],
        ),
        {'Demo'},
      );
      expect(
        check(
          "import 'demo.native.dart';\n"
          "import 'base.dart';\n"
          'mixin Mix {}\n'
          'class Demo = ImportedBase with Mix implements DemoSpec;',
          [module],
        ),
        isEmpty,
      );
      expect(
        check(
          "import 'demo.native.dart';\n"
          'class Demo implements DemoSpec { Demo.new(); }',
          [module],
        ),
        {'Demo'},
      );
      expect(
        check(
          "import 'demo.native.dart';\n"
          'class Demo implements DemoSpec {\n'
          '  @Marker<int>.named()\n'
          '  Demo.named();\n'
          '}',
          [module],
        ),
        isEmpty,
      );
      expect(
        check(
          "import 'demo.native.dart';\n"
          'class Base { factory Base() => throw 0; }\n'
          'mixin Mix {}\n'
          'class Demo = Base with Mix implements DemoSpec;',
          [module],
        ),
        isEmpty,
      );
      expect(
        check(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, this.debug = 1 < 2, required this.label});\n'
          '  final bool debug;\n'
          '  final String label;\n'
          '}',
          [view],
        ),
        {'Demo'},
      );
      expect(
        check(
          "import 'demo.native.dart';\n"
          'class Demo implements DemoSpec {\n'
          '  @Marker<int>()\n'
          '  Demo.named();\n'
          '}',
          [module],
        ),
        isEmpty,
      );
      expect(
        check(
          "import 'demo.native.dart';\n"
          'class Base { Base.named(); }\n'
          'mixin Mix {}\n'
          'class Demo = Base with Mix implements DemoSpec;',
          [module],
        ),
        isEmpty,
      );
      expect(
        check(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo(this.label);\n'
          '  final String label;\n'
          '}',
          [view],
        ),
        isEmpty,
      );
      expect(
        check(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, required this.label});\n'
          '  final String label;\n'
          '}',
          [view],
        ),
        {'Demo'},
      );
      expect(
        check(
          "import 'demo.native.dart';\n"
          'class Demo implements DemoSpec { Demo.named(); }',
          [module],
        ),
        isEmpty,
      );
      expect(
        check(
          "import 'demo.native.dart';\n"
          'class Demo implements DemoSpec { Demo(int x); }',
          [module],
        ),
        isEmpty,
      );
      expect(
        check(
          "import 'demo.native.dart';\n"
          'class Demo implements DemoSpec { Demo.named(); Demo([int x = 0]); }',
          [module],
        ),
        {'Demo'},
      );
      expect(
        check(
          "import 'demo.native.dart';\n"
          'class Demo implements DemoSpec { const Demo({int x = 0}); }',
          [module],
        ),
        {'Demo'},
      );
      expect(
        check(
          "import 'demo.native.dart';\n"
          'final label = "\${// note\r\'text\'}";\n'
          'class const Demo() extends Base with Mix implements Other, DemoSpec;',
          [module],
        ),
        {'Demo'},
      );
      expect(
        check("import 'package:flutter/widgets.dart';\nclass Demo {}", [view]),
        isEmpty,
      );
      expect(
        check(
          "import 'other.dart' as w;\nclass Demo extends w.StatefulWidget {}",
          [view],
        ),
        isEmpty,
      );
      expect(
        check(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo implements StatelessWidget {}',
          [view],
        ),
        isEmpty,
      );
      expect(
        check(
          "import 'package:flutter/widgets.dart' as w;\n"
          'class Demo extends w.StatefulWidget {\n'
          '  const Demo({super.key, required this.label});\n'
          '  final String label;\n'
          '}',
          [view],
        ),
        {'Demo'},
      );
      expect(
        check(
          "import 'package:flutter/material.dart';\n"
          'abstract class BaseDemo extends StatelessWidget {}\n'
          'class Demo extends BaseDemo {\n'
          '  const Demo({super.key, required this.label});\n'
          '  final String label;\n'
          '}',
          [view],
        ),
        {'Demo'},
      );
      expect(
        check(
          "import 'package:material_ui/material_ui.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const new({super.key, required this._label});\n'
          '  final String _label;\n'
          '}',
          [view],
        ),
        {'Demo'},
      );
      expect(
        check(
          "import 'package:cupertino_ui/cupertino_ui.dart';\n"
          'class Demo extends StatefulWidget {\n'
          '  const Demo({super.key, required this.label});\n'
          '  final String label;\n'
          '}',
          [view],
        ),
        {'Demo'},
      );
      expect(
        check(
          "import 'package:flutter/widgets.dart';\n"
          'class const Demo({required final String _label}) extends StatelessWidget;',
          [view],
        ),
        {'Demo'},
      );
    });

    test('ignores an existing web file that does not match the contract', () {
      writeBattery();
      final config = PackageConfig([
        Package('fuse_native', Directory(p.join(root.path, 'native')).uri),
      ]);
      write('native/pubspec.yaml', 'name: fuse_native\nversion: 0.2.0\n');
      for (final unrelated in [
        '// class Battery\n/* /* */ class Battery */\n'
            "class BatteryWeb { var it = 'class Battery'; }",
        'class Battery {}',
        "final label = '\${'class Battery'}';",
        "import 'site.dart' as site;\nclass Battery implements site.BatterySpec {}",
        "import 'battery.native.dart' if (dart.library.js_interop) 'site.dart';\n"
            'class Battery implements BatterySpec {}',
        "import 'battery.native.dart';\n"
            'abstract class BatterySpec {}\n'
            'class Battery implements BatterySpec {}',
        "import 'battery.native.dart';\n"
            'class Battery implements BatterySpec { Battery.named(); }',
      ]) {
        write('lib/battery/battery.web.dart', unrelated);
        // The file may have another purpose, so iOS and Android still build,
        // even with fuse_native 0.2.0.
        final modules = discoverNativeModules(root, config);
        expect(modules.warnings.single, contains('has no class Battery'));
        expect(modules.units.single.web, isNull);
        expect(dartLibrary(modules.units), isNot(contains('battery.web.dart')));
      }
      file('lib/battery/Battery.swift').deleteSync();
      file('lib/battery/Battery.kt').deleteSync();
      expect(
        discover,
        _fails('must declare "class Battery implements BatterySpec"'),
      );
    });

    test('ignores a web file whose part shadows the contract', () {
      writeBattery();
      final config = PackageConfig([
        Package('fuse_native', Directory(p.join(root.path, 'native')).uri),
      ]);
      write('native/pubspec.yaml', 'name: fuse_native\nversion: 0.2.0\n');
      write(
        'lib/battery/shadow.dart',
        "part of 'battery.web.dart';\nabstract class BatterySpec {}\n",
      );
      for (final partUri in [
        "'shadow.dart'",
        "'shad%6fw.dart'",
        r"'shad\x6fw.dart'",
        "'shad' 'ow.dart'",
        "'package:app/battery/shadow.dart'",
      ]) {
        write(
          'lib/battery/battery.web.dart',
          "import 'battery.native.dart';\n"
              'part $partUri;\n'
              'class Battery implements BatterySpec {}',
        );
        final modules = discoverNativeModules(root, config);
        expect(modules.warnings.single, contains('has no class Battery'));
        expect(modules.units.single.web, isNull);
      }
    });

    test('finds an implementation declared in a part file', () {
      writeBattery();
      write(
        'lib/battery/battery_impl.dart',
        "part of 'battery.web.dart';\n"
            'abstract class BatteryBase implements BatterySpec {}\n'
            'class Battery extends BatteryBase {}',
      );
      write(
        'lib/battery/battery.web.dart',
        "import 'battery.native.dart';\npart 'battery_impl.dart';\n",
      );
      expect(describeNativeModules(discover()), 'Battery (iOS, Android, web)');
    });

    test('follows re-exports and imported widget base classes', () {
      writeBattery();
      write('lib/battery/barrel.dart', "export 'battery.native.dart';\n");
      write(
        'lib/battery/battery.web.dart',
        "import 'barrel.dart';\nclass Battery implements BatterySpec {}",
      );
      writePlayer();
      write(
        'lib/player/widget_barrel.dart',
        "export 'package:flutter/widgets.dart';\n",
      );
      write(
        'lib/player/base_view.dart',
        "import 'widget_barrel.dart';\n"
            'abstract class BasePlayer extends StatelessWidget {}\n',
      );
      write(
        'lib/player/player.web.dart',
        "import 'base_view.dart';\n"
            'class Player extends BasePlayer {\n'
            '  const Player({\n'
            '    super.key,\n'
            '    required this.context,\n'
            '    this.in_,\n'
            '    this.onEnded,\n'
            '    this.event,\n'
            '  });\n'
            '  final String context;\n'
            '  final List<double>? in_;\n'
            '  final void Function(int)? onEnded;\n'
            '  final void Function()? event;\n'
            '}',
      );
      expect(
        describeNativeModules(discover()),
        'Battery (iOS, Android, web), Player (iOS, Android, web)',
      );
    });

    test('rejects a barrel that shadows its re-exported contract', () {
      writeBattery();
      write(
        'lib/battery/barrel.dart',
        "export 'battery.native.dart';\nabstract class BatterySpec {}\n",
      );
      write(
        'lib/battery/battery.web.dart',
        "import 'barrel.dart';\nclass Battery implements BatterySpec {}",
      );
      final modules = discover();
      expect(modules.warnings.single, contains('has no class Battery'));
      expect(modules.units.single.web, isNull);
    });

    test('accepts a mixin application extending an imported base', () {
      writeBattery();
      write(
        'lib/battery/shared.dart',
        "import 'battery.native.dart';\n"
            'class Base implements BatterySpec {\n'
            '  Base();\n'
            '  @override\n'
            '  Future<int?> level({bool exact = false}) async => 100;\n'
            '}\n',
      );
      write(
        'lib/battery/battery.web.dart',
        "import 'shared.dart' as shared;\n"
            'mixin Behavior {}\n'
            'class Battery = shared.Base with Behavior;',
      );
      expect(describeNativeModules(discover()), 'Battery (iOS, Android, web)');
    });

    test('follows mixins, typedefs, and Object mixin applications', () {
      writeBattery();
      write(
        'lib/battery/battery.web.dart',
        "import 'battery.native.dart';\n"
            'mixin BatteryImplementation implements BatterySpec {\n'
            '  @override\n'
            '  Future<int?> level({bool exact = false}) async => 100;\n'
            '}\n'
            'class Battery with BatteryImplementation {}',
      );
      expect(describeNativeModules(discover()), 'Battery (iOS, Android, web)');

      write(
        'lib/battery/battery.web.dart',
        "import 'battery.native.dart';\n"
            'mixin BatteryImplementation implements BatterySpec {\n'
            '  @override\n'
            '  Future<int?> level({bool exact = false}) async => 100;\n'
            '}\n'
            'class Battery = Object with BatteryImplementation implements BatterySpec;',
      );
      expect(describeNativeModules(discover()), 'Battery (iOS, Android, web)');

      write(
        'lib/battery/shared.dart',
        "import 'battery.native.dart';\n"
            'abstract class Base implements BatterySpec {}\n'
            'typedef SharedBase = Base;\n',
      );
      write(
        'lib/battery/battery.web.dart',
        "import 'shared.dart';\n"
            'class Battery extends SharedBase {\n'
            '  @override\n'
            '  Future<int?> level({bool exact = false}) async => 100;\n'
            '}',
      );
      expect(describeNativeModules(discover()), 'Battery (iOS, Android, web)');
    });

    test('handles dart:core Object, view param types, and widget mixin apps', () {
      writeBattery();
      write(
        'lib/battery/fake.dart',
        'class Object {\n  Object(int value);\n}\n',
      );
      write(
        'lib/battery/battery.web.dart',
        "import 'dart:core' hide Object;\n"
            "import 'fake.dart';\n"
            "import 'battery.native.dart';\n"
            'mixin BatteryImpl implements BatterySpec {\n'
            '  @override\n'
            '  Future<int?> level({bool exact = false}) async => 100;\n'
            '}\n'
            'class Battery = Object with BatteryImpl implements BatterySpec;',
      );
      final shadowed = discover();
      expect(shadowed.units.single.web, isNull);
      expect(
        shadowed.warnings.single,
        contains('unnamed zero-argument constructor'),
      );

      write(
        'lib/battery/battery.web.dart',
        "import 'dart:core' as core;\n"
            "import 'battery.native.dart';\n"
            'mixin BatteryImpl implements BatterySpec {\n'
            '  @core.override\n'
            '  core.Future<core.int?> level({core.bool exact = false}) async => 100;\n'
            '}\n'
            'class Battery = core.Object with BatteryImpl implements BatterySpec;',
      );
      expect(describeNativeModules(discover()), 'Battery (iOS, Android, web)');

      final view = _one('String get label;', view: true);
      final emptyView = _one('', view: true);
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, required int label});\n'
          '}',
          [view],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, required this.label});\n'
          '  final int label;\n'
          '}',
          [view],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'mixin Implementation on StatelessWidget {}\n'
          'class Demo = StatelessWidget with Implementation;',
          [emptyView],
          isContractImport: (_) => false,
        ),
        {'Demo'},
      );

      final nullableView = _one('String? get label;', view: true);
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, required Object label});\n'
          '}',
          [nullableView],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, required Object? label});\n'
          '}',
          [nullableView],
          isContractImport: (_) => false,
        ),
        {'Demo'},
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, required int this.label});\n'
          '  final int label;\n'
          '}',
          [view],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );

      final eventView = _one('void onEnded(int seconds);', view: true);
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, required void Function(int) onEnded});\n'
          '}',
          [eventView],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, this.onEnded});\n'
          '  final void Function(int)? onEnded;\n'
          '}',
          [eventView],
          isContractImport: (_) => false,
        ),
        {'Demo'},
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, this.onEnded});\n'
          '  final void Function(String)? onEnded;\n'
          '}',
          [eventView],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'typedef MaybeCb = void Function(int)?;\n'
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, this.onEnded});\n'
          '  final MaybeCb onEnded;\n'
          '}',
          [eventView],
          isContractImport: (_) => false,
        ),
        {'Demo'},
      );

      final listView = _one('List<int> get items;', view: true);
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, required this.items});\n'
          '  final List<String> items;\n'
          '}',
          [listView],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, required this.items});\n'
          '  final List<int> items;\n'
          '}',
          [listView],
          isContractImport: (_) => false,
        ),
        {'Demo'},
      );

      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'abstract class BaseView extends StatelessWidget {\n'
          '  const BaseView({super.key, required Object label});\n'
          '}\n'
          'class Demo extends BaseView {\n'
          '  const Demo({super.key, required super.label});\n'
          '}',
          [nullableView],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'abstract class BaseView extends StatelessWidget {\n'
          '  const BaseView({super.key, Object? label}) : label = label ?? "";\n'
          '  final Object label;\n'
          '}\n'
          'class Demo extends BaseView {\n'
          '  const Demo({super.key, super.label});\n'
          '}',
          [nullableView],
          isContractImport: (_) => false,
        ),
        {'Demo'},
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'abstract class BaseView extends StatelessWidget {\n'
          '  const BaseView({super.key, Object? label});\n'
          '  const BaseView.named({super.key, required Object label});\n'
          '}\n'
          'class Demo extends BaseView {\n'
          '  const Demo({super.key, required super.label})\n'
          '      : ready = true, super.named();\n'
          '  final bool ready;\n'
          '}',
          [nullableView],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, this.onEnded});\n'
          '  final void Function(num)? onEnded;\n'
          '}',
          [eventView],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, this.onEnded});\n'
          '  final void Function(int, int)? onEnded;\n'
          '}',
          [eventView],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      final nullableEventView = _one('void onEnded(int? seconds);', view: true);
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, this.onEnded});\n'
          '  final void Function(int)? onEnded;\n'
          '}',
          [nullableEventView],
          isContractImport: (_) => false,
        ),
        {'Demo'},
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, required List<String> items});\n'
          '}',
          [listView],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      final mapView = _one('Map<String, int> get items;', view: true);
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, required this.items});\n'
          '  final Map<String, String> items;\n'
          '}',
          [mapView],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, this.onEnded});\n'
          '  final void Function(num seconds)? onEnded;\n'
          '}',
          [eventView],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, this.onEnded});\n'
          '  final int Function(int)? onEnded;\n'
          '}',
          [eventView],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, required Map<String, int> items});\n'
          '}',
          [listView],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'abstract class BaseView extends StatelessWidget {\n'
          '  const BaseView({super.key, Object? label});\n'
          '  const BaseView.named({super.key, required Object label});\n'
          '}\n'
          'class Demo extends BaseView {\n'
          '  const Demo({super.key, required super.label})\n'
          '      : flags = const <String, int>{}, super.named();\n'
          '  final Map<String, int> flags;\n'
          '}',
          [nullableView],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, required String items});\n'
          '}',
          [listView],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, this.onEnded});\n'
          '  final void Function<T>(int)? onEnded;\n'
          '}',
          [eventView],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'typedef EndFunction = void Function(int)?;\n'
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, this.onEnded});\n'
          '  final EndFunction onEnded;\n'
          '}',
          [eventView],
          isContractImport: (_) => false,
        ),
        {'Demo'},
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'abstract class BaseView extends StatelessWidget {\n'
          '  const BaseView({super.key, Object? label});\n'
          '  const BaseView.named({super.key, required Object label});\n'
          '}\n'
          'class Demo extends BaseView {\n'
          '  const Demo({super.key, required super.label, Map<String, int>? initialFlags})\n'
          '      : flags = initialFlags ?? {}, super.named();\n'
          '  final Map<String, int> flags;\n'
          '}',
          [nullableView],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      final bytesView =
          parseContracts(
            '@NativeView()\n'
            'abstract interface class DemoSpec {\n'
            '  Uint8List get bytes;\n'
            '}',
            path: 'lib/demo.native.dart',
          ).single;
      final listEventView =
          parseContracts(
            '@NativeView()\n'
            'abstract interface class DemoSpec {\n'
            '  void onBytes(List<int> bytes);\n'
            '}',
            path: 'lib/demo.native.dart',
          ).single;
      final intView =
          parseContracts(
            '@NativeView()\n'
            'abstract interface class DemoSpec {\n'
            '  int get label;\n'
            '}',
            path: 'lib/demo.native.dart',
          ).single;
      final stringView =
          parseContracts(
            '@NativeView()\n'
            'abstract interface class DemoSpec {\n'
            '  String get label;\n'
            '}',
            path: 'lib/demo.native.dart',
          ).single;
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, required List<int> bytes});\n'
          '}',
          [bytesView],
          isContractImport: (_) => false,
        ),
        {'Demo'},
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, required List<String> bytes});\n'
          '}',
          [bytesView],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, this.onBytes});\n'
          '  final void Function(Uint8List)? onBytes;\n'
          '}',
          [listEventView],
          isContractImport: (_) => false,
        ),
        {'Demo'},
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, required ValueChanged<int> onEnded});\n'
          '}',
          [eventView],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, ValueChanged<int>? onEnded});\n'
          '}',
          [eventView],
          isContractImport: (_) => false,
        ),
        {'Demo'},
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, ValueChanged<String>? onEnded});\n'
          '}',
          [eventView],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'typedef StrictCb = void Function(int);\n'
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, required StrictCb onEnded});\n'
          '}',
          [eventView],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'typedef StrictCb = void Function(int);\n'
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, StrictCb? onEnded});\n'
          '}',
          [eventView],
          isContractImport: (_) => false,
        ),
        {'Demo'},
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'typedef AliasCb = ValueChanged<int>;\n'
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, required AliasCb onEnded});\n'
          '}',
          [eventView],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'abstract class BaseView extends StatelessWidget {\n'
          '  const BaseView({super.key, Object? label});\n'
          '  const BaseView.named({super.key, required Object label});\n'
          '}\n'
          'class Demo extends BaseView {\n'
          '  Demo({super.key, required super.label, int input = 0})\n'
          "      : value = switch (input) { 0 => 'zero', _ => 'nonzero' }, super.named();\n"
          '  final String value;\n'
          '}',
          [nullableView],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'abstract class Base<T> extends StatelessWidget {\n'
          '  const Base({super.key, required T label});\n'
          '}\n'
          'class Demo extends Base<int> {\n'
          '  const Demo({super.key, required super.label});\n'
          '}',
          [stringView],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'abstract class Base<T> extends StatelessWidget {\n'
          '  const Base({super.key, required T label});\n'
          '}\n'
          'abstract class Mid<U> extends Base<U> {\n'
          '  const Mid({super.key, required super.label});\n'
          '}\n'
          'class Demo extends Mid<int> {\n'
          '  const Demo({super.key, required super.label});\n'
          '}',
          [intView],
          isContractImport: (_) => false,
        ),
        {'Demo'},
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'abstract class Base<T> extends StatelessWidget {\n'
          '  const Base({super.key, required T label});\n'
          '}\n'
          'abstract class Mid<U> extends Base<U> {\n'
          '  const Mid({super.key, required super.label});\n'
          '}\n'
          'class Demo extends Mid<int> {\n'
          '  const Demo({super.key, required super.label});\n'
          '}',
          [stringView],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'abstract class Base<T> extends StatelessWidget {\n'
          '  const Base({super.key, required T? label});\n'
          '}\n'
          'class Demo extends Base<Object?> {\n'
          '  const Demo({super.key, required super.label});\n'
          '}',
          [nullableView],
          isContractImport: (_) => false,
        ),
        {'Demo'},
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'typedef void EndHandler(int value);\n'
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, required EndHandler onEnded});\n'
          '}',
          [eventView],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'typedef void EndHandler(int value);\n'
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, EndHandler? onEnded});\n'
          '}',
          [eventView],
          isContractImport: (_) => false,
        ),
        {'Demo'},
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'abstract class Base<T> extends StatelessWidget {\n'
          '  const Base({super.key, required T label});\n'
          '}\n'
          'typedef IntBase = Base<int>;\n'
          'class Demo extends IntBase {\n'
          '  const Demo({super.key, required super.label});\n'
          '}',
          [stringView],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'abstract class Base<T> extends StatelessWidget {\n'
          '  const Base({super.key, required T label});\n'
          '}\n'
          'typedef IntBase = Base<int>;\n'
          'class Demo extends IntBase {\n'
          '  const Demo({super.key, required super.label});\n'
          '}',
          [intView],
          isContractImport: (_) => false,
        ),
        {'Demo'},
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'abstract class Base<T extends num> extends StatelessWidget {\n'
          '  const Base({super.key, required T label});\n'
          '}\n'
          'class Demo extends Base {\n'
          '  const Demo({super.key, required super.label});\n'
          '}',
          [stringView],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'abstract class Base<T extends num> extends StatelessWidget {\n'
          '  const Base({super.key, required T label});\n'
          '}\n'
          'class Demo extends Base {\n'
          '  const Demo({super.key, required super.label});\n'
          '}',
          [intView],
          isContractImport: (_) => false,
        ),
        {'Demo'},
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, required Iterable<String> items});\n'
          '}',
          [listView],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, required Iterable<int> items});\n'
          '}',
          [listView],
          isContractImport: (_) => false,
        ),
        {'Demo'},
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'typedef MaybeLabel = String?;\n'
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, required MaybeLabel label});\n'
          '}',
          [nullableView],
          isContractImport: (_) => false,
        ),
        {'Demo'},
      );
      expect(
        webImplementations(
          "import 'package:flutter/widgets.dart';\n"
          'typedef StrictLabel = String;\n'
          'class Demo extends StatelessWidget {\n'
          '  const Demo({super.key, required StrictLabel label});\n'
          '}',
          [nullableView],
          isContractImport: (_) => false,
        ),
        isEmpty,
      );
      final moduleContract =
          parseContracts(
            '@NativeModule()\n'
            'abstract interface class DemoSpec {\n'
            '  Future<int> one();\n'
            '}',
            path: 'lib/demo.native.dart',
          ).single;
      expect(
        webImplementations(
          "import 'demo.native.dart';\n"
          'abstract class Demo implements DemoSpec {\n'
          '  factory Demo() = _Demo;\n'
          '}\n'
          'class _Demo implements Demo {\n'
          '  @override\n'
          '  Future<int> one() async => 1;\n'
          '}',
          [moduleContract],
          isContractImport: (uri) => uri == 'demo.native.dart',
        ),
        {'Demo'},
      );
      expect(
        webImplementations(
          "import 'demo.native.dart';\n"
          'abstract class Demo implements DemoSpec {\n'
          '  Future<int> one() async => 1;\n'
          '}',
          [moduleContract],
          isContractImport: (uri) => uri == 'demo.native.dart',
        ),
        isEmpty,
      );
      write('lib/battery/core_types.dart', "export 'dart:core' show Object;\n");
      write(
        'lib/battery/battery.web.dart',
        "import 'core_types.dart' as types;\n"
            "import 'battery.native.dart';\n"
            'mixin BatteryImpl implements BatterySpec {\n'
            '  @override\n'
            '  Future<int?> level({bool exact = false}) async => 100;\n'
            '}\n'
            'class Battery = types.Object with BatteryImpl implements BatterySpec;',
      );
      expect(describeNativeModules(discover()), 'Battery (iOS, Android, web)');

      write(
        'lib/demo_cb/callbacks.dart',
        'typedef _Handler = void Function(String);\n'
            'typedef EndHandler = _Handler?;\n',
      );
      write(
        'lib/demo_cb/demo_cb.native.dart',
        "import 'package:fuse_native/fuse_native.dart';\n"
            '@NativeView()\n'
            'abstract interface class DemoCbSpec {\n'
            '  void onEnded(int value);\n'
            '}\n',
      );
      write('lib/demo_cb/DemoCb.swift', 'struct DemoCb: View {}\n');
      write(
        'lib/demo_cb/demo_cb.web.dart',
        "import 'package:flutter/widgets.dart';\n"
            "import 'callbacks.dart';\n"
            'class DemoCb extends StatelessWidget {\n'
            '  const DemoCb({super.key, this.onEnded});\n'
            '  final EndHandler onEnded;\n'
            '  @override\n'
            '  Widget build(BuildContext context) => const SizedBox();\n'
            '}\n',
      );
      expect(
        describeNativeModules(discover()),
        'Battery (iOS, Android, web), DemoCb (iOS)',
      );
    });

    test('warns when only some contracts of a file are there', () {
      writeBattery();
      write(
        'lib/battery/battery.native.dart',
        '$_battery@NativeModule()\nabstract class PlugSpec { Future<int> a(); }',
      );
      write('lib/battery/Plug.swift', 'class Plug {}');
      write('lib/battery/Plug.kt', 'package a\nclass Plug');
      write('lib/battery/battery.web.dart', web);
      final modules = discover();
      expect(modules.warnings.single, contains('has no class Plug'));
      expect(modules.units.map((unit) => unit.web != null), [true, false]);
    });

    test('needs a fuse_native that can run it', () {
      writeBattery();
      final config = PackageConfig([
        Package('fuse_native', Directory(p.join(root.path, 'native')).uri),
      ]);
      void native(String version) => write(
        'native/pubspec.yaml',
        'name: fuse_native\nversion: $version\n',
      );
      native('0.2.0');
      expect(discoverNativeModules(root, config).units, hasLength(1));
      write('lib/battery/battery.web.dart', web);
      for (final old in ['0.1.9', '0.2.0', '0.2.0+1']) {
        native(old);
        expect(
          () => discoverNativeModules(root, config),
          _fails('Set fuse_native: ^0.2.1'),
        );
      }
      for (final recent in ['0.2.1', '0.2.10', '0.10.0', '1.0.0']) {
        native(recent);
        expect(discoverNativeModules(root, config).units, hasLength(1));
      }
    });

    test('generates the code that fuse_native tests in a browser', () {
      const folder = '../fuse_native/test/web';
      final contract = File('$folder/demo.native.dart');
      final native = File('unused');
      final units = [
        for (final contract in parseContracts(
          contract.readAsStringSync(),
          path: contract.path,
        ))
          NativeUnit(
            contract: contract,
            file: File('$folder/demo.native.dart'),
            ios: native,
            android: contract.name == 'Radio' ? null : native,
            web:
                contract.name == 'Radio' ? null : File('$folder/demo.web.dart'),
          ),
      ];
      final generated = File('$folder/demo.g.dart');
      if (Platform.environment['FUSE_UPDATE_GOLDENS'] == '1') {
        generated.writeAsStringSync(dartLibrary(units));
      }
      expect(generated.readAsStringSync(), dartLibrary(units));
    });
  });

  group('generated code', () {
    test('connects a module', () {
      writeBattery();
      final units = discover().units;
      final dart = dartLibrary(units);
      expect(dart, contains('class Battery implements BatterySpec'));
      expect(dart, contains('/// Reads the battery.\nclass Battery'));
      expect(dart, contains('Future<int?> level({bool exact = false}) async'));
      final swift = swiftModules(units);
      expect(swift, contains('func level(exact: Bool) async throws -> Int?'));
      expect(swift, contains('registerNativeModule("Battery"'));
      expect(
        kotlinContract(units.single),
        allOf(
          contains('package dev.app.battery\n'),
          contains('suspend fun level(exact: Boolean): Long?'),
        ),
      );
      expect(
        kotlinModules(units),
        contains('dev.app.battery.Battery(context)'),
      );
    });

    test('connects a view, whatever its members are called', () {
      writePlayer();
      final units = discover().units;
      final dart = dartLibrary(units);
      expect(dart, contains("'context': this.context"));
      expect(dart, contains("'event' => this.event?.call()"));
      expect(dart, contains('required this.context, this.in_,'));
      expect(
        kotlinContract(units.single),
        allOf(
          contains('val context: String,'),
          contains('val onEnded: (seconds: Long) -> Unit,'),
        ),
      );
      expect(swiftModules(units), contains('let in_: [Double]?'));
      expect(kotlinModules(units), contains('ComposeViewFactory("Player"'));
    });

    test('quotes the reserved words of each language', () {
      write(
        'lib/a.native.dart',
        '$_import@NativeModule()\nabstract class ASpec { Future<int> repeat(int fun); }',
      );
      write('lib/A.swift', 'class A {}');
      write('lib/A.kt', 'package a\nclass A');
      final units = discover().units;
      expect(swiftModules(units), contains('func `repeat`(fun: Int)'));
      expect(kotlinContract(units.single), contains('fun repeat(`fun`: Long)'));
      expect(kotlinModules(units), contains('a.A()'));
    });

    test('needs a package in Kotlin', () {
      writeBattery();
      write('lib/battery/Battery.kt', 'class Battery');
      expect(
        () => kotlinContract(discover().units.single),
        _fails('with a package'),
      );
    });
  });

  group('writing', () {
    test('touches only what changed', () {
      writeBattery();
      expect(writeDartModules(discover()), hasLength(1));
      expect(writeDartModules(discover()), isEmpty);
      final ios = Directory(p.join(root.path, 'ios'));
      expect(writeIosModules(ios, discover()), isTrue);
      expect(writeIosModules(ios, discover()), isFalse);
    });

    test('fuse_native declares the package that Fuse generates for', () {
      final spec = File('../fuse_native/pubspec.yaml').readAsStringSync();
      final library = generatedPackage.replaceFirst('.generated', '');
      expect(spec, contains('package: $library\n'));
    });

    test('removes the native code with the last module', () {
      writeBattery();
      final ios = Directory(p.join(root.path, 'ios'));
      final android = Directory(p.join(root.path, 'android'));
      writeIosModules(ios, discover());
      writeAndroidModules(android, discover());
      final generated = file(
        'android/app/src/main/kotlin/fuse_native/generated/FuseModules.kt',
      );
      expect(generated.existsSync(), isTrue);

      Directory(p.join(root.path, 'lib')).deleteSync(recursive: true);
      writeIosModules(ios, discover());
      writeAndroidModules(android, discover());
      expect(generated.existsSync(), isFalse);
      expect(file('ios/FuseModules').parent.listSync(), isEmpty);
    }, testOn: '!windows');

    test('fuse generate leaves an outdated native project to prebuild', () {
      writeBattery();
      write('fuse.yaml', 'name: Demo\n');
      const gradle = 'android {\n}\n';
      write('android/app/build.gradle.kts', gradle);
      generateNativeModules(root, packages());
      expect(file('lib/battery/battery.g.dart').existsSync(), isTrue);
      expect(file('android/app/build.gradle.kts').readAsStringSync(), gradle);
      expect(
        Directory(p.join(root.path, 'android/app/src')).existsSync(),
        isFalse,
      );
      expect(
        outdatedNativeFiles(
          Directory(p.join(root.path, 'android')),
          FusePlatform.android,
          discover(),
        ),
        ['build.gradle.kts'],
      );
    });
  });

  group('versions', () {
    test('of the same minor work together', () {
      void sdk(String version) => write(
        'fuse_plugin_sdk/pubspec.yaml',
        'name: fuse_plugin_sdk\nversion: $version\n',
      );
      List<String> check() =>
          incompatibleModules(packages(['fuse_plugin_sdk']), cli: '0.1.2');
      sdk('0.1.9');
      expect(check(), isEmpty);
      sdk('0.2.0');
      expect(check().single, contains('Expected fuse_plugin_sdk ^0.1.0'));
      sdk('1.1.0');
      expect(check(), hasLength(1));
      expect(incompatibleModules(packages(), cli: '0.1.2'), isEmpty);
    });

    test('of this repository share one minor', () {
      final folder = Directory('..').listSync().whereType<Directory>().where(
        (package) => File(p.join(package.path, 'pubspec.yaml')).existsSync(),
      );
      final series = fuseVersion.split('.').take(2).join('.');
      for (final package in folder) {
        final spec = readPubspec(package);
        expect(spec['version'], startsWith('$series.'), reason: package.path);
        for (final MapEntry(:key, :value)
            in objectMap(spec['dependencies'], 'dependencies').entries) {
          if (key.startsWith('fuse_')) {
            expect(value, startsWith('^$series.'), reason: package.path);
          }
        }
      }
      expect(readPubspec(Directory.current)['version'], fuseVersion);
    });
  });
}
