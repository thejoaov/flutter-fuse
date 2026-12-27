@TestOn('browser')
library;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'demo.g.dart';

Matcher _failsWith(String code, String? message) => throwsA(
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

  test('names the errors of a promise', () {
    expect(
      const Vault().browserFailure(later: true),
      _failsWith('NotAllowedError', 'Not now.'),
    );
  });

  test('accepts any value that JavaScript throws', () {
    for (final (source, message) in [
      ("'why'", 'why'),
      ('17', '17'),
      ('null', null),
      ('undefined', null),
      ('17n', '17'),
      ("Symbol('mark')", 'Symbol(mark)'),
      ('({name: 3})', null),
      ('Object.create(null)', null),
      (
        '({get name() { throw new Error("bad name"); }, '
            'get message() { throw new Error("bad message"); }})',
        null,
      ),
    ]) {
      expect(const Vault().reject(source), _failsWith('Error', message));
    }
    expect(
      const Vault().reject(
        '({name: "CustomError", get message() { throw new Error("boom"); }})',
      ),
      _failsWith('CustomError', null),
    );
  });

  // Fails in WebAssembly on Flutter 3.29, where Dart hides these errors.
  test('names the errors that JavaScript throws at once', () {
    expect(
      const Vault().browserFailure(later: false),
      _failsWith('NotAllowedError', 'Not now.'),
    );
    expect(const WebModule().run(), _failsWith('SyntaxError', 'Broken.'));
  });

  test(
    'works with members and classes called like the ones Fuse uses',
    () async {
      expect(await const Sensor().kIsWeb(), isTrue);
      expect(await const Sensor().read(kIsWeb: false), 'web');
    },
  );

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
