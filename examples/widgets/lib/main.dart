import 'package:flutter/widgets.dart';

import 'streak/streak_widget.dart';
import 'tip/tip_widget.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await streakWidget.update((days: 12, goal: 30));
  await tipWidget.update('Drink water');
  runApp(
    const Center(child: Text('12 days', textDirection: TextDirection.ltr)),
  );
}
