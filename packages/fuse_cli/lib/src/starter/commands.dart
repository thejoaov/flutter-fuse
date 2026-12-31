const commands = r'''import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../starter.dart';

class Commands extends StatelessWidget {
  const Commands({super.key});

  static const commands = {
    'Start a development session': 'fuse',
    'Check your setup': 'fuse doctor',
    'Run the tests': 'fuse test',
    'Inspect the preview profile': 'fuse config --profile preview',
    'Build an Android APK': 'fuse build apk --profile production',
  };

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return PageBody(
      children: [
        const Heading('Command reference'),
        const SizedBox(height: 8),
        Text(
          'Run these from the root of your project.',
          style: TextStyle(fontSize: 16, color: colors.onSurfaceVariant),
        ),
        const SizedBox(height: 24),
        for (final entry in commands.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.key,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.primary.withAlpha(17),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: SelectableText(
                            entry.value,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              color: colors.primary,
                              fontSize: 14,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Copy ${entry.value}',
                          icon: const Icon(Icons.copy_rounded, size: 20),
                          onPressed: () async {
                            await Clipboard.setData(
                              ClipboardData(text: entry.value),
                            );
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context)
                              ..hideCurrentSnackBar()
                              ..showSnackBar(
                                const SnackBar(
                                  content: Text('Command copied'),
                                  duration: Duration(seconds: 2),
                                ),
                              );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
''';
