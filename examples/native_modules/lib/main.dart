import 'package:battery/battery.dart';
import 'package:flutter/material.dart';

import 'player/player.g.dart';

void main() => runApp(const NativeApp());

class NativeApp extends StatelessWidget {
  const NativeApp({super.key});

  @override
  Widget build(BuildContext context) =>
      const MaterialApp(title: 'Native', home: HomePage());
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  String _battery = 'Not read yet';
  String _ended = 'Nothing yet';
  int _round = 1;

  Future<void> _readBattery() async {
    final level = await const Battery().level();
    if (!mounted) return;
    setState(() => _battery = level == null ? 'Not reported' : '$level%');
  }

  void _openFullScreen() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder:
          (context) => Scaffold(
            appBar: AppBar(title: const Text('Full screen')),
            body: Player(
              title: 'Whole route',
              duration: 5,
              onEnded: (seconds) => Navigator.of(context).pop(),
            ),
          ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Native modules')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        ListTile(
          title: const Text('Battery'),
          subtitle: Text(_battery),
          trailing: FilledButton(
            onPressed: _readBattery,
            child: const Text('Read'),
          ),
        ),
        ListTile(
          title: const Text('Last event'),
          subtitle: Text(_ended),
          trailing: OutlinedButton(
            onPressed: () => setState(() => _round++),
            child: const Text('Rename first'),
          ),
        ),
        for (final (index, duration) in [3, 6].indexed) ...[
          SizedBox(
            height: 180,
            child: Player(
              title: index == 0 ? 'First, round $_round' : 'Second',
              duration: duration,
              onEnded:
                  (seconds) => setState(
                    () => _ended = 'Player ${index + 1} ended at $seconds s',
                  ),
            ),
          ),
          const SizedBox(height: 16),
        ],
        FilledButton.tonal(
          onPressed: _openFullScreen,
          child: const Text('Open full screen'),
        ),
      ],
    ),
  );
}
