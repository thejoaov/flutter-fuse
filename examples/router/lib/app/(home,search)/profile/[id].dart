// ignore_for_file: file_names
import 'package:material_ui/material_ui.dart';
import 'package:fuse_router/fuse_router.dart' as fuse;

class Profile extends StatelessWidget {
  const Profile({
    super.key,
    required this.id,
    @fuse.Query() this.tab = 'overview',
  });
  final String id;
  final String tab;

  @override
  Widget build(BuildContext context) {
    final group = fuse.useSegments(context).first;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            fuse.NativeToolbar(
              title: 'Profile $id',
              actions: [
                fuse.ToolbarAction(
                  'Posts',
                  () => fuse.router.setParams({'tab': 'posts'}),
                ),
              ],
            ),
            Expanded(child: Center(child: Text('$group / $tab'))),
          ],
        ),
      ),
    );
  }
}
