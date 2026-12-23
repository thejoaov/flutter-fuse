import 'dart:io';

import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';
import 'package:fuse_widgets/src/android_widget.dart';
import 'package:fuse_widgets/src/ios_widget.dart';
import 'package:fuse_widgets/src/widget_options.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:xml/xml.dart';

const _config = FuseConfig(
  name: 'Demo',
  ios: IosConfig(bundleIdentifier: 'dev.example', appleTeamId: 'TEAM123456'),
);

const _receiver = '''
package dev.example.widget

import androidx.glance.appwidget.GlanceAppWidgetReceiver

class StreakReceiver : GlanceAppWidgetReceiver() {}
''';

void main() {
  late Directory root;

  File write(String path, [String content = '']) =>
      File(p.join(root.path, path))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(content);

  void widget(String path, {String receiver = _receiver}) {
    write('$path/ios/Widget.swift', 'import WidgetKit');
    write('$path/ios/Assets.xcassets/Contents.json', '{}');
    write('$path/android/kotlin/Widget.kt', receiver);
    write('$path/android/res/xml/streak_info.xml', '<appwidget-provider />');
  }

  List<WidgetSource> resolve(List<Object?> widgets) =>
      WidgetsOptions.parse({'widgets': widgets}).resolve(root);

  setUp(() => root = Directory.systemTemp.createTempSync('fuse_widgets.'));
  tearDown(() => root.deleteSync(recursive: true));

  group('options', () {
    test('name a widget after its folder', () {
      final options = WidgetsOptions.parse({
        'widgets': ['./widgets/daily-macros', 'widgets/StreakWidget'],
      });
      expect(options.widgets.map((widget) => widget.name), [
        'DailyMacrosWidget',
        'StreakWidget',
      ]);
    });

    for (final (label, options) in <(String, Map<String, Object?>)>[
      ('no widgets', {}),
      (
        'an unknown key',
        {
          'widget': ['a'],
        },
      ),
      (
        'an invalid app group',
        {
          'appGroup': 'dev.example',
          'widgets': ['a'],
        },
      ),
      (
        'repeated names',
        {
          'widgets': ['a/streak', 'b/streak'],
        },
      ),
      (
        'an invalid name',
        {
          'widgets': [
            {'path': 'a', 'name': 'My Widget'},
          ],
        },
      ),
      (
        'a missing path',
        {
          'widgets': [
            {'name': 'Streak'},
          ],
        },
      ),
    ]) {
      test('reject $label', () {
        expect(() => WidgetsOptions.parse(options), throwsFormatException);
      });
    }

    test('reject folders that are missing, empty or outside the app', () {
      Directory(p.join(root.path, 'empty')).createSync();
      for (final path in ['missing', 'empty', '../outside', '.']) {
        expect(
          () => resolve([
            {'path': path, 'name': 'Streak'},
          ]),
          throwsFormatException,
          reason: path,
        );
      }
    });
  });

  group('iOS', () {
    String attach(Pbxproj project, List<WidgetSource> widgets) {
      attachIosWidgets(project, widgets, _config);
      return project.toString();
    }

    Pbxproj parse(String source) =>
        Pbxproj.parse(source, path: 'project.pbxproj');

    test('embeds the extension before Thin Binary', () {
      widget('widgets/streak');
      final result = attach(parse(_project), resolve(['widgets/streak']));

      final runner = result.substring(result.indexOf('RUNNER = {'));
      expect(
        runner.indexOf('Embed Foundation Extensions'),
        lessThan(runner.indexOf('THIN')),
      );
      expect(result, contains('"com.apple.product-type.app-extension"'));
      expect(result, contains('path = ../widgets/streak/ios/Widget.swift;'));
      expect(result, contains('path = ../widgets/streak/ios/Assets.xcassets;'));
      expect(result, isNot(contains('Contents.json')));
    });

    test('mirrors every app configuration', () {
      widget('widgets/streak');
      final result = attach(parse(_project), resolve(['widgets/streak']));
      expect(
        result,
        contains('PRODUCT_BUNDLE_IDENTIFIER = dev.example.StreakWidget;'),
      );
      expect(
        result,
        contains('PRODUCT_BUNDLE_IDENTIFIER = dev.example.beta.StreakWidget;'),
      );
      expect('DEVELOPMENT_TEAM = TEAM123456;'.allMatches(result), hasLength(2));
      expect(
        'baseConfigurationReference = GENERATED'.allMatches(result),
        hasLength(2),
      );
    });

    test('is idempotent and drops widgets that were removed', () {
      widget('widgets/streak');
      widget('widgets/macros');
      final both = resolve(['widgets/streak', 'widgets/macros']);
      final first = attach(parse(_project), both);
      expect(attach(parse(first), both), first);
      final one = attach(parse(first), resolve(['widgets/streak']));
      expect(one, isNot(contains('MacrosWidget')));
      expect(one, attach(parse(_project), resolve(['widgets/streak'])));
    });

    test('rejects the name of an existing target', () {
      widget('widgets/streak');
      expect(
        () => attach(
          parse(_project),
          resolve([
            {'path': 'widgets/streak', 'name': 'Runner'},
          ]),
        ),
        throwsFormatException,
      );
    });

    test('uses property lists from the widget folder', () {
      widget('widgets/streak');
      write('widgets/streak/ios/Info.plist');
      write('widgets/streak/ios/Streak.entitlements');
      final widgets = resolve(['widgets/streak']);
      final result = attach(parse(_project), widgets);
      expect(
        result,
        contains('INFOPLIST_FILE = ../widgets/streak/ios/Info.plist;'),
      );
      final native = Directory(p.join(root.path, 'ios'))..createSync();
      writeIosSupportFiles(native, widgets, 'group.dev.example');
      expect(native.listSync(), isEmpty);
    });

    test('writes the default property lists', () {
      widget('widgets/streak');
      writeIosSupportFiles(
        Directory(p.join(root.path, 'ios')),
        resolve(['widgets/streak']),
        'group.dev.example',
      );
      String read(String name) =>
          File(p.join(root.path, 'ios/StreakWidget', name)).readAsStringSync();
      expect(read('Info.plist'), contains('com.apple.widgetkit-extension'));
      expect(
        read('StreakWidget.entitlements'),
        contains('<string>group.dev.example</string>'),
      );
    });

    test('explains unsupported folders', () {
      write('widgets/a/ios/readme.txt');
      write('widgets/b/ios/Widget.swift');
      write('widgets/b/ios/pt.lproj/Localizable.strings');
      for (final path in ['widgets/a', 'widgets/b']) {
        expect(
          () => attach(parse(_project), resolve([path])),
          throwsFormatException,
        );
      }
    });
  });

  group('Android', () {
    XmlDocument manifest() => XmlDocument.parse(
      '<manifest xmlns:android="http://schemas.android.com/apk/res/android">'
      '<application /></manifest>',
    );
    late Directory native;
    setUp(() {
      native = Directory(p.join(root.path, 'android'));
      write('android/app/build.gradle.kts');
      write(
        'android/settings.gradle.kts',
        'id("org.jetbrains.kotlin.android") version "2.4.20" apply false',
      );
    });
    const gradle = 'plugins {\n    id("com.android.application")\n}\n';

    test('declares the detected receiver once', () {
      widget('widgets/streak');
      final document = manifest();
      final widgets = resolve(['widgets/streak']);
      attachAndroidReceivers(document, widgets);
      attachAndroidReceivers(document, widgets);
      final receiver = document.findAllElements('receiver').single;
      expect(
        receiver.getAttribute('android:name'),
        'dev.example.widget.StreakReceiver',
      );
      expect(receiver.toXmlString(), contains('@xml/streak_info'));
    });

    test('detects Java providers and skips abstract classes', () {
      widget(
        'widgets/streak',
        receiver: '''
package dev.example;
abstract class Base extends AppWidgetProvider {}
''',
      );
      write('widgets/streak/android/java/Streak.java', '''
package dev.example;
public class Streak extends AppWidgetProvider {}
''');
      final document = manifest();
      attachAndroidReceivers(document, resolve(['widgets/streak']));
      expect(document.toXmlString(), contains('"dev.example.Streak"'));
    });

    test('asks for a receiver when it is ambiguous', () {
      widget(
        'widgets/streak',
        receiver: '''
$_receiver
class OtherReceiver : GlanceAppWidgetReceiver() {}
''',
      );
      expect(
        () => attachAndroidReceivers(manifest(), resolve(['widgets/streak'])),
        throwsFormatException,
      );
      final document = manifest();
      attachAndroidReceivers(
        document,
        resolve([
          {
            'path': 'widgets/streak',
            'android': {'receiver': 'dev.example.widget.OtherReceiver'},
          },
        ]),
      );
      expect(document.toXmlString(), contains('OtherReceiver'));
    });

    test('compiles Glance sources in place', () {
      widget('widgets/streak');
      final widgets = resolve(['widgets/streak']);
      final result = attachAndroidSources(gradle, widgets, native);
      expect(
        result,
        contains('id("org.jetbrains.kotlin.plugin.compose") version "2.4.20"'),
      );
      expect(result, contains('../../widgets/streak/android/kotlin'));
      expect(result, contains('glance-appwidget'));
      expect(attachAndroidSources(result, widgets, native), result);
    });

    test('leaves Compose out of RemoteViews widgets', () {
      widget(
        'widgets/streak',
        receiver: 'package a\nclass Streak : AppWidgetProvider() {}',
      );
      final result = attachAndroidSources(
        gradle,
        resolve(['widgets/streak']),
        native,
      );
      expect(result, isNot(contains('compose')));
      expect(result, isNot(contains('glance')));
    });

    test('ignores widgets without Android sources', () {
      write('widgets/streak/ios/Widget.swift');
      final widgets = resolve(['widgets/streak']);
      final document = manifest();
      attachAndroidReceivers(document, widgets);
      expect(document.findAllElements('receiver'), isEmpty);
      expect(attachAndroidSources(gradle, widgets, native), gradle);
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
