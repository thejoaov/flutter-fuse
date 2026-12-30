// Stands in for the frontend server of `flutter test`. See official.rs.
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  final answer = Platform.environment['FUSE_CAPTURE']!;
  File('$answer.part')
    ..writeAsStringSync(jsonEncode(args), flush: true)
    ..renameSync(answer);
  // Report one error, so that Flutter ends as after any failed compilation.
  await for (final line in stdin
      .transform(utf8.decoder)
      .transform(const LineSplitter())) {
    if (line.startsWith('compile ')) {
      stdout.write(
        'result fuse\nNot compiled: only the options were needed.\nfuse\nfuse none 1\n',
      );
      await stdout.flush();
    } else if (line == 'quit') {
      break;
    }
  }
}
