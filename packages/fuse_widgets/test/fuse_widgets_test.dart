import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuse_widgets/fuse_widgets.dart';

const _red = Color(0xFFFF0000);
const _blue = Color(0xFF0000FF);

/// Fills the widget with red in light mode and blue in dark mode.
Widget _fill(BuildContext context, Object? _, FuseWidgetSize _) => ColoredBox(
  color:
      MediaQuery.platformBrightnessOf(context) == Brightness.dark
          ? _blue
          : _red,
  child: const SizedBox.expand(),
);

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('fuse_widgets');
  late Directory folder;
  late List<String> calls;

  Map<String, Object?> manifest() =>
      jsonDecode(File('${folder.path}/manifest.json').readAsStringSync())
          as Map<String, Object?>;
  List<Map<String, Object?>> entries() =>
      (manifest()['entries']! as List<Object?>).cast();
  Map<String, Object?> image(Map<String, Object?> entry, [int index = 0]) =>
      (entry['images']! as List<Object?>)[index]! as Map<String, Object?>;

  Future<(ui.Image, ByteData)> decode(Object? file) async {
    final bytes = File('${folder.path}/$file').readAsBytesSync();
    final codec = await ui.instantiateImageCodec(bytes);
    final image = (await codec.getNextFrame()).image;
    return (image, (await image.toByteData())!);
  }

  int pixel((ui.Image, ByteData) drawing, int x, int y) =>
      drawing.$2.getUint32((y * drawing.$1.width + x) * 4);

  void host(Object? Function(MethodCall call) answer) => binding
      .defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return answer(call);
      });

  setUp(() {
    folder = Directory.systemTemp.createTempSync('fuse_widgets.');
    calls = [];
    host(
      (call) =>
          call.method != 'describe'
              ? null
              : {
                'folder': folder.path,
                'pixelRatio': 2.0,
                'targets': [
                  {'size': 'small', 'width': 100.0, 'height': 80.0},
                  {'size': 'medium', 'width': 200.0, 'height': 80.0},
                ],
              },
    );
  });
  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    folder.deleteSync(recursive: true);
  });

  test('draws every size in light and dark', () async {
    await const FuseWidget<int>(
      name: 'Streak',
      builder: _fill,
      url: 'demo://streak',
      background: Color(0xFF123456),
    ).update(1);

    expect(calls, ['describe', 'reload']);
    expect(manifest()['url'], 'demo://streak');
    expect(manifest()['background'], containsPair('light', 0xFF123456));
    final small = image(entries().single);
    expect(small['size'], 'small');
    expect(image(entries().single, 1)['size'], 'medium');

    final light = await decode(small['light']);
    expect((light.$1.width, light.$1.height), (200, 160));
    expect(pixel(light, 100, 80), 0xFF0000FF, reason: 'red, as RGBA');
    expect(pixel(light, 8, 8), 0, reason: 'the padding is transparent');
    expect(pixel(await decode(small['dark']), 100, 80), 0x0000FFFF);
  });

  test('lays out text and disposes its state', () async {
    var disposed = 0;
    await FuseWidget<int>(
      name: 'Streak',
      builder:
          (context, days, size) => _Tracked(
            onDispose: () => disposed++,
            child: LayoutBuilder(
              builder: (context, box) => Text('$days in ${box.maxWidth} $size'),
            ),
          ),
    ).update(3);
    expect(disposed, 4);
  });

  test('waits for images', () async {
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawPaint(Paint()..color = _blue);
    final source = await recorder.endRecording().toImage(4, 4);
    final png = (await source.toByteData(format: ui.ImageByteFormat.png))!;
    await FuseWidget<Uint8List>(
      name: 'Photo',
      padding: EdgeInsets.zero,
      builder:
          (context, bytes, size) => Image.memory(
            bytes,
            fit: BoxFit.fill,
            width: double.infinity,
            height: double.infinity,
          ),
    ).update(png.buffer.asUint8List());
    final light = await decode(image(entries().single)['light']);
    expect(pixel(light, 100, 80), 0x0000FFFF);
  });

  test('schedules later drawings in order', () async {
    final first = DateTime(2030);
    final second = DateTime(2031);
    await FuseWidget<int>(
      name: 'Streak',
      builder: _fill,
      semanticLabel: (days) => '$days days',
    ).update(1, later: {second: 3, first: 2});
    expect(entries().map((entry) => entry['label']), [
      '1 days',
      '2 days',
      '3 days',
    ]);
    expect(entries().map((entry) => entry['from']), [
      0,
      first.millisecondsSinceEpoch,
      second.millisecondsSinceEpoch,
    ]);
  });

  test('keeps only the last two drawings', () async {
    const widget = FuseWidget<int>(name: 'Streak', builder: _fill);
    for (var i = 0; i < 4; i++) {
      await widget.update(i);
    }
    expect(folder.listSync().whereType<Directory>(), hasLength(2));
    final version = manifest()['version'];
    expect(Directory('${folder.path}/$version').existsSync(), isTrue);
  });

  test('draws only the last of the calls that overlap', () async {
    final drawn = <int>{};
    final widget = FuseWidget<int>(
      name: 'Streak',
      builder: (context, days, size) {
        drawn.add(days);
        return Text('$days');
      },
    );
    await [for (var i = 0; i < 5; i++) widget.update(i)].last;
    expect(drawn, {4});
  });

  test('a sign-out wins over a drawing in progress', () async {
    const widget = FuseWidget<int>(name: 'Streak', builder: _fill);
    final drawing = widget.update(1);
    await Future<void>.delayed(Duration.zero);
    await widget.clear();
    await drawing;
    expect(folder.listSync(), isEmpty);
  });

  test('a failed drawing keeps the last one and lets the next run', () async {
    var fail = false;
    final widget = FuseWidget<int>(
      name: 'Streak',
      builder: (context, days, size) => Text('$days'),
      semanticLabel: (days) => fail ? throw StateError('broken') : '$days',
    );
    await widget.update(1);
    fail = true;
    await expectLater(widget.update(2), throwsStateError);
    expect(entries().single['label'], '1');
    fail = false;
    await widget.update(3);
    expect(entries().single['label'], '3');
  });

  test('does nothing where the widget does not exist', () async {
    const widget = FuseWidget<int>(name: 'Streak', builder: _fill);
    host((call) => null);
    await widget.update(1);
    expect(calls, ['describe']);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    await widget.update(1);
    await widget.clear();
    expect(folder.listSync(), isEmpty);
  });
}

class _Tracked extends StatefulWidget {
  const _Tracked({required this.onDispose, required this.child});

  final VoidCallback onDispose;
  final Widget child;

  @override
  State<_Tracked> createState() => _TrackedState();
}

class _TrackedState extends State<_Tracked> {
  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
