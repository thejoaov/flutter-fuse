import 'dart:io';

import 'package:fuse_cli/src/cli.dart';
import 'package:fuse_cli/src/launcher.dart';

Future<void> main(List<String> args) async {
  final from =
      Platform.environment['FUSE_LAUNCHER_CWD'] ?? Directory.current.path;
  exitCode = await launch(
    args,
    (local) => runCli(local, invokedFrom: Directory(from)),
  );
}
