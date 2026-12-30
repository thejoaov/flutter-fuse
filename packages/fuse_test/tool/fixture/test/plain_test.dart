import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final log = <String>[];
  setUpAll(() => log.add('before'));
  tearDownAll(() => expect(log, ['before', 'one', 'two']));
  group('group', () {
    test('order', () => log.add('one'));
    test('order', () => log.add('two')); // The same name, twice.
  });
  test('time', () {
    fakeAsync((clock) {
      var done = false;
      Future<void>.delayed(const Duration(days: 1), () => done = true);
      clock.elapse(const Duration(days: 1));
      expect(done, isTrue);
    });
  });
}
