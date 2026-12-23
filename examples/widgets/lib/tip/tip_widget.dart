import 'package:flutter/widgets.dart';
import 'package:fuse_widgets/fuse_widgets.dart';

final tipWidget = FuseWidget<String>(
  name: 'Tip',
  semanticLabel: (tip) => tip,
  builder:
      (context, tip, size) => Align(
        alignment: Alignment.bottomLeft,
        child: Text(
          tip,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
        ),
      ),
);
