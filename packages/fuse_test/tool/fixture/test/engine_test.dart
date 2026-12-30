import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('assets, manifest and package fonts', (tester) async {
    expect(await rootBundle.loadString('assets/hello.txt'), 'olá, fixture');
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    expect(manifest.listAssets(), contains('assets/dot.png'));
    expect(
      await rootBundle.loadString('FontManifest.json'),
      allOf(contains('MaterialIcons'), contains('cupertino_icons')),
    );
  });

  testWidgets('decodes and paints an image', (tester) async {
    final bytes = (await rootBundle.load('assets/dot.png')).buffer
        .asUint8List();
    await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(bytes);
      final image = (await codec.getNextFrame()).image;
      expect((image.width, image.height), (4, 4));
      final recorder = ui.PictureRecorder();
      Canvas(recorder)
        ..drawColor(const Color(0xFF00FF00), BlendMode.src)
        ..drawImage(image, Offset.zero, Paint());
      final out = await recorder.endRecording().toImage(8, 8);
      final pixels = (await out.toByteData())!;
      expect(pixels.getUint32(4 * (7 * 8 + 7)), 0x00FF00FF);
      expect(pixels.getUint32(4 * 3), 0xB40080FF);
    });
  });

  test('text metrics', () {
    final painter = TextPainter(
      text: const TextSpan(
        text: 'one two three',
        style: TextStyle(fontSize: 10),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 75);
    expect(painter.size, const Size(75, 20));
    expect(painter.getPositionForOffset(const Offset(12, 15)).offset, 9);
  });

  testWidgets('platform channels', (tester) async {
    const channel = MethodChannel('fixture');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => '${call.method}!',
    );
    expect(await channel.invokeMethod<String>('hi'), 'hi!');
  });

  // Not every Flutter defines the same names. The name of the case carries the values,
  // so versions.py compares them with those of `flutter test`.
  const values = [
    String.fromEnvironment('FLUTTER_BUILD_NAME', defaultValue: '-'),
    String.fromEnvironment('FLUTTER_CHANNEL', defaultValue: '-'),
    String.fromEnvironment('FLUTTER_ENGINE_REVISION', defaultValue: '-'),
    String.fromEnvironment('FLUTTER_DART_VERSION', defaultValue: '-'),
  ];
  test('compile-time definitions $values', () {
    expect(
      const String.fromEnvironment('FLUTTER_VERSION'),
      Platform.environment['EXPECT_VERSION'],
    );
    expect(Platform.environment['APP_NAME'], 'fuse_fixture');
  });
}
