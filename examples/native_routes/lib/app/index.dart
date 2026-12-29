import 'package:material_ui/material_ui.dart';
import 'package:fuse_router/fuse_router.dart' as fuse;

import '../routes.g.dart';

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  String? selection;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(selection ?? 'Flutter'),
          FilledButton(
            onPressed: () async {
              final value = await fuse.router.push<String>(
                Routes.profile(id: '0042', tag: ['a', 'b']),
              );
              if (mounted) setState(() => selection = value);
            },
            child: const Text('Open profile'),
          ),
          if (fuse.router.canOpen(Routes.search()))
            TextButton(
              onPressed: () => fuse.router.push<void>(Routes.search()),
              child: const Text('SwiftUI search'),
            ),
          if (fuse.router.canOpen(Routes.settings()))
            TextButton(
              onPressed: () => fuse.router.push<void>(Routes.settings()),
              child: const Text('Compose settings'),
            ),
        ],
      ),
    ),
  );
}
