import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'renderer.dart';

/// The size a person picked for a widget on the home screen.
enum FuseWidgetSize {
  /// 2 by 2 cells.
  small,

  /// 4 by 2 cells.
  medium,

  /// 4 by 4 cells.
  large,
}

/// Draws the content of a [FuseWidget] for one size.
typedef FuseWidgetBuilder<T> =
    Widget Function(BuildContext context, T data, FuseWidgetSize size);

/// A home screen widget drawn with Flutter.
///
/// The app draws the widget as an image for every size, in light and dark, and
/// the system shows that image. The drawing changes only when the app calls
/// [update], so it never animates by itself and cannot hold controls.
///
/// The `fuse_widgets` plugin finds the widget by [name] in the Fuse config. On
/// a platform where the config has no Flutter source for it, such as the web,
/// [update] and [clear] do nothing.
final class FuseWidget<T> {
  /// Declares a widget. Give it the same [name] as in the Fuse config.
  const FuseWidget({
    required this.name,
    required this.builder,
    this.background = const Color(0xFFFFFFFF),
    this.darkBackground = const Color(0xFF1C1C1E),
    this.padding = const EdgeInsets.all(16),
    this.textDirection = TextDirection.ltr,
    this.url,
    this.semanticLabel,
  });

  /// The name of the widget in the Fuse config.
  final String name;

  /// Draws the widget.
  ///
  /// `MediaQuery` has the size and the brightness to draw for. There is no
  /// theme, localization or other app state above it, so wrap the result in
  /// what your components need. Only the first frame is drawn. Images are
  /// loaded before it.
  final FuseWidgetBuilder<T> builder;

  /// The color behind the drawing in light mode.
  ///
  /// The system paints it, and replaces it when the home screen is tinted. Keep
  /// the background out of [builder], or the tint covers the whole widget.
  final Color background;

  /// The color behind the drawing in dark mode.
  final Color darkBackground;

  /// The space around the drawing.
  final EdgeInsets padding;

  /// The reading direction of the drawing.
  final TextDirection textDirection;

  /// The link a tap opens in the app. A tap opens the app without a link when
  /// this is null.
  final String? url;

  /// Describes the drawing to screen readers, which cannot read the image.
  final String Function(T data)? semanticLabel;

  static const _channel = MethodChannel('fuse_widgets');
  static final _queues = <String, Future<void>>{};
  static final _latest = <String, Object>{};

  /// Draws [data] and shows it on the home screen.
  ///
  /// Use [later] for changes known in advance, such as a new day. The system
  /// switches to each drawing around its time, even with the app closed.
  ///
  /// When calls overlap, only the last one is sure to be drawn.
  Future<void> update(T data, {Map<DateTime, T> later = const {}}) => _enqueue((
    host,
  ) async {
    final entries = [
      (from: DateTime.fromMillisecondsSinceEpoch(0), data: data),
      for (final MapEntry(:key, :value) in later.entries)
        (from: key, data: value),
    ]..sort((a, b) => a.from.compareTo(b.from));
    final version = '${DateTime.now().microsecondsSinceEpoch}';
    final folder = Directory('${host.folder.path}/$version');
    await folder.create(recursive: true);

    final drawn = <Map<String, Object?>>[];
    for (final (index, entry) in entries.indexed) {
      final images = <Map<String, Object?>>[];
      for (final (slot, target) in host.targets.indexed) {
        final files = <String, String>{};
        for (final brightness in Brightness.values) {
          final file = '$version/$index-$slot-${brightness.name}.png';
          final bytes = await renderToPng(
            Padding(
              padding: padding,
              child: Builder(
                builder: (context) => builder(context, entry.data, target.size),
              ),
            ),
            size: target.extent,
            pixelRatio: host.pixelRatio,
            brightness: brightness,
            textDirection: textDirection,
          );
          await File('${host.folder.path}/$file').writeAsBytes(bytes);
          files[brightness.name] = file;
        }
        images.add({
          'size': target.size.name,
          'width': target.extent.width,
          'height': target.extent.height,
          ...files,
        });
      }
      drawn.add({
        'from': entry.from.millisecondsSinceEpoch,
        'label': semanticLabel?.call(entry.data),
        'images': images,
      });
    }

    final manifest = File('${host.folder.path}/manifest.json');
    final previous = await _version(manifest);
    final draft = File('${folder.path}/manifest.json');
    await draft.writeAsString(
      jsonEncode({
        'version': version,
        'url': url,
        'background': {
          'light': background.toARGB32(),
          'dark': darkBackground.toARGB32(),
        },
        'entries': drawn,
      }),
    );
    await draft.rename(manifest.path);
    await _channel.invokeMethod<void>('reload', name);
    // The system may still be reading the drawing it had.
    await _deleteVersions(host.folder, keep: {version, previous});
  });

  /// Removes the drawing, for example when the person signs out.
  ///
  /// The widget goes back to the placeholder of the Fuse config.
  Future<void> clear() => _enqueue((host) async {
    final manifest = File('${host.folder.path}/manifest.json');
    if (await manifest.exists()) await manifest.delete();
    await _deleteVersions(host.folder);
    await _channel.invokeMethod<void>('reload', name);
  });

  /// Runs [work] after the calls before it, unless a newer call arrived.
  Future<void> _enqueue(Future<void> Function(_Host host) work) {
    final ticket = _latest[name] = Object();
    final previous = _queues[name] ?? Future<void>.value();
    final result = previous.then((_) async {
      if (!identical(_latest[name], ticket)) return;
      final host = await _describe();
      if (host != null) await work(host);
    });
    // A failed call must not stop the next one.
    _queues[name] = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<_Host?> _describe() async {
    // Browsers have no home screen widgets.
    if (kIsWeb) return null;
    WidgetsFlutterBinding.ensureInitialized();
    final Map<String, Object?>? host;
    try {
      host = await _channel.invokeMapMethod<String, Object?>('describe', name);
    } on MissingPluginException {
      return null;
    }
    if (host == null) return null;
    return _Host(
      folder: Directory(host['folder']! as String),
      pixelRatio: (host['pixelRatio']! as num).toDouble(),
      targets: [
        for (final target
            in (host['targets']! as List<Object?>)
                .cast<Map<Object?, Object?>>())
          (
            size: FuseWidgetSize.values.byName(target['size']! as String),
            extent: Size(
              (target['width']! as num).toDouble(),
              (target['height']! as num).toDouble(),
            ),
          ),
      ],
    );
  }

  static Future<String?> _version(File manifest) async {
    if (!await manifest.exists()) return null;
    try {
      final json = jsonDecode(await manifest.readAsString());
      return json is Map<String, Object?> ? json['version'] as String? : null;
    } on FormatException {
      return null;
    }
  }

  static Future<void> _deleteVersions(
    Directory folder, {
    Set<String?> keep = const {},
  }) async {
    if (!await folder.exists()) return;
    await for (final entry in folder.list()) {
      final version = entry.uri.pathSegments.lastWhere((part) => part != '');
      if (entry is Directory && !keep.contains(version)) {
        await entry.delete(recursive: true);
      }
    }
  }
}

/// What the platform says about a widget.
final class _Host {
  const _Host({
    required this.folder,
    required this.pixelRatio,
    required this.targets,
  });

  final Directory folder;
  final double pixelRatio;
  final List<({FuseWidgetSize size, Size extent})> targets;
}
