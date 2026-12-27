@TestOn('vm')
@Timeout(Duration(minutes: 5))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `flutter test` runs the development compiler. The one for release builds
/// changes some errors of JavaScript, so this builds an app and opens it.
void main() {
  test('names the errors of the browser in a release build', () async {
    final app = Directory.systemTemp.createTempSync('fuse_release.');
    addTearDown(() async {
      // Chrome can still write to its profile for a moment after it closes.
      for (var tries = 0; tries < 20 && app.existsSync(); tries++) {
        try {
          app.deleteSync(recursive: true);
        } on FileSystemException {
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
      }
    });
    void write(String path, String content) =>
        File('${app.path}/$path')
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(content);
    write('pubspec.yaml', """
name: release
environment:
  sdk: ^3.7.0
dependencies:
  flutter:
    sdk: flutter
  fuse_native:
    path: ${jsonEncode(Directory.current.path)}
""");
    write(
      'web/index.html',
      '<!DOCTYPE html><base href="\$FLUTTER_BASE_HREF">'
          '<script src="flutter_bootstrap.js" async></script>',
    );
    write('lib/main.dart', _main);
    for (final file in ['demo.native.dart', 'demo.g.dart', 'demo.web.dart']) {
      write('lib/$file', File('test/web/$file').readAsStringSync());
    }
    final build = await Process.run(
      Platform.environment['FUSE_FLUTTER'] ?? 'flutter',
      ['build', 'web', '--no-web-resources-cdn'],
      workingDirectory: app.path,
      runInShell: Platform.isWindows,
    );
    expect(build.exitCode, 0, reason: '${build.stdout}\n${build.stderr}');

    final result = Completer<String>();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final path = request.uri.path == '/' ? '/index.html' : request.uri.path;
      final response = request.response;
      final file = File('${app.path}/build/web$path');
      if (path == '/result') {
        result.complete(await utf8.decodeStream(request));
      } else if (file.existsSync()) {
        response.headers.contentType = switch (path.split('.').last) {
          'html' => ContentType.html,
          'js' => ContentType('text', 'javascript'),
          'wasm' => ContentType('application', 'wasm'),
          _ => ContentType.binary,
        };
        await response.addStream(file.openRead());
      } else {
        response.statusCode = HttpStatus.notFound;
      }
      await response.close();
    });
    final chrome = await Process.start(_chrome, [
      '--headless=new',
      '--no-first-run',
      '--no-sandbox',
      '--user-data-dir=${app.path}/chrome',
      'http://localhost:${server.port}',
    ]);
    unawaited(chrome.stdout.drain<void>());
    unawaited(chrome.stderr.drain<void>());
    addTearDown(() async {
      chrome.kill();
      await chrome.exitCode;
    });

    expect(
      jsonDecode(await result.future.timeout(const Duration(minutes: 1))),
      {
        'promise': 'TypeError',
        'at once': 'NotAllowedError',
        'own name': 'InvalidAddress',
        'no web code': 'Exception',
      },
    );
  });
}

String get _chrome =>
    Platform.environment['CHROME_EXECUTABLE'] ??
    (Platform.isMacOS
        ? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
        : 'google-chrome');

const _main = """
import 'dart:convert';
import 'dart:js_interop';

import 'package:flutter/services.dart';

import 'demo.g.dart';

@JS()
external JSPromise<JSAny?> fetch(String url, _Request request);

extension type _Request._(JSObject _) implements JSObject {
  external factory _Request({String method, String body});
}

Future<String> _failure(Future<Object?> call) async {
  try {
    await call;
    return 'none';
  } on PlatformException catch (error) {
    return error.code;
  } on Exception {
    return 'Exception';
  } catch (error) {
    return 'not an exception: \$error';
  }
}

void main() async {
  final body = jsonEncode({
    'promise': await _failure(const Vault().reject("new TypeError('No.')")),
    'at once': await _failure(const Vault().browserFailure(later: false)),
    'own name': await _failure(const Vault().host('nowhere')),
    'no web code': await _failure(const Radio().start()),
  });
  await fetch('/result', _Request(method: 'POST', body: body)).toDart;
}
""";
