import 'package:material_ui/material_ui.dart';
import 'package:fuse_router/fuse_router.dart' as fuse;

class Search extends StatelessWidget {
  const Search({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const TextField(decoration: InputDecoration(labelText: 'Search')),
          ListTile(
            title: const Text('Profile 42'),
            onTap: () => fuse.router.push<void>('/profile/42'),
          ),
        ],
      ),
    ),
  );
}
