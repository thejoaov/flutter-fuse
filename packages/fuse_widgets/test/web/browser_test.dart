@TestOn('browser')
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuse_widgets/fuse_widgets.dart';

void main() {
  test('does nothing and prints nothing', () async {
    final printed = <String>[];
    final errors = <Object>[];
    final report = FlutterError.onError;
    FlutterError.onError = (details) => errors.add(details.exception);
    addTearDown(() => FlutterError.onError = report);
    await runZoned(
      () async {
        const goals = FuseWidgetData('goals');
        final stop = goals.listen((_) => fail('The web has no widgets.'));
        goals.listen((_) => fail('The web has no widgets.'));
        await goals.update(
          {'done': Object()},
          later: {
            DateTime(2030): {'done': 0},
          },
        );
        await goals.clear();
        await pumpEventQueue();
        stop();

        final streak = FuseWidget<int>(
          name: 'Streak',
          builder: (_, _, _) => fail('The web has no widgets.'),
        );
        await streak.update(1);
        await streak.clear();
      },
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) => printed.add(line),
      ),
    );
    expect(printed, isEmpty);
    expect(errors, isEmpty);
  });
}
