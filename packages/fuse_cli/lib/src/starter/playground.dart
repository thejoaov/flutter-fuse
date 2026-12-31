const playground = r'''import 'package:material_ui/material_ui.dart';

import '../sky.dart';
import '../starter.dart';

class Playground extends StatefulWidget {
  const Playground({super.key});
  @override
  State<Playground> createState() => _PlaygroundState();
}

class _PlaygroundState extends State<Playground> {
  Sky sky = Sky.sunrise;
  double altitude = .55;

  @override
  Widget build(BuildContext context) => PageBody(
    children: [
      Flight(sky: sky, altitude: altitude),
      const SizedBox(height: 26),
      Row(
        children: [
          const Expanded(child: Heading('Flight controls')),
          IconButton(
            tooltip: 'Reset flight',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () => setState(() {
              sky = Sky.sunrise;
              altitude = .55;
            }),
          ),
        ],
      ),
      const SizedBox(height: 14),
      Wrap(
        spacing: 10,
        runSpacing: 6,
        children: [
          for (final time in Sky.values)
            ChoiceChip(
              label: Text(switch (time) {
                Sky.sunrise => 'Sunrise',
                Sky.afternoon => 'Afternoon',
                Sky.midnight => 'Midnight',
              }),
              selected: sky == time,
              showCheckmark: false,
              avatar: CircleAvatar(backgroundColor: Color(time.palette.first)),
              onSelected: (_) => setState(() => sky = time),
            ),
        ],
      ),
      const SizedBox(height: 20),
      Text(
        'Altitude  ${(altitude * 100).round()}%',
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
      Slider(
        value: altitude,
        semanticFormatterCallback: (value) =>
            'Altitude ${(value * 100).round()}%',
        onChanged: (value) => setState(() => altitude = value),
      ),
    ],
  );
}
''';
