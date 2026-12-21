import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import 'ios_project.dart';
import 'native_providers.dart';
import 'native_settings.dart';
import 'template.dart' show copyNativeTree;

const _densities = {
  'mdpi': 1.0,
  'hdpi': 1.5,
  'xhdpi': 2.0,
  'xxhdpi': 3.0,
  'xxxhdpi': 4.0,
};

Future<img.Image> _image(Directory project, String reference) async {
  final url = Uri.tryParse(reference);
  final Uint8List bytes;
  if (url != null && (url.scheme == 'https' || url.scheme == 'http')) {
    final client =
        HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      bytes = await _readRemoteImage(
        client,
        url,
      ).timeout(const Duration(seconds: 45));
    } finally {
      client.close(force: true);
    }
  } else {
    bytes = await appFile(project, reference).readAsBytes();
  }
  return img.decodeImage(bytes) ??
      (throw FormatException('Unable to decode image: $reference.'));
}

Future<Uint8List> _readRemoteImage(HttpClient client, Uri url) async {
  const maxBytes = 25 * 1024 * 1024;
  final response = await (await client.getUrl(url)).close();
  if (response.statusCode != HttpStatus.ok) {
    throw FormatException(
      'Image download returned HTTP ${response.statusCode}: $url.',
    );
  }
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in response) {
    if (bytes.length + chunk.length > maxBytes) {
      throw FormatException('Remote image exceeds 25 MiB: $url.');
    }
    bytes.add(chunk);
  }
  return bytes.takeBytes();
}

void _write(Directory native, String path, List<int> bytes) {
  final file = nativeFile(native, path, create: true);
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(bytes);
}

void _text(Directory native, String path, String text) =>
    _write(native, path, utf8.encode(text));

void _json(Directory native, String path, Object value) => _text(
  native,
  path,
  '${const JsonEncoder.withIndent('  ').convert(value)}\n',
);

String _color(String? value, [String fallback = '#FFFFFF']) {
  final color = value ?? fallback;
  if (!RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(color)) {
    throw FormatException('Expected a six-digit RGB color: $color.');
  }
  return color;
}

/// Generates standard and adaptive launcher assets.
Future<void> writeAndroidIcons(
  Directory root,
  Directory native,
  FuseConfig config,
) async {
  final icon = config.android.icon ?? config.icon;
  final adaptive = config.android.adaptiveIcon;
  if (icon == null && adaptive.isEmpty) return;
  final foreground = adaptive['foregroundImage'];
  final background = adaptive['backgroundImage'];
  final monochrome = adaptive['monochromeImage'];
  final source = await _image(
    root,
    icon ??
        foreground ??
        (throw const FormatException(
          'adaptiveIcon.foregroundImage or icon is required.',
        )),
  );
  const resources = 'app/src/main/res';
  for (final entry in _densities.entries) {
    final size = (48 * entry.value).round();
    final bitmap = img.copyResizeCropSquare(source, size: size);
    _write(
      native,
      '$resources/mipmap-${entry.key}/ic_launcher.png',
      img.encodePng(bitmap),
    );
    _write(
      native,
      '$resources/mipmap-${entry.key}/ic_launcher_round.png',
      img.encodePng(bitmap),
    );
  }
  if (adaptive.isEmpty) return;
  final backgroundColor = _color(adaptive['backgroundColor']);
  for (final (name, bitmap) in [
    (
      'foreground',
      foreground == null || foreground == icon
          ? source
          : await _image(root, foreground),
    ),
    if (background != null) ('background', await _image(root, background)),
    if (monochrome != null) ('monochrome', await _image(root, monochrome)),
  ]) {
    for (final entry in _densities.entries) {
      final size = (108 * entry.value).round();
      final resized = img.copyResizeCropSquare(bitmap, size: size);
      _write(
        native,
        '$resources/drawable-${entry.key}/fuse_icon_$name.png',
        img.encodePng(resized),
      );
    }
  }
  for (final sdk in [26, if (monochrome != null) 33]) {
    final xml =
        '<adaptive-icon xmlns:android="$androidNamespace">\n'
        '    <background android:drawable="${background == null ? '@color/fuse_icon_background' : '@drawable/fuse_icon_background'}"/>\n'
        '    <foreground android:drawable="@drawable/fuse_icon_foreground"/>\n'
        '${sdk == 33 ? '    <monochrome android:drawable="@drawable/fuse_icon_monochrome"/>\n' : ''}'
        '</adaptive-icon>\n';
    for (final name in ['ic_launcher', 'ic_launcher_round']) {
      _text(native, '$resources/mipmap-anydpi-v$sdk/$name.xml', xml);
    }
  }
  _text(
    native,
    '$resources/values/fuse_icon.xml',
    '<resources><color name="fuse_icon_background">$backgroundColor</color></resources>\n',
  );
}

SplashConfig? _splash(SplashConfig? shared, SplashConfig? platform) {
  if (platform == null) return shared;
  return SplashConfig(
    image: platform.image ?? shared?.image,
    backgroundColor: platform.backgroundColor ?? shared?.backgroundColor,
    imageWidth: platform.imageWidth ?? shared?.imageWidth,
    resizeMode: platform.resizeMode ?? shared?.resizeMode,
    enableFullScreenImageLegacy:
        platform.enableFullScreenImageLegacy ??
        shared?.enableFullScreenImageLegacy,
    tabletImage: platform.tabletImage ?? shared?.tabletImage,
    densityImages: {...?shared?.densityImages, ...platform.densityImages},
    dark: _splash(shared?.dark, platform.dark),
  );
}

img.Image _center(img.Image? source, int size, int width) {
  final image = img.Image(width: size, height: size, numChannels: 4);
  if (source == null) return image;
  final limit = math.min(width, size);
  final scale = limit / math.max(source.width, source.height);
  final resized = img.copyResize(
    source,
    width: math.max(1, (source.width * scale).round()),
    height: math.max(1, (source.height * scale).round()),
  );
  return img.compositeImage(
    image,
    resized,
    dstX: (size - resized.width) ~/ 2,
    dstY: (size - resized.height) ~/ 2,
  );
}

Future<void> writeAndroidSplash(
  Directory root,
  Directory native,
  FuseConfig config,
) async {
  final splash = _splash(config.splash, config.android.splash);
  if (splash == null) return;
  const res = 'app/src/main/res';
  for (final (appearance, variant) in [
    ('', splash),
    if (splash.dark case final dark?) ('-night', dark),
  ]) {
    final background = _color(
      variant.backgroundColor,
      _color(splash.backgroundColor),
    );
    final image = variant.image ?? splash.image;
    final defaultBitmap = image == null ? null : await _image(root, image);
    final width = variant.imageWidth ?? splash.imageWidth ?? 100;
    final mode =
        variant.resizeMode ?? splash.resizeMode ?? SplashResizeMode.contain;
    final hasImage = defaultBitmap != null || variant.densityImages.isNotEmpty;
    for (final entry in _densities.entries) {
      final density = entry.value;
      final override = variant.densityImages[entry.key];
      final bitmap =
          override == null ? defaultBitmap : await _image(root, override);
      final oldWidth = (width * density).round();
      if (hasImage) {
        _write(
          native,
          '$res/drawable$appearance-${entry.key}/fuse_splash.png',
          img.encodePng(
            bitmap == null
                ? img.Image(width: 1, height: 1, numChannels: 4)
                : switch (mode) {
                  SplashResizeMode.native => bitmap,
                  SplashResizeMode.cover => img.copyResizeCropSquare(
                    bitmap,
                    size: oldWidth,
                  ),
                  SplashResizeMode.contain => img.copyResize(
                    bitmap,
                    width: oldWidth,
                  ),
                },
          ),
        );
      }
      final size = (288 * density).round();
      _write(
        native,
        '$res/drawable$appearance-${entry.key}/fuse_splash_v31.png',
        img.encodePng(
          _center(bitmap, size, (math.min(width, 192) * density).round()),
        ),
      );
    }
    final layer =
        '<layer-list xmlns:android="$androidNamespace">\n'
        '  <item android:drawable="@color/fuse_splash_background"/>\n'
        '${!hasImage ? '' : '  <item><bitmap android:gravity="center" android:src="@drawable/fuse_splash"/></item>\n'}'
        '</layer-list>\n';
    for (final qualifier in ['', '-v21']) {
      _text(
        native,
        '$res/drawable$appearance$qualifier/launch_background.xml',
        layer,
      );
    }
    _text(
      native,
      '$res/values$appearance/fuse_splash.xml',
      '<resources><color name="fuse_splash_background">$background</color></resources>\n',
    );

    final v31 = nativeFile(
      native,
      '$res/values$appearance-v31/styles.xml',
      create: true,
    );
    final base = nativeFile(native, '$res/values$appearance/styles.xml');
    XmlElement? findLaunchTheme(XmlDocument document) =>
        document.rootElement
            .findElements('style')
            .where((style) => style.getAttribute('name') == 'LaunchTheme')
            .firstOrNull;
    final existing =
        v31.existsSync() ? XmlDocument.parse(v31.readAsStringSync()) : null;
    final existingTheme = existing == null ? null : findLaunchTheme(existing);
    final common =
        existingTheme == null
            ? XmlDocument.parse(base.readAsStringSync())
            : null;
    final xml =
        existing ??
        XmlDocument([
          XmlElement.tag(
            'resources',
            attributes: common!.rootElement.attributes.map(
              (attribute) => attribute.copy(),
            ),
          ),
        ]);
    final launchTheme =
        existingTheme ??
        findLaunchTheme(common!)?.copy() ??
        (throw const FormatException(
          'Android launch styles require a LaunchTheme.',
        ));
    if (existingTheme == null) xml.rootElement.children.add(launchTheme);
    const properties = {
      'android:windowSplashScreenBackground': '@color/fuse_splash_background',
      'android:windowSplashScreenAnimatedIcon': '@drawable/fuse_splash_v31',
    };
    launchTheme.children.removeWhere(
      (node) =>
          node is XmlElement &&
          properties.containsKey(node.getAttribute('name')),
    );
    for (final entry in properties.entries) {
      final builder = XmlBuilder();
      builder.element(
        'item',
        attributes: {'name': entry.key},
        nest: entry.value,
      );
      launchTheme.children.add(
        builder.buildFragment().childElements.single.copy(),
      );
    }
    _text(
      native,
      '$res/values$appearance-v31/styles.xml',
      '${xml.toXmlString(pretty: true)}\n',
    );
  }
}

/// Writes iOS app icon and launch screen assets.
Future<void> writeIosArtwork(
  Directory root,
  Directory native,
  String appFolder,
  FuseConfig config,
  IosProject project,
) async {
  final catalog = '$appFolder/Assets.xcassets';
  final icons = config.ios.iconAppearances;
  final iconReference = config.ios.icon ?? config.icon;
  if (iconReference != null && p.extension(iconReference) == '.icon') {
    final directory = Directory(p.join(root.path, iconReference));
    final name = p.basenameWithoutExtension(iconReference);
    if (!directory.existsSync()) {
      throw FormatException(
        'iOS Icon Composer directory not found: $iconReference.',
      );
    }
    final relative = '$appFolder/$name.icon';
    final path = nativeFile(native, '$relative/icon.json', create: true).parent;
    await copyNativeTree(directory, path);
    final bitmapSet =
        nativeFile(
          native,
          '$catalog/AppIcon.appiconset/Contents.json',
          create: true,
        ).parent;
    if (bitmapSet.existsSync()) bitmapSet.deleteSync(recursive: true);
    project.addResource(relative, 'folder.iconcomposer.icon');
    for (final settings in project.settings) {
      IosProject.set(settings, 'ASSETCATALOG_COMPILER_APPICON_NAME', name);
    }
  } else if (icons.isNotEmpty || iconReference != null) {
    final iconSet = '$catalog/AppIcon.appiconset';
    final unknown = icons.keys.where(
      (key) => !{'light', 'dark', 'tinted'}.contains(key),
    );
    if (unknown.isNotEmpty) {
      throw FormatException('Unknown iOS icon appearance: ${unknown.first}.');
    }
    final images = <Map<String, Object?>>[];
    for (final (appearance, reference) in [
      (
        '',
        icons['light'] ?? icons['dark'] ?? icons['tinted'] ?? iconReference!,
      ),
      if (icons['dark'] case final image?) ('dark', image),
      if (icons['tinted'] case final image?) ('tinted', image),
    ]) {
      const size = 1024;
      final bitmap = img.copyResizeCropSquare(
        await _image(root, reference),
        size: size,
      );
      final output =
          appearance == 'dark' ? bitmap : img.Image(width: size, height: size);
      if (appearance != 'dark') {
        img.fill(output, color: img.ColorRgb8(255, 255, 255));
        img.compositeImage(output, bitmap);
      }
      final name =
          appearance.isEmpty ? 'FuseIcon.png' : 'FuseIcon-$appearance.png';
      _write(native, '$iconSet/$name', img.encodePng(output));
      images.add({
        'idiom': 'universal',
        'platform': 'ios',
        'size': '1024x1024',
        'filename': name,
        if (appearance.isNotEmpty)
          'appearances': [
            {'appearance': 'luminosity', 'value': appearance},
          ],
      });
    }
    _json(native, '$iconSet/Contents.json', {
      'images': images,
      'info': {'author': 'xcode', 'version': 1},
    });
    for (final settings in project.settings) {
      IosProject.set(settings, 'ASSETCATALOG_COMPILER_APPICON_NAME', 'AppIcon');
    }
  }
  final splash = _splash(config.splash, config.ios.splash);
  if (splash == null) return;
  final storyboard = nativeFile(
    native,
    '$appFolder/Base.lproj/LaunchScreen.storyboard',
  );
  final xml = XmlDocument.parse(storyboard.readAsStringSync());
  final mode = splash.resizeMode ?? SplashResizeMode.contain;
  if (mode == SplashResizeMode.native &&
      (splash.image != null ||
          splash.tabletImage != null ||
          splash.dark?.image != null ||
          splash.dark?.tabletImage != null)) {
    throw const FormatException(
      'The iOS splash supports contain and cover resize modes.',
    );
  }
  final fullscreen = splash.enableFullScreenImageLegacy == true;
  final imageWidth = splash.imageWidth ?? 100;
  final imageEntries = <Map<String, Object?>>[];
  final colorEntries = <Map<String, Object?>>[];
  for (final (appearance, variant) in [
    ('', splash),
    if (splash.dark case final dark?) ('dark', dark),
  ]) {
    final image = variant.image ?? splash.image;
    final bitmap = image == null ? null : await _image(root, image);
    final width = variant.imageWidth ?? splash.imageWidth ?? 100;
    final color = _color(
      variant.backgroundColor,
      _color(splash.backgroundColor),
    );
    final rgb = int.parse(color.substring(1), radix: 16);
    final traits = <String, Object?>{
      'idiom': 'universal',
      if (appearance.isNotEmpty)
        'appearances': [
          {'appearance': 'luminosity', 'value': appearance},
        ],
    };
    colorEntries.add({
      ...traits,
      'color': {
        'color-space': 'srgb',
        'components': {
          'red': '${(rgb >> 16) / 255}',
          'green': '${(rgb >> 8 & 255) / 255}',
          'blue': '${(rgb & 255) / 255}',
          'alpha': '1.0',
        },
      },
    });
    final tablet = variant.tabletImage;
    for (final (idiom, artwork, scales) in [
      ('universal', bitmap, [1, 2, 3]),
      if (tablet != null) ('ipad', await _image(root, tablet), [1, 2]),
    ]) {
      for (final scale in scales) {
        final filename = 'splash-$appearance-$idiom-$scale.png';
        final resized =
            artwork == null
                ? img.Image(width: 1, height: 1, numChannels: 4)
                : fullscreen
                ? artwork
                : img.copyResize(artwork, width: width * scale);
        _write(
          native,
          '$catalog/LaunchImage.imageset/$filename',
          img.encodePng(resized),
        );
        imageEntries.add({
          ...traits,
          'idiom': idiom,
          'filename': filename,
          'scale': '${scale}x',
        });
      }
    }
  }
  _configureIosImageView(xml, mode, imageWidth, fullscreen);
  const info = {'author': 'xcode', 'version': 1};
  _json(native, '$catalog/FuseSplashBackground.colorset/Contents.json', {
    'colors': colorEntries,
    'info': info,
  });
  _json(native, '$catalog/LaunchImage.imageset/Contents.json', {
    'images': imageEntries,
    'info': info,
  });
  final colors = xml
      .findAllElements('color')
      .where((node) => node.getAttribute('key') == 'backgroundColor');
  for (final node in colors) {
    node.attributes.clear();
    node.setAttribute('key', 'backgroundColor');
    node.setAttribute('name', 'FuseSplashBackground');
  }
  final resources = xml.rootElement.getElement('resources')!;
  resources.children.removeWhere(
    (node) =>
        node is XmlElement &&
        node.getAttribute('name') == 'FuseSplashBackground',
  );
  final builder = XmlBuilder();
  builder.element(
    'namedColor',
    attributes: {'name': 'FuseSplashBackground'},
    nest: () {
      builder.element(
        'color',
        attributes: {
          'red': '1',
          'green': '1',
          'blue': '1',
          'alpha': '1',
          'colorSpace': 'custom',
          'customColorSpace': 'sRGB',
        },
      );
    },
  );
  resources.children.add(builder.buildFragment().childElements.single.copy());
  storyboard.writeAsStringSync('${xml.toXmlString(pretty: true)}\n');
}

void _configureIosImageView(
  XmlDocument storyboard,
  SplashResizeMode mode,
  int width,
  bool fullscreen,
) {
  final image =
      storyboard
          .findAllElements('imageView')
          .where((view) => view.getAttribute('image') == 'LaunchImage')
          .firstOrNull;
  if (image == null) {
    throw const FormatException(
      'LaunchScreen.storyboard needs a LaunchImage image view.',
    );
  }
  final id = image.getAttribute('id')!;
  final parent = image.parentElement!.parentElement!;
  final container = parent.getAttribute('id')!;
  image.setAttribute(
    'contentMode',
    mode == SplashResizeMode.cover ? 'scaleAspectFill' : 'scaleAspectFit',
  );
  image.setAttribute('clipsSubviews', 'YES');
  final constraints =
      parent.getElement('constraints') ?? XmlElement.tag('constraints');
  if (constraints.parent == null) parent.children.add(constraints);
  constraints.children.removeWhere(
    (node) =>
        node is XmlElement &&
        node.name.local == 'constraint' &&
        (node.getAttribute('firstItem') == id ||
            node.getAttribute('secondItem') == id),
  );
  final attributes =
      fullscreen
          ? ['top', 'leading', 'bottom', 'trailing']
          : ['centerX', 'centerY', 'width', 'height'];
  for (final attribute in attributes) {
    final fixed = attribute == 'width' || attribute == 'height';
    final builder = XmlBuilder();
    builder.element(
      'constraint',
      attributes: {
        'firstItem': id,
        'firstAttribute': attribute,
        if (fixed) 'constant': '$width',
        if (!fixed) 'secondItem': container,
        if (!fixed) 'secondAttribute': attribute,
        'id': 'fuse-splash-$attribute',
      },
    );
    constraints.children.add(
      builder.buildFragment().childElements.single.copy(),
    );
  }
  final resource =
      storyboard
          .findAllElements('image')
          .where((value) => value.getAttribute('name') == 'LaunchImage')
          .firstOrNull;
  resource?.setAttribute('width', '$width');
  resource?.setAttribute('height', '$width');
}
