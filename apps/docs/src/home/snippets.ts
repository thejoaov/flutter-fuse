/** The lines of the config, with the step of the stage that adds each one. */
export const config = (camera: string) => [
  { step: 1, text: 'name: Streaks' },
  { step: 2, text: 'icon: assets/icon.png' },
  { step: 0, text: 'android:' },
  { step: 0, text: '  package: dev.fuse.streaks' },
  { step: 3, text: '  permissions: [CAMERA]' },
  { step: 0, text: 'ios:' },
  { step: 0, text: '  bundleIdentifier: dev.fuse.streaks' },
  { step: 3, text: '  infoPlist:' },
  { step: 3, text: `    NSCameraUsageDescription: ${camera}` },
  { step: 4, text: 'plugins:' },
  { step: 4, text: '  - name: fuse_widgets' },
  { step: 4, text: '    options:' },
  { step: 4, text: '      appGroup: group.dev.fuse.streaks' },
  { step: 4, text: '      widgets:' },
  { step: 4, text: '        - name: Streak' },
  { step: 4, text: '          ios: lib/streak_widget.dart' },
  { step: 4, text: '          android: lib/streak_widget.dart' },
];

// DAYS becomes the number on the slider.
export const streak = (label: string) => `
final streakWidget = FuseWidget<int>(
  name: 'Streak',
  builder: (context, days, size) => Row(
    children: [
      StreakRing(days),
      if (size != FuseWidgetSize.small)
        const Text('${label}'),
    ],
  ),
);

await streakWidget.update(DAYS);
`;

export const batteryDart = `
@NativeModule()
abstract class BatterySpec {
  Future<int> level();
}
`;

export const batterySwift = `
import UIKit

final class Battery: BatterySpec {
  func level() -> Int {
    let device = UIDevice.current
    device.isBatteryMonitoringEnabled = true
    return Int(device.batteryLevel * 100)
  }
}
`;

export const batteryKotlin = `
class Battery(context: Context) : BatterySpec {
    private val manager = context
        .getSystemService(BatteryManager::class.java)

    override suspend fun level(): Long = manager
        .getIntProperty(BATTERY_PROPERTY_CAPACITY)
        .toLong()
}
`;

export const batteryUse = 'final level = await const Battery().level();';

export const plugin = `
import 'package:fuse_cli/config.dart';

ConfigPlugin createPlugin() => (config, mods, options) {
  mods.withInfoPlist((plist, context) {
    plist['NSCameraUsageDescription'] = options['message'];
    return plist;
  });
  return config;
};
`;

export const plist = (camera: string) => `
<key>NSCameraUsageDescription</key>
<string>${camera}</string>
`;

export const teaTimer = ({ tea, skip }: { tea: string; skip: string }) => `
const brew = Duration(minutes: 3);
final tea = LiveActivity(
  id: 'tea',
  title: '${tea}',
  link: Uri.parse('tea://session/tea'),
  compact: '80°C',
  deadline: DateTime.now().add(brew),
  layout: const LiveBlock.row([
    LiveBlock.text('80°C'),
    LiveBlock.countdown(),
  ]),
  actions: const [
    LiveAction.extend(
      'extra', '+30 s',
      Duration(seconds: 30),
    ),
    LiveAction.skip('skip', '${skip}'),
  ],
);

await FuseLiveActivities.save(tea);
`;

export const cityScreens = {
  swift: `
struct Cities: View {
  @Environment(\\.fuseRouter) var router

  var body: some View {
    VStack {
      let cities = ["Recife", "Fortaleza"]
      ForEach(cities, id: \\.self) { city in
        Button(city) {
          router.back(result: city)
        }
      }
    }
  }
}`,
  kotlin: `
@Composable
fun Cities() {
  val router = LocalFuseRouter.current
  val cities = listOf("Recife", "Fortaleza")
  Column {
    for (city in cities) {
      Button(onClick = {
        router.back(result = city)
      }) { Text(city) }
    }
  }
}`,
  dart: `
class Cities extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final city in ['Recife', 'Fortaleza'])
        TextButton(
          onPressed: () =>
              fuse.router.back(result: city),
          child: Text(city),
        ),
    ],
  );
}`,
};
