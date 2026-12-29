part of '../fuse_router.dart';

bool get _nativeSupported =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.android);

class ToolbarAction {
  const ToolbarAction(this.title, this.onPressed);
  final String title;
  final VoidCallback onPressed;
}

class NativeToolbar extends StatelessWidget {
  const NativeToolbar({
    super.key,
    required this.title,
    this.actions = const [],
  });
  final String title;
  final List<ToolbarAction> actions;
  @override
  Widget build(BuildContext context) {
    final r = useRouter(context);
    final back = r.canGoBack();
    if (!_nativeSupported) {
      return SizedBox(
        height: 56,
        child: Row(
          children: [
            if (back) m.BackButton(onPressed: r.back),
            Expanded(child: Text(title)),
            for (final a in actions)
              m.TextButton(onPressed: a.onPressed, child: Text(a.title)),
          ],
        ),
      );
    }
    return _NativeBar(
      title: title,
      back: back,
      labels: [for (final a in actions) a.title],
      index: -1,
      onTap: (i) {
        if (i < 0) {
          r.back();
        } else {
          actions[i].onPressed();
        }
      },
    );
  }
}

class _NativeBar extends StatefulWidget {
  const _NativeBar({
    required this.labels,
    required this.index,
    required this.onTap,
    this.title,
    this.back = false,
  });
  final List<String> labels;
  final String? title;
  final int index;
  final bool back;
  final ValueChanged<int> onTap;
  @override
  State<_NativeBar> createState() => _NativeBarState();
}

class _NativeBarState extends State<_NativeBar> {
  static const viewType = 'fuse_router/bar';
  MethodChannel? channel;
  Map<String, Object?> get options => {
    'labels': widget.labels,
    'selected': widget.index,
    'title': widget.title,
    'back': widget.back,
  };
  void attach(int id) {
    if (!mounted) return;
    channel = MethodChannel('$viewType/$id')
      ..setMethodCallHandler((call) async {
        if (mounted && call.method == 'tap') {
          final i = call.arguments as int;
          if ((i >= 0 && i < widget.labels.length) ||
              (i == -1 && widget.back)) {
            widget.onTap(i);
          }
        }
      });
    update();
  }

  void update() => channel?.invokeMethod<void>('update', options);
  @override
  void didUpdateWidget(_NativeBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    update();
  }

  @override
  void dispose() {
    channel?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: widget.title == null && defaultTargetPlatform == TargetPlatform.iOS
        ? 76
        : 56,
    child: defaultTargetPlatform == TargetPlatform.iOS
        ? UiKitView(
            gestureRecognizers: {
              Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
            },
            viewType: viewType,
            creationParams: options,
            creationParamsCodec: const StandardMessageCodec(),
            onPlatformViewCreated: attach,
          )
        : AndroidView(
            viewType: viewType,
            creationParams: options,
            creationParamsCodec: const StandardMessageCodec(),
            onPlatformViewCreated: attach,
          ),
  );
}
