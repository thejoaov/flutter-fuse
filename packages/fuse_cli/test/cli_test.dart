import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

void main() {
  late Directory fixture;
  late Directory app;
  late Directory bin;
  late Uri packageConfig;
  late String executable;

  setUp(() async {
    fixture = Directory.systemTemp.createTempSync('fuse-toolchain-');
    app = Directory('${fixture.path}/app')..createSync();
    bin = Directory('${fixture.path}/bin')..createSync();
    File('${app.path}/pubspec.yaml').writeAsStringSync('name: fixture\n');
    packageConfig = (await Isolate.packageConfig)!;
    final library =
        (await Isolate.resolvePackageUri(
          Uri.parse('package:fuse_cli/fuse_cli.dart'),
        ))!;
    executable = library.resolve('../bin/fuse_cli.dart').toFilePath();
  });
  tearDown(() => fixture.deleteSync(recursive: true));

  Future<void> script(String name, String content) async {
    final file = File('${bin.path}/$name')
      ..writeAsStringSync('#!/bin/sh\n$content\n');
    final result = await Process.run('chmod', ['+x', file.path]);
    expect(result.exitCode, 0, reason: result.stderr.toString());
  }

  Future<ProcessResult> doctor({String? override}) => Process.run(
    Platform.resolvedExecutable,
    ['--packages=${packageConfig.toFilePath()}', executable, 'doctor'],
    workingDirectory: app.path,
    environment: {
      'PATH': bin.path,
      if (override != null) 'FUSE_FLUTTER': override,
    },
    includeParentEnvironment: false,
  );

  test('a parent asdf file does not override Flutter on PATH', () async {
    File(
      '${fixture.path}/.tool-versions',
    ).writeAsStringSync('flutter 3.29.3\n');
    await script('asdf', 'printf "%s\\n" "${bin.path}/older"');
    await script(
      'older',
      '''printf '%s\\n' '{"frameworkVersion":"3.29.3"}' ''',
    );
    await script(
      'flutter',
      '''printf '%s\\n' '{"frameworkVersion":"3.50.3"}' ''',
    );
    final fromPath = await doctor();
    expect(fromPath.stdout, contains('Flutter 3.50.3'));
    expect(fromPath.stderr, isNot(contains('Flutter 3.29.3')));

    File('${app.path}/.tool-versions').writeAsStringSync('flutter 3.29.3\n');
    final fromProject = await doctor();
    expect(fromProject.stdout, contains('Flutter 3.29.3'));
  }, skip: Platform.isWindows);

  test(
    'doctor reports the app and Pub resolution even without Flutter',
    () async {
      final result = await doctor(override: '${bin.path}/missing-flutter');
      expect(result.exitCode, 1);
      expect(
        result.stderr,
        contains('Add Flutter to PATH or set FUSE_FLUTTER'),
      );
      expect(result.stderr, contains('Pub resolution missing'));
      expect(
        result.stdout,
        contains('Project ${app.resolveSymbolicLinksSync()}'),
      );
      expect(result.stdout, contains('Configuration pubspec defaults'));
    },
    skip: Platform.isWindows,
  );
}
