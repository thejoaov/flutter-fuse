// Keep this demo runnable on Flutter releases before the Material split.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:fuse_live_activities/fuse_live_activities.dart';

void main() => runApp(
  MaterialApp(
    theme: ThemeData(colorSchemeSeed: Colors.teal),
    onGenerateRoute:
        (_) => MaterialPageRoute<void>(builder: (_) => const Demo()),
  ),
);

class Demo extends StatefulWidget {
  const Demo({super.key});

  @override
  State<Demo> createState() => _DemoState();
}

class _DemoState extends State<Demo> with WidgetsBindingObserver {
  static const id = 'tea';
  String status = 'Checking availability…';
  bool custom = false;
  bool alert = true;
  bool card = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    run();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) run();
  }

  Future<void> run([String? command]) async {
    try {
      final access =
          command == 'allow'
              ? await FuseLiveActivities.requestNotifications()
              : await FuseLiveActivities.availability();
      var saved = await FuseLiveActivities.read(id);
      if (command == 'end') {
        await FuseLiveActivities.end(id);
        saved = null;
      } else if (command == 'start' || command == 'update') {
        final now = DateTime.now();
        final end =
            command == 'start'
                ? now.add(const Duration(minutes: 3))
                : saved?.deadline;
        final running = end != null && end.isAfter(now);
        saved = await FuseLiveActivities.save(
          LiveActivity(
            id: id,
            title: 'Green tea',
            link: Uri.parse('livedemo://tea'),
            compact: '80°C',
            deadline: running ? end : null,
            lastInteraction: now,
            inactivity: const Duration(minutes: 10),
            visible: card,
            reminder: alert && running ? 'Your tea is ready' : null,
            androidMode:
                custom ? AndroidLiveMode.custom : AndroidLiveMode.standard,
            layout: const LiveBlock.column([
              LiveBlock.row([
                LiveBlock.icon('cup.and.saucer', fallback: '🍵'),
                LiveBlock.metric('Water', '80°C'),
                LiveBlock.countdown(),
              ]),
              LiveBlock.subtitle('Infusion 1 of 2'),
              LiveBlock.progress(0.5),
            ]),
            actions:
                running
                    ? const [
                      LiveAction.extend(
                        'extra',
                        '+30 s',
                        Duration(seconds: 30),
                      ),
                      LiveAction.skip('skip', 'Skip'),
                    ]
                    : const [],
          ),
          previous: saved,
        );
      }
      if (!mounted) return;
      setState(() {
        status =
            'Cards ${access.cards} • Alerts ${access.alerts} • Promotion ${access.promotion}\n'
            'Deadline ${saved?.deadline?.toLocal() ?? "—"}\n'
            'Last action ${saved?.action ?? "—"} • Dismissed ${saved?.dismissed ?? false}';
      });
    } catch (error) {
      if (mounted) setState(() => status = error.toString());
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Tea timer')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(status),
        TextButton(
          onPressed: () => run('allow'),
          child: const Text('Allow notifications'),
        ),
        SwitchListTile(
          title: const Text('Android custom layout'),
          value: custom,
          onChanged: (value) => setState(() => custom = value),
        ),
        SwitchListTile(
          title: const Text('Show card'),
          value: card,
          onChanged: (value) => setState(() => card = value),
        ),
        SwitchListTile(
          title: const Text('Timer alert'),
          value: alert,
          onChanged: (value) => setState(() => alert = value),
        ),
        FilledButton(
          onPressed: () => run('start'),
          child: const Text('Start 3 minutes'),
        ),
        OutlinedButton(
          onPressed: () => run('update'),
          child: const Text('Apply without restarting'),
        ),
        TextButton(
          onPressed: () => run(),
          child: const Text('Read native state'),
        ),
        TextButton(
          onPressed: () => run('end'),
          child: const Text('End session'),
        ),
      ],
    ),
  );
}
