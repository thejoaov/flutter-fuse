import 'package:flutter/widgets.dart';
import 'package:fuse_router/fuse_router.dart' as fuse;

class MainTabs extends StatelessWidget {
  const MainTabs({super.key});

  @override
  Widget build(BuildContext context) => const fuse.NativeTabs(
    children: [
      fuse.TabScreen(
        name: '(home)',
        options: fuse.TabsOptions(title: 'Home'),
      ),
      fuse.TabScreen(
        name: '(search)',
        options: fuse.TabsOptions(title: 'Search'),
      ),
    ],
  );
}
