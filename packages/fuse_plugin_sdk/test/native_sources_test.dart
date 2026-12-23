import 'dart:io';

import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory root;
  late Directory native;

  File write(String path, [String content = '']) =>
      File(p.join(root.path, path))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(content);
  Directory folder(String path) => Directory(p.join(root.path, path));

  setUp(() {
    root = Directory.systemTemp.createTempSync('fuse_sdk.');
    native = Directory(p.join(root.path, 'android'))..createSync();
  });
  tearDown(() => root.deleteSync(recursive: true));

  group('iOS sources', () {
    test('are sorted by how Xcode builds them', () {
      write('native/B.swift');
      write('native/A.m');
      write('native/notes.md');
      write('native/a.native.dart');
      write('native/A.kt');
      write('native/.DS_Store');
      write('native/tone.wav');
      write('native/Info.plist');
      write('native/App.entitlements');
      write('native/Art.xcassets/Contents.json');
      final sources = IosSources.collect(root, [
        folder('native'),
      ], owner: 'demo');
      expect(sources.compiled, ['../native/A.m', '../native/B.swift']);
      expect(sources.resources, [
        '../native/Art.xcassets',
        '../native/tone.wav',
      ]);
      expect(sources.infoPlist, '../native/Info.plist');
      expect(sources.entitlements, '../native/App.entitlements');
    });

    test('explain how to localize', () {
      write('native/pt.lproj/Localizable.strings');
      expect(
        () => IosSources.collect(root, [folder('native')], owner: 'demo'),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('.xcstrings'),
          ),
        ),
      );
    });
  });

  group('the Xcode editor', () {
    String apply(String project, IosSources sources, {String owner = 'demo'}) {
      final parsed = Pbxproj.parse(project, path: 'project.pbxproj');
      XcodeEditor(
        parsed,
        owner: owner,
      ).replaceAppSources(sources, group: 'Demo');
      return parsed.toString();
    }

    test('adds files to the application and to the navigator', () {
      final project = Pbxproj.parse(
        apply(
          _project,
          IosSources(
            compiled: ['../lib/a/A.swift'],
            resources: ['../lib/a/tone.wav'],
          ),
        ),
        path: 'project.pbxproj',
      );
      final xcode = XcodeEditor(project, owner: 'demo');
      List<String?> files(String type) => [
        for (final phase in xcode.linked(xcode.app, 'buildPhases'))
          if (XcodeEditor.value(phase, 'isa') == type)
            for (final build in xcode.linked(phase, 'files'))
              XcodeEditor.value(
                xcode.object(XcodeEditor.value(build, 'fileRef')!),
                'path',
              ),
      ];
      expect(files('PBXSourcesBuildPhase'), ['../lib/a/A.swift']);
      expect(files('PBXResourcesBuildPhase'), ['../lib/a/tone.wav']);
      final group = xcode.linked(xcode.object('MAIN'), 'children').single;
      expect(XcodeEditor.value(group, 'name'), 'Demo');
      expect(xcode.linked(group, 'children'), hasLength(2));
    });

    test('replaces what it added, and nothing else', () {
      final other = apply(
        _project,
        IosSources(compiled: ['Other.swift']),
        owner: 'other',
      );
      final first = apply(other, IosSources(compiled: ['A.swift']));
      expect(apply(first, IosSources(compiled: ['A.swift'])), first);

      final second = apply(first, IosSources(compiled: ['B.swift']));
      expect(second, isNot(contains('A.swift')));
      expect(second, contains('B.swift'));
      expect(second, contains('Other.swift'));

      final removed = apply(second, IosSources());
      expect(removed, isNot(contains('B.swift')));
      expect(removed, contains('Other.swift'));
    });

    test('names a missing application target', () {
      expect(
        () =>
            XcodeEditor(
              Pbxproj.parse(
                _project.replaceAll('product-type.application', 'product-type'),
                path: 'project.pbxproj',
              ),
              owner: 'demo',
            ).app,
        throwsFormatException,
      );
    });
  });

  group('Android sources', () {
    const gradle = 'plugins {\n    id("com.android.application")\n}\n';
    String attach(String gradle, List<AndroidSources> sources) =>
        attachAndroidSources(
          gradle,
          sources,
          owner: 'demo',
          root: root,
          native: native,
        );
    void link(List<AndroidSources> sources) =>
        linkAndroidSources(sources, owner: 'demo', root: root, native: native);

    test('compile folders in place and can be removed', () {
      final sources = [
        AndroidSources(
          folders: [folder('modules/a/android')],
          resources: folder('modules/a/android/res'),
          dependencies: const ['dev.example:one:1.0'],
        ),
      ];
      final attached = attach(gradle, sources);
      expect(attached, contains('java.srcDir("../../modules/a/android")'));
      expect(attached, contains('res.srcDir("../../modules/a/android/res")'));
      expect(attached, contains('implementation("dev.example:one:1.0")'));
      expect(attach(attached, sources), attached);
      expect(attach(attached, const []), gradle);
    });

    test('keep the dependency versions of the app', () {
      final attached = attach(
        '$gradle\ndependencies {\n    implementation("dev.example:one:2.0")\n}\n',
        [
          const AndroidSources(dependencies: ['dev.example:one:1.0']),
        ],
      );
      expect(attached, isNot(contains('dev.example:one:1.0')));
    });

    test('use the Compose compiler of the Kotlin version in the app', () {
      write('android/app/build.gradle.kts');
      write(
        'android/settings.gradle.kts',
        'plugins {\n    id("org.jetbrains.kotlin.android") version "2.2.20" apply false\n}',
      );
      final attached = attach(gradle, [const AndroidSources(compose: true)]);
      expect(
        attached,
        contains('id("org.jetbrains.kotlin.plugin.compose") version "2.2.20"'),
      );
      expect(attached, contains('compose = true'));
    });

    test('ask for the Compose compiler without a Kotlin version', () {
      expect(
        () => attach(gradle, [const AndroidSources(compose: true)]),
        throwsFormatException,
      );
    });

    test('refuse Compose with Kotlin 1', () {
      write(
        'android/settings.gradle.kts',
        'plugins {\n    id("org.jetbrains.kotlin.android") version "1.8.22" apply false\n}',
      );
      expect(
        () => attach(gradle, [const AndroidSources(compose: true)]),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('Kotlin 2.0'),
          ),
        ),
      );
    });

    test('link single files and drop old links', () {
      final file = write('lib/a/A.kt', 'package a');
      link([
        AndroidSources(scope: 'A', files: [file]),
      ]);
      final linked = p.join(native.path, 'app/src/main/kotlin/demo/A/A.kt');
      expect(File(linked).readAsStringSync(), 'package a');
      expect(p.isRelative(Link(linked).targetSync()), isTrue);
      link(const []);
      expect(FileSystemEntity.isLinkSync(linked), isFalse);
      expect(file.existsSync(), isTrue);
    });
  }, testOn: '!windows');
}

const _project = '''
// !\$*UTF8*\$!
{
	archiveVersion = 1;
	objects = {
		MAIN = {
			isa = PBXGroup;
			children = (
			);
			sourceTree = "<group>";
		};
		APP = {
			isa = PBXNativeTarget;
			buildPhases = (
				SOURCES,
				RESOURCES,
			);
			name = Runner;
			productType = "com.apple.product-type.application";
		};
		SOURCES = {
			isa = PBXSourcesBuildPhase;
			files = (
			);
		};
		RESOURCES = {
			isa = PBXResourcesBuildPhase;
			files = (
			);
		};
		PROJECT = {
			isa = PBXProject;
			mainGroup = MAIN;
			targets = (
				APP,
			);
		};
	};
	rootObject = PROJECT;
}
''';
