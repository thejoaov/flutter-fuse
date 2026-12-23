import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

const _imageTimeout = Duration(seconds: 5);

/// Draws [child] outside the app's tree and returns a transparent PNG.
Future<Uint8List> renderToPng(
  Widget child, {
  required Size size,
  required double pixelRatio,
  required ui.Brightness brightness,
  required TextDirection textDirection,
}) async {
  final view = WidgetsBinding.instance.platformDispatcher.implicitView;
  if (view == null) {
    throw StateError('fuse_widgets: this Flutter engine has no view.');
  }
  final boundary = RenderRepaintBoundary();
  final root = RenderView(
    view: view,
    configuration: ViewConfiguration(
      logicalConstraints: BoxConstraints.tight(size),
      physicalConstraints: BoxConstraints.tight(size * pixelRatio),
      devicePixelRatio: pixelRatio,
    ),
    child: boundary,
  );
  final pipeline = PipelineOwner()..rootNode = root;
  final focus = FocusManager();
  final owner = BuildOwner(focusManager: focus);
  root.prepareInitialFrame();

  RenderObjectToWidgetElement<RenderBox>? element;
  void draw(Widget? tree) {
    element = RenderObjectToWidgetAdapter<RenderBox>(
      container: boundary,
      child: tree,
    ).attachToRenderTree(owner, element);
    owner.buildScope(element!);
    pipeline.flushLayout();
    // Layout builders can build more widgets during layout.
    owner.finalizeTree();
    pipeline
      ..flushCompositingBits()
      ..flushPaint();
  }

  final tree = MediaQuery(
    data: MediaQueryData(
      size: size,
      devicePixelRatio: pixelRatio,
      platformBrightness: brightness,
      disableAnimations: true,
    ),
    child: Directionality(
      textDirection: textDirection,
      child: DefaultTextStyle(
        style: TextStyle(
          color:
              brightness == ui.Brightness.dark
                  ? const Color(0xFFFFFFFF)
                  : const Color(0xFF000000),
          fontSize: 14,
        ),
        child: child,
      ),
    ),
  );

  ui.Image? image;
  try {
    final cache = PaintingBinding.instance.imageCache;
    final unrelated = cache.pendingImageCount;
    draw(tree);
    if (await _loadImages(cache, unrelated)) draw(tree);
    image = await boundary.toImage(pixelRatio: pixelRatio);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  } finally {
    image?.dispose();
    // Disposes the state objects the tree created.
    if (element != null) draw(null);
    pipeline.rootNode = null;
    root.dispose();
    boundary.dispose();
    focus.dispose();
    pipeline.dispose();
  }
}

/// Waits for the images the tree asked for. Returns whether there were any.
///
/// The app itself may be loading [unrelated] images in the same cache.
Future<bool> _loadImages(ImageCache cache, int unrelated) async {
  if (cache.pendingImageCount <= unrelated) return false;
  final deadline = DateTime.now().add(_imageTimeout);
  while (cache.pendingImageCount > unrelated &&
      DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 16));
  }
  return true;
}
