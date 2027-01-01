import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

void main() {
  late Directory fixture;
  late Directory app;
  late Directory bin;
  late String cli;

  // Launch a fresh process for each command, compiling the CLI only once.
  setUpAll(() async {
    final build = Directory.systemTemp.createTempSync('fuse-cli-');
    addTearDown(() => build.deleteSync(recursive: true));
    cli = '${build.path}/fuse_cli.dill';
    final config = (await Isolate.packageConfig)!;
    final library =
        (await Isolate.resolvePackageUri(
          Uri.parse('package:fuse_cli/fuse_cli.dart'),
        ))!;
    final compiled = await Process.run(Platform.resolvedExecutable, [
      'compile',
      'kernel',
      '--packages=${config.toFilePath()}',
      '-o',
      cli,
      library.resolve('../bin/fuse_cli.dart').toFilePath(),
    ]);
    expect(
      compiled.exitCode,
      0,
      reason: '${compiled.stdout}${compiled.stderr}',
    );
  });

  void write(String path, String contents) {
    File('${app.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(contents);
  }

  Future<ProcessResult> launch(List<String> args, {Directory? from}) =>
      Process.run(
        Platform.resolvedExecutable,
        [cli, ...args],
        workingDirectory: (from ?? app).path,
        environment: {'CI': 'true'},
      );

  setUp(() {
    fixture = Directory.systemTemp.createTempSync('fuse-toolchain-');
    app = Directory('${fixture.path}/app')..createSync();
    bin = Directory('${fixture.path}/bin')..createSync();
    write('pubspec.yaml', 'name: fixture\n');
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
    [cli, 'doctor'],
    workingDirectory: app.path,
    environment: {
      'PATH': bin.path,
      if (override != null) 'FUSE_FLUTTER': override,
    },
    includeParentEnvironment: false,
  );

  test('create reports progress while scaffolding without Router', () async {
    await script('flutter', r'''
case "$1" in
  --version)
    printf '%s\n' '{"frameworkVersion":"3.50.3","dartSdkVersion":"3.14.3"}'
    ;;
  create)
    for destination do :; done
    mkdir -p "$destination"
    printf 'name: starter\ndependencies:\n  flutter:\n    sdk: flutter\n' > "$destination/pubspec.yaml"
    touch "$destination/.gitignore"
    ;;
  pub)
    [ "$2" = add ] || exit 9
    ;;
  *) exit 9 ;;
esac
''');
    final result = await Process.run(
      Platform.resolvedExecutable,
      [cli, 'create', 'starter', '--no-router'],
      workingDirectory: app.path,
      environment: {'CI': 'true', 'FUSE_FLUTTER': '${bin.path}/flutter'},
    );
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    expect(
      result.stdout.toString(),
      matches(
        r'Checking Flutter SDK…[\s\S]*Creating Flutter project…[\s\S]*'
        r'Installing starter dependencies…[\s\S]*Writing starter files…'
        r'[\s\S]*Created starter\.',
      ),
    );
    expect(result.stdout, isNot(contains('Generating routes…')));
    expect(File('${app.path}/starter/fuse.yaml').existsSync(), isTrue);
    expect(File('${app.path}/starter/lib/app/index.dart').existsSync(), isTrue);
  }, skip: Platform.isWindows);

  test(
    'create reports the SDK check before an incompatible Router error',
    () async {
      await script(
        'flutter',
        '''printf '%s\\n' '{"frameworkVersion":"3.29.3","dartSdkVersion":"3.7.2"}' ''',
      );
      final result = await Process.run(
        Platform.resolvedExecutable,
        [cli, 'create', 'starter'],
        workingDirectory: app.path,
        environment: {'CI': 'true', 'FUSE_FLUTTER': '${bin.path}/flutter'},
      );
      expect(result.exitCode, 1);
      expect(result.stdout, contains('Checking Flutter SDK…'));
      expect(result.stdout, isNot(contains('Creating Flutter project…')));
      expect(result.stderr, contains('Upgrade or pass --no-router'));
      expect(Directory('${app.path}/starter').existsSync(), isFalse);
    },
    skip: Platform.isWindows,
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

  test('test uses the fuse_test of the app, or offers to add it', () async {
    File('${app.path}/.env').writeAsStringSync('FROM_DOTENV=dotenv\n');
    File('${app.path}/.env.local').writeAsStringSync('FROM_DOTENV=local\n');
    final pubspec = File('${app.path}/pubspec.yaml');
    final config = File('${app.path}/.dart_tool/package_config.json')
      ..createSync(recursive: true);
    const without = '{"configVersion": 2, "packages": []}';
    const withRunner =
        '{"configVersion": 2, "packages": [{"name": "fuse_test", '
        '"rootUri": "../../runner", "packageUri": "lib/"}]}';
    const report =
        'printf "%s\\n" "\${0##*/}" "\$PWD" "\$FROM_DOTENV" "\${PATH%%:*}" "\$@"; '
        'exit 7';
    await script('fuse-test', report);
    await script(
      'flutter',
      'if [ "\$1" = pub ]; then echo "\$@"; '
          "echo '$withRunner' > .dart_tool/package_config.json; exit; fi\n"
          '$report',
    );
    final native = '${fixture.path}/runner/native/${Abi.current()}/fuse-test';
    File(native).parent.createSync(recursive: true);
    File('${bin.path}/fuse-test').copySync(native);

    // Python gives the command a terminal that receives the answer.
    Future<(String, int)> run({String? answer, bool inside = false}) async {
      final command = [
        Platform.resolvedExecutable,
        cli,
        ...[
          'test',
          if (!inside) app.path,
          'test/a_test.dart',
          '-t',
          'a || b',
          '-t',
          'c',
          '-x',
          'slow',
        ],
        ...['--run-skipped', '--name', 'a, b', '--plain-name', r'c$'],
      ];
      const terminal =
          'import os, pty, sys; '
          'sys.exit(os.waitstatus_to_exitcode(pty.spawn(sys.argv[1:])))';
      final child = await Process.start(
        answer == null ? command.first : 'python3',
        answer == null ? command.sublist(1) : ['-c', terminal, ...command],
        // Fuse does not ask in CI.
        environment: {'CI': '', 'FUSE_FLUTTER': '${bin.path}/flutter'},
        workingDirectory: inside ? app.path : null,
      );
      if (answer != null) child.stdin.writeln(answer);
      final output = await Future.wait([
        child.stdout.transform(systemEncoding.decoder).join(),
        child.stderr.transform(systemEncoding.decoder).join(),
      ]);
      await child.stdin.close();
      return (output.join().replaceAll('\r', ''), await child.exitCode);
    }

    String tested(String program, [String? options]) => [
      program,
      app.resolveSymbolicLinksSync(),
      'dotenv',
      bin.path,
      ...[
        'test',
        if (options != null) options,
        ...['--name=a, b', r'--plain-name=c$'],
        '--tags=a || b',
        '--tags=c',
        '--exclude-tags=slow',
      ],
      ...['--run-skipped', 'test/a_test.dart\n'],
    ].join('\n');

    config.writeAsStringSync(without);
    var (output, code) = await run();
    expect(output, startsWith(tested('flutter')));
    expect(output, contains('flutter pub add dev:fuse_test'));
    expect(code, 7);

    (output, code) = await run(answer: 'n');
    expect(output, contains('[Y/n]'));
    expect(output, endsWith(tested('flutter')));
    expect(config.readAsStringSync(), without);
    expect(code, 7);

    (output, code) = await run(answer: '');
    expect(output, contains('pub add dev:fuse_test\n'));
    expect(output, contains('experimental.\n'));
    expect(output, endsWith(tested('fuse-test')));
    expect(code, 7);

    (output, code) = await run();
    expect(output, startsWith(tested('fuse-test')));
    expect(output, isNot(contains('pub ')));

    final fuse = File('${app.path}/fuse.yaml')
      ..writeAsStringSync('tests: {concurrency: 2, flutterTester: [test/a]}\n');
    (output, code) = await run(inside: true);
    const options = '--config={"concurrency":2,"flutterTester":["test/a"]}';
    expect(output, startsWith(tested('fuse-test', options)));

    fuse.writeAsStringSync('tests: 2\n');
    (output, code) = await run();
    expect(output, contains('tests must be an object'));
    expect(code, 1);
    fuse.deleteSync();

    pubspec.writeAsStringSync('dev_dependencies: {fuse_test: any}\n');
    config.writeAsStringSync(without);
    (output, code) = await run();
    expect(output, startsWith('pub get\n${tested('fuse-test')}'));

    File(native).deleteSync();
    fuse.writeAsStringSync('tests: {paths: spec}\n');
    (output, code) = await run();
    expect(output, contains('flutter test ignores'));
    expect(output, startsWith(tested('flutter')));
    expect(output, contains('no program for'));
  }, skip: Platform.isWindows);

  test(
    'workspace resolution honors --project and positional build roots',
    () async {
      write('pubspec.yaml', 'name: workspace\nworkspace: [one, two]\n');
      write('one/pubspec.yaml', 'name: one\nresolution: workspace\n');
      write('two/pubspec.yaml', 'name: two\nresolution: workspace\n');
      write('local/bin/fuse_cli.dart', r"""
import 'dart:io';
void main(List<String> args) => stdout.writeln('${Directory.current.uri.pathSegments.reversed.skip(1).first} ${args.join("|")}');
""");
      write(
        '.dart_tool/package_config.json',
        jsonEncode({
          'configVersion': 2,
          'packages': [
            {'name': 'fuse_cli', 'rootUri': '../local', 'packageUri': 'lib/'},
          ],
        }),
      );
      final ambiguous = await launch(['build', 'apk']);
      expect(ambiguous.exitCode, 1);
      expect(ambiguous.stderr, contains('--project'));
      final local = await launch([
        '--project',
        'one',
        'new-command',
        '--flag',
        '--',
        '--release',
      ]);
      expect(
        local.stdout.toString().trim(),
        'one new-command|--flag|--|--release',
      );
      expect(
        (await launch(['build', 'apk', 'two', '--', '--profile'])).stdout,
        contains('build|apk|two|--|--profile'),
      );
      File('${app.path}/.dart_tool/package_config.json').deleteSync();
      final missing = await launch(['--project', 'one', 'run:ios']);
      expect(missing.exitCode, 1);
      expect(missing.stderr, contains('flutter pub add'));
      expect(
        File('${app.path}/one/pubspec.yaml').readAsStringSync(),
        'name: one\nresolution: workspace\n',
      );
      expect(
        (await launch(['--project', 'one'])).stdout,
        contains('Usage: fuse'),
      );
    },
  );

  test(
    'launcher delegates new flags, help, version and failure before parsing',
    () async {
      write('pinned/bin/fuse_cli.dart', r"""
import 'dart:io';
void main(List<String> args){stdout.writeln('local ${args.join("|")}');exitCode=17;}
""");
      write(
        '.dart_tool/package_config.json',
        jsonEncode({
          'configVersion': 2,
          'packages': [
            {'name': 'fuse_cli', 'rootUri': '../pinned', 'packageUri': 'lib/'},
          ],
        }),
      );
      final nested = Directory('${app.path}/lib')..createSync();
      for (final args in [
        ['future', '--unknown', '--', '--profile'],
        ['create', 'future_app', '--new-option'],
        ['--version'],
        ['--help'],
        <String>[],
      ]) {
        final result = await launch(args, from: nested);
        expect(result.exitCode, 17, reason: result.stderr.toString());
        expect(
          result.stdout,
          'local ${args.join('|')}${Platform.lineTerminator}',
        );
      }
    },
  );
}
