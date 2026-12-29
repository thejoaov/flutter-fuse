import 'dart:convert';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:crypto/crypto.dart';

part 'src/native_routes.dart';

String _quote(String text) => jsonEncode(text).replaceAll(r'$', r'\$');
bool _group(String p) => p.startsWith('(') && p.endsWith(')');
bool _variable(String p) => p.startsWith('[') && p.endsWith(']');
bool _annotated(AnnotatedNode n, String type) =>
    n.metadata.any((a) => a.name.toSource().split('.').last == type);

/// Expand (one,two) before matching, but keep a single Dart import.
Iterable<String> _expand(String path) sync* {
  final m = RegExp(r'\(([^()/]*,[^()/]*)\)').firstMatch(path);
  if (m == null) {
    yield path;
    return;
  }
  for (final item in m[1]!.split(',')) {
    if (item.trim().isEmpty) throw FormatException('Empty group in $path');
    yield* _expand(path.replaceRange(m.start, m.end, '(${item.trim()})'));
  }
}

String _name(List<String> parts) {
  final words = parts
      .expand((p) => p.split(RegExp('[^a-zA-Z0-9]+')))
      .where((p) => p.isNotEmpty)
      .toList();
  if (words.isEmpty) return 'index';
  final name =
      words.first[0].toLowerCase() +
      words.first.substring(1) +
      words.skip(1).map((w) => w[0].toUpperCase() + w.substring(1)).join();
  return RegExp('^[0-9]').hasMatch(name) || _reserved.contains(name)
      ? 'route${name[0].toUpperCase()}${name.substring(1)}'
      : name;
}

const _reserved = {
  'abstract',
  'as',
  'assert',
  'async',
  'await',
  'break',
  'case',
  'catch',
  'class',
  'const',
  'continue',
  'default',
  'do',
  'else',
  'enum',
  'extends',
  'false',
  'final',
  'finally',
  'for',
  'if',
  'in',
  'is',
  'new',
  'null',
  'rethrow',
  'return',
  'super',
  'switch',
  'this',
  'throw',
  'true',
  'try',
  'var',
  'void',
  'while',
  'with',
  'toString',
  'hashCode',
  'runtimeType',
  'noSuchMethod',
};

class _Page {
  _Page(this.path, this.source, this.alias) {
    _readSegments();
    final parsed = parseString(
      content: source,
      path: path,
      throwIfDiagnostics: false,
    );
    if (parsed.errors.isNotEmpty) {
      throw FormatException('$path: ${parsed.errors.first.message}');
    }
    final classes = parsed.unit.declarations
        .whereType<ClassDeclaration>()
        .where(
          (d) =>
              d.abstractKeyword == null &&
              !d.namePart.typeName.lexeme.startsWith('_') &&
              (_annotated(d, 'Route') ||
                  (d.extendsClause?.superclass.name.lexeme.endsWith('Widget') ??
                      false)),
        )
        .toList();
    final marked = classes.where((c) => _annotated(c, 'Route')).toList();
    if (classes.length != 1 && marked.length != 1) {
      throw FormatException(
        '$path: expected one public widget, found ${classes.length}. Mark exactly one with @fuse.Route().',
      );
    }
    final widget = marked.isEmpty ? classes.single : marked.single;
    name = widget.namePart.typeName.lexeme;
    final members = widget.body.members;
    final fields = <String, String?>{
      for (final d in members.whereType<FieldDeclaration>())
        for (final f in d.fields.variables)
          f.name.lexeme: d.fields.type?.toSource(),
    };
    final constructors = members.whereType<ConstructorDeclaration>();
    final ctor = constructors
        .where((c) => c.name == null || c.name?.lexeme == 'new')
        .firstOrNull;
    if (constructors.isNotEmpty && ctor == null) {
      throw FormatException('$path: $name needs an unnamed constructor');
    }
    _parseConstructor(ctor, fields);
    if (layout) _readLayout(widget, parsed.unit);
  }
  _Page.native(this.path) : source = '', alias = '' {
    _readSegments();
  }
  void _readSegments() {
    for (final part in file.split('/').where(_variable)) {
      final rest = part.startsWith('[...');
      final key = part.substring(rest ? 4 : 1, part.length - 1);
      if (!RegExp(r'^[a-zA-Z][a-zA-Z0-9_]*$').hasMatch(key) ||
          _reserved.contains(key) ||
          segments.containsKey(key)) {
        throw FormatException('$path: invalid or repeated path parameter $key');
      }
      segments[key] = rest;
    }
    if (segments.values.where((value) => value).length > 1) {
      throw FormatException('$path: ambiguous catch-all segments');
    }
  }

  void _parseConstructor(
    ConstructorDeclaration? ctor,
    Map<String, String?> fields,
  ) {
    if (ctor != null) {
      for (final p in ctor.parameters.parameters) {
        final key = p.name?.lexeme;
        if (key == null) continue;
        final query = _annotated(p, 'Query');
        if (!query && !segments.containsKey(key)) {
          if (p.isRequired) {
            throw FormatException(
              '$path: no source for required argument $key',
            );
          }
          continue;
        }
        if (!p.isNamed) {
          throw FormatException('$path: use a named argument for $key');
        }
        if (query && segments.containsKey(key)) {
          throw FormatException('$path: $key is already a path parameter');
        }
        final type = (p.type?.toSource() ?? fields[key] ?? '').replaceAll(
          ' ',
          '',
        );
        final list = type.startsWith('List<');
        final expected = (query ? list : segments[key]!)
            ? 'List<String>'
            : 'String';
        if (type != expected && type != '$expected?') {
          throw FormatException('$path: $key requires $expected, got $type');
        }
        final q = _quote(key);
        if (query) {
          final nullable = type.endsWith('?');
          final fallback = p.defaultClause?.value.toSource();
          if (!nullable && fallback == null) {
            throw FormatException(
              '$path: @Query() $key must be nullable or have a default',
            );
          }
          queries[key] = list;
          final read = list ? 'p.query.getAll($q)' : 'p.query[$q]!';
          if (fallback != null &&
              p.defaultClause!.value is! SimpleStringLiteral &&
              p.defaultClause!.value is! NullLiteral) {
            // Private constants and expressions belong to the screen library.
            // Omit the argument to let its own constructor evaluate the default.
            optional[key] = read;
          } else {
            args.add(
              '$key: p.query.containsKey($q) ? $read : ${fallback ?? "null"}',
            );
          }
        } else {
          args.add('$key: ${list ? "p.path.getAll($q)" : "p.path[$q]!"}');
        }
      }
    }
  }

  void _readLayout(ClassDeclaration widget, CompilationUnit unit) {
    final body = widget.body.toSource();
    if (RegExp(r'\b(NativeTabs|Tabs)\s*\(').hasMatch(body)) {
      kind = 'tabs';
    } else if (RegExp(r'\bDrawer\s*\(').hasMatch(body)) {
      kind = 'drawer';
    } else if (RegExp(r'\bSlot\s*\(').hasMatch(body)) {
      kind = 'slot';
    }
    for (final d
        in unit.declarations.whereType<TopLevelVariableDeclaration>()) {
      for (final v in d.variables.variables) {
        if (v.name.lexeme == 'anchor' && v.initializer is StringLiteral) {
          anchor = (v.initializer! as StringLiteral).stringValue;
        }
      }
    }
  }

  final String path, source, alias;
  late String method;
  late final String name;
  String get file => path.substring('lib/app/'.length, path.length - 5);
  bool get layout => file.split('/').last == '_layout';
  String kind = 'stack';
  String? anchor;
  final segments = <String, bool>{}, queries = <String, bool>{};
  final args = <String>[];
  final optional = <String, String>{};
  String get invocation {
    if (optional.isEmpty) return '$alias.$name(${args.join(', ')})';
    // Keep the output linear when several defaults refer to library constants.
    final named = [
      for (final arg in args) '#$arg',
      for (final e in optional.entries)
        'if (p.query.containsKey(${_quote(e.key)})) #${e.key}: ${e.value}',
    ];
    return 'Function.apply($alias.$name.new, const [], <Symbol, Object?>{${named.join(", ")}}) as $alias.$name';
  }

  String get layoutBuilder => args.isEmpty && optional.isEmpty
      ? '(context) => $invocation'
      : '(context) { final p = fuse.useLocalSearchParams(context); return $invocation; }';
  String helper(Set<String> used) {
    final parts = file.split('/').where((s) => !_group(s)).toList();
    if (parts.lastOrNull == 'index') parts.removeLast();
    final stem = _name(parts.where((s) => !_variable(s)).toList());
    method = stem;
    if (used.contains(method)) method = _name([stem, 'by', ...segments.keys]);
    final base = method;
    for (var i = 2; !used.add(method); i++) {
      method = '$base$i';
    }
    final params = [
      for (final e in segments.entries)
        'required ${e.value ? "List<String>" : "String"} ${e.key}',
      for (final e in queries.entries)
        '${e.value ? "List<String>" : "String"}? ${e.key}',
    ];
    String map(Map<String, bool> keys) =>
        '{${keys.keys.map((k) => "${_quote(k)}: $k").join(", ")}}';
    return '  static String $method(${params.isEmpty ? "" : "{${params.join(", ")}}"}) => fuse.buildHref(${_quote(file)}, ${map(segments)}, ${map(queries)});';
  }
}

/// Components participate in native compilation without becoming routes.
bool isNativeSupportSource(String file) =>
    file.startsWith('lib/app/') &&
    (file.endsWith('.swift') || file.endsWith('.kt')) &&
    file.split('/').contains('_components');

bool isRouteSource(String file) =>
    file.startsWith('lib/app/') &&
    !file.split('/').contains('_components') &&
    !file.endsWith('.native.dart') &&
    !file.endsWith('.freezed.dart') &&
    !file.endsWith('.g.dart') &&
    (file.endsWith('.dart') || file.endsWith('.swift') || file.endsWith('.kt'));

/// Input paths are package-relative and use forward slashes on all platforms.
String generateRoutes(
  Map<String, String> sources, {
  void Function(String)? warning,
  NativeRoutes? native,
  bool hasNativeDependency = true,
}) {
  final output = native ?? NativeRoutes();
  final files = <String, Map<String, String>>{};
  for (final path in sources.keys.toList()..sort()) {
    if (!isRouteSource(path)) {
      if (isNativeSupportSource(path)) {
        if (path.endsWith('.kt')) {
          output._kotlinPackage(path, _mask(sources[path]!));
        } else {
          output.checkTypes(path, sources[path]!);
        }
      }
      continue;
    }
    final stem = path.substring(0, path.lastIndexOf('.'));
    final lang = path.substring(stem.length + 1);
    (files['$stem.dart'] ??= {})[lang] = path;
  }
  final imports = StringBuffer(),
      screens = StringBuffer(),
      layouts = StringBuffer(),
      methods = StringBuffer();
  final seen = <String, String>{}, used = <String>{};
  String? missing;
  bool mixed = false;
  for (final (i, path) in (files.keys.toList()..sort()).indexed) {
    final variants = files[path]!;
    final dart = variants.containsKey('dart');
    final alias = 'r$i';
    final page = dart ? _Page(path, sources[path]!, alias) : _Page.native(path);
    final nativeEntries = <String, _NativeEntry>{};
    final origins = {for (final key in page.queries.keys) key: path};
    for (final lang in ['swift', 'kt']) {
      final file = variants[lang];
      if (file == null) continue;
      mixed = true;
      if (!hasNativeDependency) {
        throw FormatException(
          '$file: add fuse_native with flutter pub add fuse_native, then run fuse native setup or fuse prebuild.',
        );
      }
      if (page.layout) {
        throw FormatException('$file: layouts must use _layout.dart');
      }
      output.checkTypes(file, sources[file]!);
      final entry = _NativeEntry(file, sources[file]!, page, output);
      nativeEntries[lang] = entry;
      for (final arg in entry.queries.entries) {
        final key = arg.key;
        if (page.queries.containsKey(key) && page.queries[key] != arg.value) {
          throw FormatException(
            'Incompatible query $key in ${origins[key]} and $file',
          );
        }
        origins[key] = file;
        page.queries[key] = arg.value;
      }
    }
    String? builder = dart ? '(context, p) => ${page.invocation}' : null;
    String? condition;
    if (nativeEntries.isNotEmpty) {
      final id = 'route/${Uri.encodeComponent(page.file)}';
      final targets = <String>[];
      for (final e in nativeEntries.entries) {
        output.entries[e.key]!.add(e.value.registration(id, output));
        targets.add(
          'native.TargetPlatform.${e.key == "swift" ? "iOS" : "android"}',
        );
      }
      final platforms = 'const {${targets.join(", ")}}';
      final enabled = 'fuse.supportsNativeRoute($platforms)';
      final view =
          '(context, p) => fuse.NativeRoute(view: (props, failed) => native.NativeViewHost(name: ${_quote(id)}, platforms: $platforms, properties: props, onEvent: (_, _) {}, onError: failed))';
      if (builder == null) {
        condition = enabled;
        builder = view;
      } else {
        builder = '$enabled ? ($view) : ($builder)';
      }
    }
    var referenced = false;
    if (page.file == '+not-found') {
      missing = condition == null ? builder : '$condition ? ($builder) : null';
      referenced = true;
    } else {
      for (final file in _expand(page.file)) {
        final parts = file.split('/');
        if (page.layout) {
          final dir = parts.take(parts.length - 1).join('/');
          layouts.writeln(
            '    fuse.Layout(${_quote(dir)}, kind: fuse.LayoutKind.${page.kind}, anchor: ${page.anchor == null ? "null" : _quote(page.anchor!)}, builder: ${page.layoutBuilder}),',
          );
        } else {
          if (parts.last == 'index') parts.removeLast();
          final signature = parts
              .map(
                (p) => !_variable(p)
                    ? p
                    : p.startsWith('[...')
                    ? '[...]'
                    : '[]',
              )
              .join('/');
          final other = seen[signature];
          if (other != null) {
            warning?.call(
              'Ambiguous routes $other and ${variants.values.first}. Using $other.',
            );
            continue;
          }
          seen[signature] = variants.values.first;
          screens.writeln(
            '    ${condition == null ? "" : "if ($condition) "}fuse.Screen(${_quote(file)}, $builder),',
          );
        }
        referenced = true;
      }
      if (referenced && !page.layout) {
        methods.writeln(page.helper(used));
        output._addHelper(page);
      }
    }
    if (referenced && dart) {
      imports.writeln(
        "import ${_quote(Uri(path: path.substring(4)).toString())} as $alias;",
      );
    }
  }
  if (mixed) {
    imports.writeln("import 'package:fuse_native/runtime.dart' as native;");
  }
  return """// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
import 'package:fuse_router/fuse_router.dart' as fuse;
$imports
final routeManifest = fuse.RouteManifest(
  layouts: [
$layouts  ],
  screens: [
$screens  ],
  notFound: ${missing ?? 'null'},
);

fuse.FuseRouter createFuseRouter({String? initialLocation, List<fuse.Guard> guards = const []}) =>
    fuse.FuseRouter(routeManifest, initialLocation: initialLocation, guards: guards);

final fuseRouter = fuse.setPrimaryRouter(createFuseRouter());

abstract final class Routes {
$methods}
// dart format on
""";
}
