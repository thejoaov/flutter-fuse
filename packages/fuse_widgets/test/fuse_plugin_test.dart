import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';
import 'package:fuse_widgets/fuse_plugin.dart' as plugin;
import 'package:fuse_widgets/src/android_widget.dart';
import 'package:fuse_widgets/src/ios_widget.dart';
import 'package:fuse_widgets/src/widget_options.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

const _config = FuseConfig(
  name: 'Demo',
  ios: IosConfig(bundleIdentifier: 'dev.example', appleTeamId: 'TEAM123456'),
);

const _group = 'group.dev.example';
const _dart = 'lib/streak/streak_widget.dart';
const _swift = 'lib/streak/StreakWidget.swift';
const _kotlin = 'lib/streak/StreakWidget.kt';

const _receiver = """
package dev.example.widget

import androidx.glance.appwidget.GlanceAppWidgetReceiver

class StreakReceiver : GlanceAppWidgetReceiver() {}
""";

void main() {
  late Directory root;

  File write(String path, [String content = '']) =>
      File(p.join(root.path, path))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(content);
  String read(String path) => File(p.join(root.path, path)).readAsStringSync();

  WidgetsOptions parse(List<Object?> widgets) =>
      WidgetsOptions.parse({'appGroup': _group, 'widgets': widgets});
  List<WidgetSource> resolve(Map<String, Object?> widget) => parse([
    {'name': 'Streak', ...widget},
  ]).resolve(root);

  String attachWidgets(
    String gradle,
    List<WidgetSource> widgets,
    Directory native,
  ) => attachAndroidSources(
    gradle,
    androidWidgetSources(widgets),
    owner: 'fuse_widgets',
    root: root,
    native: native,
  );

  setUp(() {
    root = Directory.systemTemp.createTempSync('fuse_widgets.');
    write(_dart, "final streak = FuseWidget<int>(\n  name: 'Streak',\n);");
    write(_swift, 'import WidgetKit');
    write(_kotlin, _receiver);
  });
  tearDown(() => root.deleteSync(recursive: true));

  group('options', () {
    test('detect how each platform is written', () {
      final mixed =
          parse([
            {'name': 'Streak', 'ios': _dart, 'android': _kotlin},
          ]).widgets.single;
      expect(mixed.ios!.isFlutter, isTrue);
      expect(mixed.android!.isFlutter, isFalse);

      final iosOnly =
          parse([
            {'name': 'Streak', 'ios': _swift},
          ]).widgets.single;
      expect(iosOnly.ios!.isFlutter, isFalse);
      expect(iosOnly.android, isNull);
    });

    test('need the package at run time for Flutter widgets', () {
      write('pubspec.yaml', 'dev_dependencies:\n  fuse_widgets: ^1.0.0\n');
      expect(resolve({'ios': _swift}), hasLength(1));
      expect(
        () => resolve({'ios': _swift, 'android': _dart}),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('Move fuse_widgets from dev_dependencies'),
          ),
        ),
      );
      write('pubspec.yaml', 'dependencies:\n  fuse_widgets: ^1.0.0\n');
      expect(resolve({'android': _dart}), hasLength(1));
    });

    test('accept a path, a list and a map', () {
      for (final source in [
        _swift,
        [_swift],
        {'source': _swift, 'deploymentTarget': 17.0},
      ]) {
        final widget =
            parse([
              {'name': 'Streak', 'ios': source},
            ]).widgets.single;
        expect(widget.ios!.sources, [_swift]);
      }
    });

    test('name the Xcode target after the widget', () {
      final options = parse([
        {'name': 'Streak', 'ios': _dart},
        {'name': 'MacroWidget', 'ios': _dart},
      ]);
      expect(options.widgets.map((widget) => widget.target), [
        'StreakWidget',
        'MacroWidget',
      ]);
    });

    for (final (label, widget) in <(String, Object?)>[
      ('a bare path', _dart),
      ('no name', {'ios': _dart}),
      ('an invalid name', {'name': 'My Widget', 'ios': _dart}),
      ('no platform', {'name': 'Streak'}),
      ('an unknown key', {'name': 'Streak', 'ios': _dart, 'path': 'a'}),
      ('Swift on Android', {'name': 'Streak', 'android': _swift}),
      ('Kotlin on iOS', {'name': 'Streak', 'ios': _kotlin}),
      (
        'Dart mixed with Swift',
        {
          'name': 'Streak',
          'ios': [_dart, _swift],
        },
      ),
      ('an empty list', {'name': 'Streak', 'ios': <String>[]}),
      (
        'a preview that is not a PNG',
        {'name': 'Streak', 'ios': _dart, 'preview': 'assets/streak.jpg'},
      ),
      (
        'a preview for a size the widget does not have',
        {
          'name': 'Streak',
          'ios': _dart,
          'preview': {'large': 'assets/streak.png'},
        },
      ),
      (
        'a dark preview without a light one',
        {
          'name': 'Streak',
          'ios': _dart,
          'preview': {
            'small': {'dark': 'assets/streak.png'},
          },
        },
      ),
      (
        'a preview nothing can use',
        {'name': 'Streak', 'ios': _swift, 'preview': 'assets/streak.png'},
      ),
      (
        'an unknown size',
        {
          'name': 'Streak',
          'ios': _dart,
          'sizes': ['huge'],
        },
      ),
      (
        'data that no widget of the name could read',
        {'name': 'Streak', 'ios': _dart, 'android': _dart, 'data': 'streak'},
      ),
      (
        'an invalid data name',
        {'name': 'Streak', 'ios': _swift, 'data': '../streak'},
      ),
      (
        'an empty list of data',
        {'name': 'Streak', 'ios': _swift, 'data': <String>[]},
      ),
    ]) {
      test('reject $label', () {
        expect(() => parse([widget]), throwsFormatException);
      });
    }

    test('reject repeated names and invalid app groups', () {
      const widget = {'name': 'Streak', 'ios': _dart};
      expect(() => parse([widget, widget]), throwsFormatException);
      for (final group in ['dev.example', null]) {
        expect(
          () => WidgetsOptions.parse({
            'appGroup': group,
            'widgets': [widget],
          }),
          throwsFormatException,
        );
      }
    });

    test('read one data name or a list', () {
      for (final (value, expected) in [
        ('goals', ['goals']),
        (['goals', 'streak', 'goals'], ['goals', 'streak']),
        (null, <String>[]),
      ]) {
        final widget =
            parse([
              {'name': 'Streak', 'ios': _swift, 'data': value},
            ]).widgets.single;
        expect(widget.data, expected);
      }
    });

    test('need an app group and the package at run time for data', () {
      const widget = {'name': 'Streak', 'ios': _swift, 'data': 'goals'};
      expect(
        () => WidgetsOptions.parse({
          'widgets': [widget],
        }),
        throwsFormatException,
      );
      WidgetsOptions.parse({
        'widgets': [
          {'name': 'Streak', 'android': _kotlin, 'data': 'goals'},
        ],
      });
      write('pubspec.yaml', 'dev_dependencies:\n  fuse_widgets: ^1.0.0\n');
      expect(() => resolve(widget), throwsFormatException);
    });

    test('read a bundle by name or with its settings', () {
      WidgetsOptions bundle(Object? value, [Object? ios = _swift]) =>
          WidgetsOptions.parse({
            'iosBundle': value,
            'widgets': [
              {'name': 'Streak', 'ios': ios},
            ],
          });
      expect(bundle(null).iosBundle, isNull);
      expect(bundle('HomeWidgets').iosBundle!.name, 'HomeWidgets');
      final full =
          bundle({
            'name': 'HomeWidgets',
            'deploymentTarget': 17.0,
            'buildSettings': {'SWIFT_VERSION': 6},
          }).iosBundle!;
      expect(full.deploymentTarget, '17.0');
      expect(full.buildSettings, {'SWIFT_VERSION': '6'});

      for (final value in [
        'Home Widgets',
        'StreakWidget',
        <String, Object?>{},
      ]) {
        expect(() => bundle(value), throwsFormatException, reason: '$value');
      }
      expect(
        () => bundle('HomeWidgets', {
          'source': _swift,
          'deploymentTarget': '17.0',
        }),
        throwsFormatException,
      );
    });

    test('reject sources that are missing or outside the app', () {
      for (final path in ['lib/missing.swift', '../Outside.swift', '.']) {
        expect(
          () => resolve({'ios': path}),
          throwsFormatException,
          reason: path,
        );
      }
    });

    test('read one preview or one per size', () {
      const image = (light: 'a.png', dark: null);
      const pair = (light: 'a.png', dark: 'b.png');
      for (final (value, expected) in [
        ('a.png', {WidgetSize.medium: image}),
        ({'light': 'a.png', 'dark': 'b.png'}, {WidgetSize.medium: pair}),
        (
          {
            'small': 'a.png',
            'medium': {'light': 'a.png', 'dark': 'b.png'},
          },
          {WidgetSize.medium: pair, WidgetSize.small: image},
        ),
      ]) {
        final widget =
            parse([
              {
                'name': 'Streak',
                'ios': _dart,
                'sizes': ['medium', 'small'],
                'preview': value,
              },
            ]).widgets.single;
        expect(widget.previews, expected);
      }
    });

    test('name the preview file that is missing', () {
      expect(
        () => resolve({'android': _dart, 'preview': 'assets/none.png'}),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('assets/none.png does not exist'),
          ),
        ),
      );
    });

    test('reject a Dart file without the widget', () {
      expect(
        () => parse([
          {'name': 'Other', 'ios': _dart},
        ]).resolve(root),
        throwsFormatException,
      );
    });
  });

  test('the plugin does nothing without widgets', () {
    final mods = ModRegistry();
    plugin.createPlugin()(_config, mods, const {});
    expect(mods.entitlements, isEmpty);
  });

  group('iOS', () {
    const bundle = (
      name: 'HomeWidgets',
      deploymentTarget: null,
      buildSettings: <String, String>{},
    );

    String attach(
      String project,
      List<WidgetSource> widgets, {
      BundleOptions? bundle,
    }) {
      final parsed = Pbxproj.parse(project, path: 'project.pbxproj');
      attachIosWidgets(parsed, widgets, _config, bundle: bundle);
      return parsed.toString();
    }

    void writeSupport(List<WidgetSource> widgets, {BundleOptions? bundle}) =>
        writeIosSupportFiles(
          Directory(p.join(root.path, 'ios')),
          widgets,
          _group,
          bundle: bundle,
        );

    String widget(String name, {String before = ''}) => '''
import WidgetKit
${before}struct ${name}Widget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "$name", provider: Provider()) { _ in }
  }
}
''';

    test('embeds the extension before Thin Binary', () {
      final result = attach(_project, resolve({'ios': _swift}));
      final runner = result.substring(result.indexOf('RUNNER = {'));
      expect(
        runner.indexOf('Embed Foundation Extensions'),
        lessThan(runner.indexOf('THIN')),
      );
      expect(result, contains('"com.apple.product-type.app-extension"'));
      expect(result, contains('path = ../$_swift;'));
    });

    test('takes only the iOS files of a feature folder', () {
      write('lib/streak/Assets.xcassets/Contents.json', '{}');
      final result = attach(_project, resolve({'ios': 'lib/streak'}));
      expect(result, contains('path = ../$_swift;'));
      expect(result, contains('path = ../lib/streak/Assets.xcassets;'));
      for (final other in ['Contents.json', '.dart', '.kt']) {
        expect(result, isNot(contains(other)));
      }
    });

    test('mirrors every app configuration', () {
      final result = attach(_project, resolve({'ios': _swift}));
      for (final id in ['dev.example', 'dev.example.beta']) {
        expect(
          result,
          contains('PRODUCT_BUNDLE_IDENTIFIER = $id.StreakWidget;'),
        );
      }
      expect('DEVELOPMENT_TEAM = TEAM123456;'.allMatches(result), hasLength(2));
      expect(
        'baseConfigurationReference = GENERATED'.allMatches(result),
        hasLength(2),
      );
    });

    test('is idempotent and drops widgets that were removed', () {
      final one = resolve({'ios': _swift});
      final both = [
        ...one,
        ...parse([
          {'name': 'Macros', 'ios': _swift},
        ]).resolve(root),
      ];
      final first = attach(_project, both);
      expect(attach(first, both), first);
      expect(attach(first, one), attach(_project, one));
    });

    test('rejects the name of an existing target', () {
      expect(
        () => attach(
          _project.replaceAll('name = Runner;', 'name = StreakWidget;'),
          resolve({'ios': _swift}),
        ),
        throwsFormatException,
      );
    });

    test('uses property lists listed with the sources', () {
      write('lib/streak/Info.plist');
      write('lib/streak/Streak.entitlements');
      final widgets = resolve({'ios': 'lib/streak'});
      expect(
        attach(_project, widgets),
        contains('INFOPLIST_FILE = ../lib/streak/Info.plist;'),
      );
      writeSupport(widgets);
      expect(Directory(p.join(root.path, 'ios')).existsSync(), isFalse);
    });

    test('writes the default property lists', () {
      writeSupport(resolve({'ios': _swift}));
      expect(
        read('ios/StreakWidget/Info.plist'),
        contains('com.apple.widgetkit-extension'),
      );
      expect(
        read('ios/StreakWidget/StreakWidget.entitlements'),
        contains('<string>$_group</string>'),
      );
      expect(
        File(
          p.join(root.path, 'ios/StreakWidget/StreakWidget.swift'),
        ).existsSync(),
        isFalse,
      );
    });

    test('generates the extension of a Flutter widget', () {
      final widgets = resolve({
        'ios': _dart,
        'displayName': 'My "streak"',
        'sizes': ['large', 'small'],
      });
      expect(
        attach(_project, widgets),
        contains('path = StreakWidget/StreakWidget.swift;'),
      );
      writeSupport(widgets);
      final swift = read('ios/StreakWidget/StreakWidget.swift');
      expect(swift, contains(r'private let displayName = "My \"streak\""'));
      expect(
        swift,
        contains('.supportedFamilies([.systemLarge, .systemSmall])'),
      );
    });

    test('bundles the previews with the extension', () {
      write('assets/small.png', 'small');
      write('assets/dark/small.png', 'dark');
      write('assets/medium.png', 'medium');
      final widgets = resolve({
        'ios': _dart,
        'preview': {
          'small': {
            'light': 'assets/small.png',
            'dark': 'assets/dark/small.png',
          },
          'medium': 'assets/medium.png',
        },
      });
      final project = attach(_project, widgets);
      writeSupport(widgets);
      for (final (name, content) in [
        ('small_light', 'small'),
        ('small_dark', 'dark'),
        ('medium_light', 'medium'),
      ]) {
        final path = 'StreakWidget/preview_$name.png';
        expect(project, contains('path = $path;'));
        expect(read('ios/$path'), content);
      }
      expect(project, isNot(contains('medium_dark')));
    });

    test('tells the app only about Flutter widgets', () {
      final infoPlist = <String, Object?>{};
      describeIosWidgets(
        infoPlist,
        parse([
          {'name': 'Streak', 'ios': _dart},
          {'name': 'Goals', 'ios': _swift},
          {'name': 'Water', 'android': _dart},
        ]),
      );
      expect(infoPlist['FuseWidgets'], {
        'appGroup': _group,
        'sizes': {
          'Streak': ['small', 'medium'],
        },
      });
      describeIosWidgets(infoPlist, parse([]));
      expect(infoPlist, isEmpty);
    });

    test('gives the data to every native widget that reads it', () {
      write(_swift, widget('Streak'));
      write('lib/AddGoal.swift', widget('AddGoal'));
      write('lib/Tip.swift', widget('Tip'));
      final options = parse([
        {
          'name': 'Streak',
          'ios': _swift,
          'data': ['streak', 'goals'],
        },
        {'name': 'AddGoal', 'ios': 'lib/AddGoal.swift', 'data': 'goals'},
        {'name': 'Tip', 'ios': 'lib/Tip.swift'},
        {'name': 'Water', 'android': _kotlin, 'data': 'goals'},
      ]);
      final infoPlist = <String, Object?>{};
      describeIosWidgets(infoPlist, options);
      expect(infoPlist['FuseWidgets'], {
        'appGroup': _group,
        'sizes': <String, Object?>{},
        'data': {
          'streak': ['Streak'],
          'goals': ['Streak', 'AddGoal'],
        },
      });

      final widgets = options.resolve(root);
      writeSupport(widgets);
      for (final target in ['StreakWidget', 'AddGoalWidget']) {
        final swift = read('ios/$target/FuseWidgetData.swift');
        expect(swift, contains('appGroup = "$_group"'));
        expect(swift, contains('"goals": ["Streak", "AddGoal"],'));
      }
      expect(
        File(
          p.join(root.path, 'ios/TipWidget/FuseWidgetData.swift'),
        ).existsSync(),
        isFalse,
      );
      expect(
        'path = StreakWidget/FuseWidgetData.swift;'.allMatches(
          attach(_project, widgets),
        ),
        hasLength(1),
      );
    });

    test('asks for the kind that an update reloads', () {
      write(_swift, widget('Other'));
      expect(
        () => attach(_project, resolve({'ios': _swift, 'data': 'streak'})),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('kind: "Streak"'),
          ),
        ),
      );
    });

    group('with a bundle', () {
      List<WidgetSource> both() => parse([
        {'name': 'Streak', 'ios': _swift, 'data': 'streak'},
        {
          'name': 'Tip',
          'ios': 'lib/tip.dart',
          'sizes': ['small'],
          'preview': 'assets/tip.png',
        },
        {'name': 'Water', 'android': _kotlin},
      ]).resolve(root);

      setUp(() {
        write(_swift, widget('Streak', before: '@available(iOS 17, *)\n'));
        write('lib/tip.dart', "FuseWidget<int>(name: 'Tip')");
        write('assets/tip.png', 'tip');
      });

      test('puts every widget in one extension', () {
        final project = attach(_project, both(), bundle: bundle);
        expect(
          'productType = "com.apple.product-type.app-extension"'.allMatches(
            project,
          ),
          hasLength(1),
        );
        expect(
          project,
          contains('PRODUCT_BUNDLE_IDENTIFIER = dev.example.HomeWidgets;'),
        );
        for (final file in [
          '../$_swift',
          'HomeWidgets/TipWidget.swift',
          'HomeWidgets/FuseWidgetData.swift',
          'HomeWidgets/HomeWidgets.swift',
          'HomeWidgets/preview_Tip_small_light.png',
        ]) {
          expect(project, contains('path = $file;'));
        }
        expect(attach(project, both(), bundle: bundle), project);
        // Dropping the bundle leaves nothing of it behind.
        expect(attach(project, both()), attach(_project, both()));
      });

      test('writes one entry point', () {
        writeSupport(both(), bundle: bundle);
        final main = read('ios/HomeWidgets/HomeWidgets.swift');
        expect(main, contains('@main'));
        expect(main, contains('TipWidget()'));
        expect(
          main,
          matches(RegExp(r'if #available\(iOS 17, \*\) \{\s+StreakWidget\(\)')),
        );
        final tip = read('ios/HomeWidgets/TipWidget.swift');
        expect(tip, isNot(contains('@main')));
        expect(tip, contains('preview_Tip'));
        expect(read('ios/HomeWidgets/preview_Tip_small_light.png'), 'tip');
      });

      test('uses the bundle that the app wrote', () {
        write(
          _swift,
          '${widget('Streak')}\n@main\nstruct Mine: WidgetBundle {}\n',
        );
        final project = attach(_project, both(), bundle: bundle);
        expect(project, isNot(contains('HomeWidgets/HomeWidgets.swift')));
      });

      test('explains a second entry point and a missing widget', () {
        write(_swift, widget('Streak', before: '@main\n'));
        expect(
          () => attach(_project, both(), bundle: bundle),
          throwsA(
            isA<FormatException>().having(
              (error) => error.message,
              'message',
              contains('remove @main'),
            ),
          ),
        );
        write(_swift, 'let kind = "Streak"');
        expect(
          () => writeSupport(both(), bundle: bundle),
          throwsFormatException,
        );
      });
    });

    test('explains sources it cannot build', () {
      write('empty/readme.txt');
      write('localized/Widget.swift');
      write('localized/pt.lproj/Localizable.strings');
      for (final path in ['empty', 'localized']) {
        expect(
          () => attach(_project, resolve({'ios': path})),
          throwsFormatException,
        );
      }
    });
  });

  group('Android', () {
    late Directory native;
    const main = 'android/app/src/main';
    const gradle = 'plugins {\n    id("com.android.application")\n}\n';

    XmlDocument attach(List<WidgetSource> widgets) {
      final manifest = XmlDocument.parse(
        '<manifest xmlns:android="http://schemas.android.com/apk/res/android">'
        '<application /></manifest>',
      );
      attachAndroidReceivers(manifest, widgets);
      attachAndroidReceivers(manifest, widgets);
      return manifest;
    }

    setUp(() {
      native = Directory(p.join(root.path, 'android'));
      write('android/app/build.gradle.kts');
      write(
        'android/settings.gradle.kts',
        'id("org.jetbrains.kotlin.android") version "2.4.20" apply false',
      );
    });

    test('links a Kotlin file and finds its receiver', () {
      final widgets = resolve({'android': _kotlin});
      final receiver = attach(widgets).findAllElements('receiver').single;
      expect(
        receiver.getAttribute('android:name'),
        'dev.example.widget.StreakReceiver',
      );
      expect(receiver.getAttribute('android:label'), 'Streak');
      expect(receiver.toXmlString(), contains('@xml/fuse_widgets_streak'));

      writeAndroidSupportFiles(native, widgets);
      writeAndroidSupportFiles(native, widgets);
      const link = '$main/kotlin/fuse_widgets/StreakWidget/StreakWidget.kt';
      expect(FileSystemEntity.isLinkSync(p.join(root.path, link)), isTrue);
      expect(read(link), _receiver);
      write(link, 'edited in Android Studio');
      expect(read(_kotlin), 'edited in Android Studio');
    });

    test('keeps the source when its widget is removed', () {
      writeAndroidSupportFiles(native, resolve({'android': _kotlin}));
      writeAndroidSupportFiles(native, const []);
      expect(read(_kotlin), _receiver);
      expect(
        Directory(p.join(root.path, main, 'kotlin/fuse_widgets')).existsSync(),
        isFalse,
      );
    });

    test('describes the sizes of the widget', () {
      final widgets = resolve({
        'android': _kotlin,
        'description': "Today's streak",
        'sizes': ['medium'],
      });
      writeAndroidSupportFiles(native, widgets);
      final info = read('$main/res/xml/fuse_widgets_streak.xml');
      expect(info, contains('android:targetCellWidth="4"'));
      expect(info, contains('android:resizeMode="none"'));
      expect(info, contains('glance_default_loading_layout'));
      expect(
        read('$main/res/values/fuse_widgets.xml'),
        contains(r"Today\'s streak"),
      );
    });

    test('uses the provider resource of the widget', () {
      write('lib/streak/res/xml/streak_info.xml', '<appwidget-provider />');
      final widgets = resolve({
        'android': {'source': _kotlin, 'resources': 'lib/streak/res'},
      });
      expect(attach(widgets).toXmlString(), contains('@xml/streak_info'));
      expect(
        attachWidgets(gradle, widgets, native),
        contains('res.srcDir("../../lib/streak/res")'),
      );
      writeAndroidSupportFiles(native, widgets);
      expect(
        File(
          p.join(root.path, main, 'res/xml/fuse_widgets_streak.xml'),
        ).existsSync(),
        isFalse,
      );
    });

    test('detects Java providers and skips abstract classes', () {
      write('widget/Base.kt', 'abstract class Base : AppWidgetProvider() {}');
      write('widget/Streak.java', """
package dev.example;
public class Streak extends AppWidgetProvider {}
""");
      expect(
        attach(resolve({'android': 'widget'})).toXmlString(),
        contains('"dev.example.Streak"'),
      );
    });

    test('asks for a receiver when it is ambiguous', () {
      write(_kotlin, '$_receiver\nclass Other : GlanceAppWidgetReceiver() {}');
      expect(
        () => attach(resolve({'android': _kotlin})),
        throwsFormatException,
      );
      expect(
        attach(
          resolve({
            'android': {
              'source': _kotlin,
              'receiver': 'dev.example.widget.Other',
            },
          }),
        ).toXmlString(),
        contains('"dev.example.widget.Other"'),
      );
    });

    test('compiles Glance folders in place', () {
      final widgets = resolve({'android': 'lib/streak'});
      final result = attachWidgets(gradle, widgets, native);
      expect(
        result,
        contains('id("org.jetbrains.kotlin.plugin.compose") version "2.4.20"'),
      );
      expect(result, contains('java.srcDir("../../lib/streak")'));
      expect(result, contains('glance-appwidget'));
      expect(result, contains('work-runtime:2.11.2'));
      expect(attachWidgets(result, widgets, native), result);
    });

    test('leaves Compose out of RemoteViews widgets', () {
      write(_kotlin, 'package a\nclass Streak : AppWidgetProvider() {}');
      final widgets = resolve({'android': _kotlin});
      final result = attachWidgets(gradle, widgets, native);
      expect(result, isNot(contains('compose')));
      expect(result, isNot(contains('glance')));
      writeAndroidSupportFiles(native, widgets);
      expect(
        read('$main/res/xml/fuse_widgets_streak.xml'),
        contains('@layout/fuse_widgets_loading'),
      );
    });

    test('generates the receiver of a Flutter widget', () {
      final widgets = resolve({'android': _dart, 'placeholder': "Let's go"});
      final receiver = attach(widgets).findAllElements('receiver').single;
      expect(
        receiver.getAttribute('android:name'),
        'com.fuse.fuse_widgets.generated.StreakWidget',
      );
      final data = {
        for (final entry in receiver.findElements('meta-data'))
          entry.getAttribute('android:name'): entry.getAttribute(
            'android:value',
          ),
      };
      expect(data['fuse_widgets.name'], 'Streak');
      expect(data['fuse_widgets.sizes'], 'small,medium');
      expect(data['fuse_widgets.placeholder'], r"Let\'s go");

      expect(attachWidgets(gradle, widgets, native), gradle);
      writeAndroidSupportFiles(native, widgets);
      expect(
        read('$main/java/fuse_widgets/StreakWidget.java'),
        contains('extends com.fuse.fuse_widgets.FuseWidgetProvider'),
      );
    });

    test('shows the preview of the first size in the picker', () {
      write('assets/small.png', 'small');
      write('assets/medium.png', 'medium');
      write('assets/night.png', 'night');
      final widgets = resolve({
        'android': _dart,
        'sizes': ['medium', 'small'],
        'preview': {
          'small': 'assets/small.png',
          'medium': {'light': 'assets/medium.png', 'dark': 'assets/night.png'},
        },
      });
      expect(attach(widgets).toXmlString(), contains('fuse_widgets.preview'));
      writeAndroidSupportFiles(native, widgets);
      const name = 'fuse_widgets_streak_preview';
      expect(read('$main/res/drawable-nodpi/$name.png'), 'medium');
      expect(read('$main/res/drawable-night-nodpi/$name.png'), 'night');
      expect(read('$main/res/layout/$name.xml'), contains('@drawable/$name'));
      final info = read('$main/res/xml/fuse_widgets_streak.xml');
      expect(info, contains('android:previewImage="@drawable/$name"'));
      expect(info, contains('android:previewLayout="@layout/$name"'));
    });

    test('drops the preview when the config does', () {
      write('assets/streak.png');
      writeAndroidSupportFiles(
        native,
        resolve({'android': _dart, 'preview': 'assets/streak.png'}),
      );
      final plain = resolve({'android': _dart});
      writeAndroidSupportFiles(native, plain);
      expect(
        Directory(p.join(root.path, main, 'res'))
            .listSync(recursive: true)
            .where((file) => file.path.contains('preview')),
        isEmpty,
      );
      expect(
        read('$main/res/xml/fuse_widgets_streak.xml'),
        isNot(contains('preview')),
      );
      expect(attach(plain).toXmlString(), isNot(contains('preview')));
    });

    test('gives the data to native widgets', () {
      final widgets = resolve({
        'android': _kotlin,
        'data': ['goals', 'streak'],
      });
      expect(
        attach(widgets).toXmlString(),
        contains('fuse_widgets.data" android:value="goals,streak"'),
      );
      const helper = '$main/kotlin/fuse_widgets/FuseWidgetGlance.kt';
      writeAndroidSupportFiles(native, widgets);
      expect(read(helper), contains('fun fuseWidgetData(name: String)'));

      // Java and RemoteViews read FuseWidgetData, without Compose.
      write(_kotlin, 'package a\nclass Streak : AppWidgetProvider() {}');
      writeAndroidSupportFiles(
        native,
        resolve({'android': _kotlin, 'data': 'goals'}),
      );
      expect(File(p.join(root.path, helper)).existsSync(), isFalse);
    });

    test('ignores widgets of the other platform', () {
      final widgets = resolve({'ios': _swift});
      expect(attach(widgets).findAllElements('receiver'), isEmpty);
      expect(attachWidgets(gradle, widgets, native), gradle);
      writeAndroidSupportFiles(native, widgets);
      expect(Directory(p.join(root.path, main)).existsSync(), isFalse);
    });
  });
}

const _project = r'''
// !$*UTF8*$!
{
	archiveVersion = 1;
	objects = {
		GENERATED /* Generated.xcconfig */ = {
			isa = PBXFileReference;
			path = Flutter/Generated.xcconfig;
		};
		MAIN = {
			isa = PBXGroup;
			children = (
				PRODUCTS /* Products */,
			);
		};
		PRODUCTS /* Products */ = {
			isa = PBXGroup;
			children = (
			);
		};
		RUNNER = {
			isa = PBXNativeTarget;
			buildConfigurationList = LIST;
			buildPhases = (
				THIN /* Thin Binary */,
			);
			dependencies = (
			);
			name = Runner;
			productType = "com.apple.product-type.application";
		};
		THIN /* Thin Binary */ = {
			isa = PBXShellScriptBuildPhase;
			name = "Thin Binary";
		};
		LIST = {
			isa = XCConfigurationList;
			buildConfigurations = (
				RELEASE /* Release */,
				BETA /* Release-beta */,
			);
		};
		RELEASE /* Release */ = {
			isa = XCBuildConfiguration;
			buildSettings = {
				PRODUCT_BUNDLE_IDENTIFIER = dev.example;
			};
			name = Release;
		};
		BETA /* Release-beta */ = {
			isa = XCBuildConfiguration;
			buildSettings = {
				PRODUCT_BUNDLE_IDENTIFIER = dev.example.beta;
			};
			name = "Release-beta";
		};
		ROOT = {
			isa = PBXProject;
			mainGroup = MAIN;
			productRefGroup = PRODUCTS;
			targets = (
				RUNNER /* Runner */,
			);
		};
	};
	rootObject = ROOT;
}
''';
