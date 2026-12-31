import 'dart:convert';
import 'dart:io';

import 'package:fuse_cli/src/profiles.dart';
import 'package:fuse_cli/src/session.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory root;
  late File flutter;
  final profiles = ProfileCatalog({
    'profiles': {
      'development': {'target': 'lib/dev.dart'},
      'preview': {'devtools': false},
    },
  });
  late DevSession session;
  setUp(() async {
    root = Directory.systemTemp.createTempSync('fuse-session-');
    flutter = File(p.join(root.path, 'flutter'))
      ..writeAsStringSync(r'''#!/bin/sh
set -eu
case "$1" in
  devices) cat devices.json ;;
  emulators) echo '[]' ;;
  run)
    echo "$FUSE_PROFILE $*" >> runs
    echo '[{"event":"app.start","params":{"appId":"one"}}]'
    echo '[{"event":"app.devTools","params":{"uri":"http://localhost:1234/"}}]'
    while read -r request; do
      echo "$request" >> messages
      case "$request" in *app.stop*) exit 0;; esac
    done
    ;;
esac
''');
    await Process.run('chmod', ['+x', flutter.path]);
    session = DevSession(
      root,
      flutter.path,
      profiles,
      profiles.select('development', inherited: const {}),
      (_, _) async => 0,
      null,
    );
  });
  tearDown(() async {
    await session.stop();
    root.deleteSync(recursive: true);
  });
  test(
    'device discovery filters unsupported targets and reports an empty list',
    () async {
      final devices = File(p.join(root.path, 'devices.json'))
        ..writeAsStringSync('''[
      {"id":"unsupported","targetPlatform":"ios","isSupported":false},
      {"id":"phone","targetPlatform":"android-arm64"},
      {"id":"simulator","targetPlatform":"ios"}
    ]''');
      expect(await session.findDevice('ios'), 'simulator');
      expect(await session.findDevice('android'), 'phone');
      expect(await session.findDevice('web'), 'chrome');
      devices.writeAsStringSync('[]');
      await expectLater(session.findDevice('android'), throwsFormatException);
    },
    skip: Platform.isWindows,
  );
  test(
    'Flutter machine commands target one app and stop before relaunch',
    () async {
      Future<void> ready() async {
        for (var i = 0; i < 100 && session.devTools == null; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect(session.appId, 'one');
        expect(session.devTools, 'http://localhost:1234/');
      }

      await session.handle('w');
      await ready();
      await session.handle('r');
      await session.handle('R');
      await session.run(
        'web',
        'chrome',
        profiles.select('preview', inherited: const {}),
      );
      await ready();
      await session.stop();
      final messages =
          File(p.join(root.path, 'messages'))
              .readAsLinesSync()
              .map(
                (line) => (jsonDecode(line) as List<Object?>).single as Values,
              )
              .toList();
      expect(messages.map((m) => m['method']), [
        'app.restart',
        'app.restart',
        'app.stop',
        'app.stop',
      ]);
      expect(messages[0]['params'], {'appId': 'one', 'fullRestart': false});
      expect(messages[1]['params'], {'appId': 'one', 'fullRestart': true});
      expect(File(p.join(root.path, 'runs')).readAsLinesSync(), [
        'development run --machine -d chrome --target=lib/dev.dart',
        'preview run --machine -d chrome',
      ]);
      expect(session.app, isNull);
      expect(session.devTools, isNull);
    },
    skip: Platform.isWindows,
  );
}
