import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

// Must fail in both runners, and only in the first case.
void main() {
  testWidgets('regression', (tester) async {
    await tester.pumpWidget(const Text('a', textDirection: TextDirection.ltr));
    expect(find.text('b'), findsOneWidget);
  });
  test('passes', () => expect(1 + 1, 2));
}
