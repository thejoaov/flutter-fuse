import 'package:flutter/widgets.dart';
import 'package:home_widget/home_widget.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await HomeWidget.setAppGroupId('group.dev.fuse.streaks');
  await HomeWidget.saveWidgetData('days', 12);
  await HomeWidget.updateWidget(
    iOSName: 'StreakWidget',
    qualifiedAndroidName: 'dev.fuse.streaks.widget.StreakReceiver',
  );
  runApp(
    const Center(
      child: Text('12 days', textDirection: TextDirection.ltr),
    ),
  );
}
