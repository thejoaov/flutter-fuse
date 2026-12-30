import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() => runApp(const CounterApp());

class CounterApp extends StatelessWidget {
  const CounterApp({super.key});
  @override
  Widget build(BuildContext context) => const MaterialApp(home: Counter());
}

class Counter extends StatefulWidget {
  const Counter({super.key});
  @override
  State<Counter> createState() => _CounterState();
}

class _CounterState extends State<Counter> {
  int count = 0;
  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (mounted) setState(() => count = p.getInt('count') ?? 0);
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Counter')),
    body: ListView(
      children: [
        Text('$count', style: Theme.of(context).textTheme.headlineMedium),
        AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          width: 100.0 + count * 10,
          height: 40,
          color: Colors.blue,
        ),
        for (var i = 0; i < 40; i++) ListTile(title: Text('Row $i')),
      ],
    ),
    floatingActionButton: FloatingActionButton(
      onPressed: () => setState(() => count++),
      child: const Icon(Icons.add),
    ),
  );
}
