import 'package:material_ui/material_ui.dart';
import 'package:fuse_router/fuse_router.dart' as fuse;

import '../../routes.g.dart';

class Home extends StatelessWidget {
  const Home({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: FilledButton(
        onPressed: () =>
            fuse.router.push<void>(Routes.profile(id: '42', tab: 'posts')),
        child: const Text('Open profile'),
      ),
    ),
  );
}
