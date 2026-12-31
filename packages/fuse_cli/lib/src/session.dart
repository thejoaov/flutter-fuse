import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'config_io.dart';
import 'fingerprint.dart';
import 'local_build.dart';
import 'profiles.dart';
import 'template.dart';

final class DevSession {
  DevSession(
    this.root,
    this.flutter,
    this.catalog,
    this.profile,
    this.prepare,
    this.watch,
  );
  final Directory root;
  final String flutter;
  final ProfileCatalog catalog;
  Selection profile;
  final Future<int> Function(Selection, String) prepare;
  final Future<Process> Function(bool)? watch;
  final keys = StreamIterator(stdin.expand((bytes) => bytes));
  Process? app, watcher;
  String? device, platform, appId, devTools;
  int sequence = 0;

  void help() {
    stdout.writeln(
      '\n◆ Fuse   ${p.basename(root.path)}   ${profile.name ?? 'default'} · ${profile.environment}',
    );
    for (final os in ['android', 'ios']) {
      final strategy = profile.strategy(os);
      final state =
          strategy == 'existing'
              ? 'existing'
              : referenceFile(root, os).existsSync()
              ? 'managed'
              : nativeProjectExists(root, os)
              ? 'unmanaged'
              : 'not generated';
      stdout.writeln('$os  $state');
    }
    stdout.writeln(
      '${device ?? 'Waiting for device'}\n'
      'i iOS   a Android   w Chrome   p profile   t tests   ? help   q quit',
    );
    if (app != null) {
      stdout.writeln('r reload   R restart   l deep link   d DevTools');
    }
  }

  Future<String> ask(String prompt) async {
    stdout.write(prompt);
    final bytes = <int>[];
    while (await keys.moveNext()) {
      final c = keys.current;
      if (c == 10 || c == 13) break;
      if (c == 27 || c == 3) return '';
      if (c == 127 || c == 8) {
        if (bytes.isNotEmpty) {
          bytes.removeLast();
          stdout.write('\b \b');
        }
      } else if (c >= 32) {
        bytes.add(c);
        stdout.add([c]);
      }
    }
    stdout.writeln();
    return utf8.decode(bytes, allowMalformed: true).trim();
  }

  Future<String?> choose(List<String> options) async {
    if (options.length == 1) return options.single;
    for (final (i, item) in options.indexed) {
      stdout.writeln('${i + 1}. $item');
    }
    final index =
        int.tryParse(await ask('Select a number (enter to cancel): ')) ?? 0;
    return index > 0 && index <= options.length ? options[index - 1] : null;
  }

  Future<List<Values>> list(String command) async {
    final result = await Process.run(
      flutter,
      [command, '--machine'],
      workingDirectory: root.path,
      runInShell: Platform.isWindows,
    );
    if (result.exitCode != 0) throw FormatException('Could not list $command.');
    return listValue(
      jsonDecode(result.stdout as String),
      command,
    ).map((v) => objectMap(v, command)).toList();
  }

  Future<String?> findDevice(String os) async {
    if (os == 'web') return 'chrome';
    Future<List<String>> available() async => [
      for (final d in await list('devices'))
        if (d['isSupported'] != false &&
            d['targetPlatform'].toString().split('-').first == os)
          d['id'] as String,
    ];
    var ids = await available();
    if (ids.isEmpty) {
      final emulators = [
        for (final d in await list('emulators'))
          if (d['platformType'] == os) d['id'] as String,
      ];
      if (emulators.isEmpty) {
        throw FormatException('No $os emulator or device available.');
      }
      final id = await choose(emulators);
      if (id == null) return null;
      await runTool(flutter, ['emulators', '--launch', id], root);
      for (var i = 0; i < 15 && ids.isEmpty; i++) {
        await Future<void>.delayed(const Duration(seconds: 2));
        ids = await available();
      }
    }
    if (ids.isEmpty) {
      throw FormatException('No $os device ready. Try again after boot.');
    }
    return choose(ids);
  }

  void event(String line) {
    if (!line.startsWith('[')) {
      stdout.writeln(line);
      return;
    }
    try {
      for (final message in listValue(jsonDecode(line), 'Flutter events')) {
        final value = objectMap(message, 'event');
        final params = objectMap(value['params'], 'params');
        switch (value['event']) {
          case 'app.start':
            appId = params['appId'] as String?;
          case 'app.started':
            stdout.writeln('Running on $device. Press ? for shortcuts.');
          case 'app.devTools':
            devTools = params['uri'] as String?;
          case 'app.log':
            stdout.writeln(params['log']);
          case 'app.progress':
            if (params['message'] != null) stdout.writeln(params['message']);
        }
        if (value['error'] != null) stderr.writeln(value['error']);
      }
    } on FormatException {
      stdout.writeln(line);
    }
  }

  void send(String method, [Values params = const {}]) {
    if (appId == null || app == null) {
      stderr.writeln('No running app yet.');
      return;
    }
    app!.stdin.writeln(
      jsonEncode([
        {
          'id': ++sequence,
          'method': method,
          'params': {'appId': appId, ...params},
        },
      ]),
    );
  }

  Future<void> stop() async {
    watcher?.kill();
    watcher = null;
    final child = app;
    if (child != null) {
      if (appId != null) {
        send('app.stop');
      } else {
        child.kill();
      }
      await child.exitCode.timeout(
        const Duration(seconds: 5),
        onTimeout: () {
          child.kill(ProcessSignal.sigkill);
          return 1;
        },
      );
    }
    app = null;
    appId = null;
    device = null;
    devTools = null;
  }

  Future<void> run(String os, String id, Selection selected) async {
    final arguments = selected.flutterArgs(root, os, []);
    await stop();
    if (await prepare(selected, os) != 0) return;
    final child = await Process.start(
      flutter,
      ['run', '--machine', '-d', id, ...arguments],
      workingDirectory: root.path,
      environment: selected.env(root),
      runInShell: Platform.isWindows,
    );
    platform = os;
    device = id;
    profile = selected;
    app = child;
    child.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(event);
    child.stderr.listen(stderr.add);
    child.stdin.done.catchError((Object _) {});
    unawaited(
      child.exitCode.then((code) {
        if (app == child) {
          watcher?.kill();
          watcher = null;
          app = null;
          appId = null;
          device = null;
          devTools = null;
          stdout.writeln('Flutter exited ($code). Press ? for shortcuts.');
        }
      }),
    );
    final routes = await watch?.call(true);
    if (app == child) {
      watcher = routes;
    } else {
      routes?.kill();
    }
  }

  Future<void> open(String link) async {
    final uri = Uri.tryParse(link);
    if (uri == null || !['http', 'https'].contains(uri.scheme)) {
      throw const FormatException('Expected a web URL.');
    }
    if (Platform.isWindows) {
      await runTool('rundll32', ['url.dll,FileProtocolHandler', link], root);
    } else {
      await runTool(Platform.isMacOS ? 'open' : 'xdg-open', [link], root);
    }
  }

  Future<void> handle(String key) async {
    switch (key) {
      case '?':
        help();
      case 'i' || 'a' || 'w':
        final os = {'i': 'ios', 'a': 'android', 'w': 'web'}[key]!;
        final id = await findDevice(os);
        if (id != null) await run(os, id, profile);
      case 'r' || 'R':
        send('app.restart', {'fullRestart': key == 'R'});
      case 'p':
        if (catalog.names.isEmpty) {
          stdout.writeln('No profiles configured.');
          return;
        }
        final name = await choose(catalog.names.toList());
        if (name == null || name == profile.name) return;
        final selected = catalog.select(name);
        if (device == null) {
          profile = selected;
          help();
          return;
        }
        if ((await ask('Stop and relaunch on $device? [y/N] ')).toLowerCase() ==
                'y' &&
            device != null) {
          await run(platform!, device!, selected);
        }
      case 't':
        final status = await runTests(
          root,
          [],
          confirm:
              () async =>
                  (await ask(
                    'Add experimental fuse_test? [y/N] ',
                  )).toLowerCase() ==
                  'y',
        );
        stdout.writeln('Tests exited ($status).');
      case 'd':
        if (devTools == null || profile.values['devtools'] == false) {
          stdout.writeln('Flutter DevTools unavailable.');
          return;
        }
        await open(devTools!);
      case 'l':
        if (device == null) {
          stdout.writeln('Start an app first.');
          return;
        }
        final link = await ask('URL: ');
        final uri = Uri.tryParse(link);
        if (uri == null || !uri.hasScheme) {
          throw const FormatException('Use a full deep link.');
        }
        if (platform == 'ios') {
          await runTool('xcrun', ['simctl', 'openurl', device!, link], root);
        } else if (platform == 'android') {
          await runTool('adb', [
            '-s',
            device!,
            'shell',
            'am',
            'start',
            '-a',
            'android.intent.action.VIEW',
            '-d',
            "'${link.replaceAll("'", "'\\''")}'",
          ], root);
        } else {
          await open(link);
        }
    }
  }

  Future<int> start() async {
    final echo = stdin.echoMode;
    final lines = stdin.lineMode;
    var closed = false;
    void restore() {
      if (closed) return;
      closed = true;
      try {
        stdin.lineMode = lines;
        stdin.echoMode = echo;
      } on StdinException {
        // An EOF may have already closed the terminal descriptor.
      }
    }

    final signals = [
      for (final signal in [
        ProcessSignal.sigint,
        if (!Platform.isWindows) ProcessSignal.sigterm,
      ])
        signal.watch().listen((_) {
          restore();
          unawaited(keys.cancel());
        }),
    ];
    try {
      stdin.echoMode = false;
      stdin.lineMode = false;
      help();
      while (!closed && await keys.moveNext()) {
        final key = String.fromCharCode(keys.current);
        if (key == 'q' || keys.current == 3) break;
        try {
          await handle(key);
        } on Object catch (e) {
          stderr.writeln('Fuse: $e');
        } finally {
          // Flutter test restores canonical input after using the shared TTY.
          if (!closed) {
            stdin.echoMode = false;
            stdin.lineMode = false;
          }
        }
      }
    } finally {
      restore();
      for (final subscription in signals) {
        await subscription.cancel();
      }
      await keys.cancel();
      await stop();
    }
    return 0;
  }
}
