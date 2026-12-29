part of '../fuse_router_generator.dart';

/// Build input for the two native compilers. No filesystem access here: the
/// build_runner adapter sees exactly the same library as the standalone CLI.
class NativeRoutes {
  final entries = <String, List<String>>{'swift': [], 'kt': []};
  final helpers = <String, List<String>>{'swift': [], 'kt': []};
  final _types = <String, String>{};
  final _swiftAdapters = <String, String>{};
  final _kotlinAdapters = <String, String>{};
  final _kotlinPackages = <String, String>{};

  // Private top-level classes still have a package-qualified JVM name.
  // Share the same decision with the CLI that writes the build copies.
  String _kotlinPackage(String file, String code) {
    final explicit = RegExp(
      r'^\s*package\s+([\w.`]+)',
      multiLine: true,
    ).firstMatch(code)?[1];
    if (explicit != null) return explicit;
    final id = sha256.convert(utf8.encode(file)).toString().substring(0, 24);
    return _kotlinPackages[file] = 'com.fuse.fuse_native.generated.source_$id';
  }

  void checkTypes(String file, String source) {
    if (!file.endsWith('.swift')) return;
    final code = _mask(source);
    for (final m in RegExp(
      r'^\s*(?:(?:public|internal|final|open|indirect|nonisolated)\s+)*(?:struct|class|enum|actor|protocol)\s+(\w+)',
      multiLine: true,
    ).allMatches(code)) {
      if (!_outer(code, m.start) ||
          _privateSwiftDeclaration(code.substring(0, m.start))) {
        continue;
      }
      final name = m[1]!;
      final other = _types[name];
      if (other != null && other != file) {
        throw FormatException(
          'Swift type $name in $other and $file. Use distinct names such as HomeScreen and SearchScreen.',
        );
      }
      _types[name] = file;
    }
  }

  Map<String, Object?> toJson() => {
    'entries': entries,
    'helpers': helpers,
    'swiftAdapters': _swiftAdapters,
    'kotlinAdapters': _kotlinAdapters,
    'kotlinPackages': _kotlinPackages,
  };

  void _addHelper(_Page page) {
    for (final lang in helpers.keys) {
      final ios = lang == 'swift';
      String quote(String s) => ios ? jsonEncode(s) : _quote(s);
      final args = <String>[], pairs = <String>[];
      for (final e in {...page.segments, ...page.queries}.entries) {
        final name = e.key;
        final type = e.value ? (ios ? '[String]' : 'List<String>') : 'String';
        final query = page.queries.containsKey(name);
        args.add(
          '`$name`: $type${query ? (ios ? '? = nil' : '? = null') : ''}',
        );
        pairs.add('${quote(name)}${ios ? ': ' : ' to '}`$name`');
      }
      final values = ios
          ? (pairs.isEmpty ? '[:]' : '[${pairs.join(', ')}]')
          : 'mapOf<String,Any?>(${pairs.join(', ')})';
      final fn = ios ? 'static func' : 'fun';
      final result = ios ? ' -> String { fuseHref' : ' = fuseHref';
      helpers[lang]!.add(
        '    $fn `${page.method}`(${args.join(', ')})$result(${quote(page.file)}, $values)${ios ? ' }' : ''}',
      );
    }
  }
}

// A visibility modifier can be on the preceding line or separated by a
// comment, an attribute or another modifier.
bool _privateSwiftDeclaration(String prefix) => RegExp(
  r'\b(?:private|fileprivate)\s+(?:(?:final|indirect|nonisolated|@\w+(?:\([^)]*\))?)\s+)*$',
).hasMatch(prefix);

// Preserve offsets when ignoring literals and comments in the declaration scan.
String _mask(String source) => source.replaceAllMapped(
  RegExp(r'""".*?"""|"(?:\\.|[^"\\])*"|//[^\n]*|/\*.*?\*/', dotAll: true),
  (m) => m[0]!.replaceAll(RegExp(r'[^\n]'), ' '),
);

bool _outer(String text, int end) {
  int depth = 0;
  for (int i = 0; i < end; i++) {
    if (text[i] == '{') depth++;
    if (text[i] == '}') depth--;
  }
  return depth == 0;
}

int _closing(String code, int start, String left, String right) {
  var depth = 0;
  for (int i = start; i < code.length; i++) {
    if (code[i] == left) depth++;
    if (code[i] == right && --depth == 0) return i;
  }
  throw FormatException('Unclosed $left in native route');
}

Iterable<String> _parameters(String source) sync* {
  final code = _mask(source);
  int depth = 0, start = 0;
  for (int i = 0; i < code.length; i++) {
    if ('(<[{'.contains(code[i])) depth++;
    if (')>]}'.contains(code[i]) && depth > 0) depth--;
    if (code[i] == ',' && depth == 0) {
      yield source.substring(start, i);
      start = i + 1;
    }
  }
  yield source.substring(start);
}

class _NativeEntry {
  _NativeEntry(this.path, this.source, this.page, NativeRoutes output) {
    final code = _mask(source);
    final pattern = ios
        ? RegExp(r'\b(?:struct|class)\s+(\w+)\s*:\s*[^{]*\bView\b[^{]*\{')
        : RegExp(
            r'@(?:androidx\.compose\.runtime\.)?Composable\b(?:\s*@\w+(?:\([^)]*\))?)*\s+(?:(?:private|internal|public|inline)\s+)*fun\s+(\w+)\s*\(',
          );
    final all = pattern.allMatches(code).where((m) {
      if (!_outer(code, m.start)) return false;
      // A preceding file-private constant is not a visibility modifier.
      final prefix = code.substring(0, m.start);
      if (_privateSwiftDeclaration(prefix)) {
        return false;
      }
      return ios || !RegExp(r'\bprivate\b').hasMatch(m[0]!);
    }).toList();
    final marked = all
        .where(
          (m) => RegExp(
            r'//\s*@FuseRoute\s*\n\s*(?:@\w+(?:\([^)]*\))?\s*|(?:public|internal|final)\s+)*$',
          ).hasMatch(source.substring(0, m.start)),
        )
        .toList();
    if (all.isEmpty ||
        marked.length > 1 ||
        all.length > 1 && marked.length != 1) {
      throw FormatException(
        '$path: expected one accessible ${ios ? "SwiftUI View" : "@Composable"}, found [${all.map((m) => m[1]).join(", ")}]. Mark one with // @FuseRoute.',
      );
    }
    final match = marked.isEmpty ? all.single : marked.single;
    name = match[1]!;
    final end = _closing(code, match.end - 1, ios ? '{' : '(', ios ? '}' : ')');
    final body = source.substring(match.end, end);
    final masked = _mask(body);
    if (ios) {
      final fields = RegExp(
        r'(@FuseQuery\s+)?(?:(?:public|internal)\s+)?(?:let|var)\s+(\w+)\s*:\s*(\[\s*String\s*\]|(?:List|Array)<String>|\w+)[ \t]*(\?)?[ \t]*(?:=[ \t]*([^\n;]+))?',
      );
      for (final f in fields.allMatches(masked)) {
        if (!_outer(masked, f.start)) continue;
        final prefix = masked.substring(0, f.start).trimRight();
        if (RegExp(r'(?:@\w+(?:\([^)]*\))?|private|fileprivate)$')
                .hasMatch(prefix) &&
            f[1] == null) {
          continue;
        }
        final raw = body.substring(f.start, f.end).trim();
        _arg(
          f[2]!,
          f[3]!,
          f[4] != null,
          f[1] != null,
          raw.contains('=') ? raw.substring(raw.indexOf('=') + 1).trim() : null,
        );
      }
    } else {
      name = '${output._kotlinPackage(path, code)}.$name';
      for (final arg in _parameters(body)) {
        final f = RegExp(
          r'^\s*(@FuseQuery\s+)?(\w+)\s*:\s*([^=?]+)(\?)?\s*(?:=(.*))?$',
          dotAll: true,
        ).firstMatch(arg);
        if (f == null) continue;
        _arg(f[2]!, f[3]!, f[4] != null, f[1] != null, f[5]?.trim());
      }
    }
  }
  final String path, source;
  final _Page page;
  late String name;
  bool get ios => path.endsWith('.swift');
  final queries = <String, bool>{};
  bool needsLocalScope = false;
  final args = <String>[];

  void _arg(
    String key,
    String raw,
    bool nullable,
    bool query,
    String? defaultValue,
  ) {
    final rest = page.segments[key];
    if (!query && rest == null) return;
    if (query && rest != null) {
      throw FormatException('$path: $key already belongs to the path');
    }
    final type = raw.replaceAll(RegExp(r'\s'), '');
    final list = ios
        ? ['[String]', 'Array<String>'].contains(type)
        : type == 'List<String>';
    if (type != 'String' && !list || rest != null && rest != list) {
      throw FormatException(
        '$path: invalid type $type for $key. Use ${rest == true ? (ios ? "[String]" : "List<String>") : "String"}',
      );
    }
    if (query) {
      if (!nullable && (defaultValue == null || defaultValue.isEmpty)) {
        throw FormatException(
          '$path: @FuseQuery $key must be nullable or have a default',
        );
      }
      queries[key] = list;
      if (defaultValue != null && defaultValue != (ios ? 'nil' : 'null')) {
        needsLocalScope = true;
      }
    }
    final read =
        'route.${query ? "query" : "path"}.${list ? "all" : "first"}("$key")';
    final fallback =
        defaultValue != null && defaultValue != 'null' && defaultValue != 'nil'
        ? ' ${ios ? "??" : "?:"} $defaultValue'
        : nullable
        ? ''
        : ios
        ? '!'
        : '!!';
    args.add(ios ? '$key: $read$fallback' : '`$key` = $read$fallback');
  }

  String registration(String id, NativeRoutes output) {
    var call = '$name(${args.join(", ")})';
    // Evaluate defaults in their own file, where private declarations and
    // local imports are visible.
    if (ios && needsLocalScope) {
      final fn = 'fuseRouteAdapter${output._swiftAdapters.length}';
      output._swiftAdapters[path] =
          '\n@MainActor func $fn(_ route: FuseRouter) -> some View { $call }\n';
      call = '$fn(route)';
    } else if (needsLocalScope) {
      final fn = 'FuseRouteAdapter${output._kotlinAdapters.length}';
      final prefix = name.substring(0, name.lastIndexOf('.') + 1);
      output._kotlinAdapters[path] =
          '\n@androidx.compose.runtime.Composable\ninternal fun $fn(route: com.fuse.fuse_native.generated.FuseRouter) { $call }\n';
      call = '$prefix$fn(route)';
    }
    return ios
        ? '    registerNativeView("$id", with: registrar) { props, _ in FuseRouteContainer(props, registrar.messenger()) { route in $call } }'
        : '        views.registerViewFactory("fuse/$id", ComposeViewFactory("$id", messenger, context) { props, _ -> FuseRouteContainer(props, messenger) { route -> $call } })';
  }
}
