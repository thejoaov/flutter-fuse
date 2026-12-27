@TestOn('browser')
library;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'demo.g.dart';

Matcher _failsWith(String code, String message) => throwsA(
  isA<PlatformException>()
      .having((error) => error.code, 'code', code)
      .having((error) => error.message, 'message', message),
);

void main() {
  test('runs the web implementation and keeps one object', () async {
    expect(await const Vault().add(2), 2);
    expect(await const Vault().add(2, times: 3), 8);
  });

  test('passes values without a codec', () async {
    expect(await const Vault().open(['a']), isNull);
    expect(await const Vault().open(['a', 'b'], 'hi'), {
      'a': [104, 105],
      'b': [104, 105],
    });
  });

  test('keeps the failures of the implementation', () {
    expect(const Vault().lock(), _failsWith('Locked', 'Try later.'));
  });

  test('names the errors of the browser', () {
    for (final later in [true, false]) {
      expect(
        const Vault().browserFailure(later: later),
        _failsWith('NotAllowedError', 'Not now.'),
      );
    }
  });

  test('says where it runs', () async {
    expect(Vault.isSupported, isTrue);
    expect(await const Sensor().isSupported(), isTrue);
    expect(Badge.isSupported, isTrue);
    expect(Radio.isSupported, isFalse);
  });

  test('explains a module without code for the web', () {
    final missing = throwsA(
      isA<UnsupportedError>().having(
        (error) => error.message,
        'message',
        contains('Radio has no code for the web'),
      ),
    );
    expect(const Radio().start(), missing);
    expect(const Radio().start(), throwsException);
  });

  testWidgets('shows a view and receives its events', (tester) async {
    final taps = <int>[];
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Badge(context: 'New', count: 3, onTapped: taps.add),
      ),
    );
    await tester.tap(find.text('New 3'));
    expect(taps, [3]);
  });
}
