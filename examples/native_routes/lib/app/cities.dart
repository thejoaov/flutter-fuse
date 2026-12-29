import 'package:material_ui/material_ui.dart';
import 'package:fuse_router/fuse_router.dart' as fuse;

class Cities extends StatelessWidget {
  const Cities({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: FilledButton(
        onPressed: () => fuse.router.back(result: 'Fortaleza'),
        child: const Text('Fortaleza'),
      ),
    ),
  );
}
