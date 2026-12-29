// ignore_for_file: file_names
import 'package:material_ui/material_ui.dart';
import 'package:fuse_router/fuse_router.dart' as fuse;

class Profile extends StatelessWidget {
  const Profile({super.key, required this.id});
  final String id;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: FilledButton(
        onPressed: () => fuse.router.back(result: id),
        child: Text('Flutter profile $id'),
      ),
    ),
  );
}
