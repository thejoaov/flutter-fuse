import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuse_fixture/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'count': 5}));

  testWidgets('counts from the stored value', (tester) async {
    await tester.pumpWidget(const CounterApp());
    await tester.pumpAndSettle();
    expect(find.text('5'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    expect(find.text('6'), findsOneWidget);
  });

  testWidgets('scrolls and finds semantics', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(const CounterApp());
    await tester.pumpAndSettle();
    expect(find.text('Row 39'), findsNothing);
    await tester.scrollUntilVisible(find.text('Row 39'), 300);
    expect(tester.getSemantics(find.text('Row 39')).label, 'Row 39');
    semantics.dispose();
  });
}
