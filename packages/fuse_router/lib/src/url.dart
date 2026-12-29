/// Decoded values retain repeated query keys and segment boundaries.
class Values {
  Values(Map<String, List<String>> values)
    : _data = Map.unmodifiable({
        for (final e in values.entries)
          e.key: List<String>.unmodifiable(e.value),
      });
  final Map<String, List<String>> _data;
  String? operator [](String key) => getAll(key).firstOrNull;
  List<String> getAll(String key) => _data[key] ?? const [];
  Map<String, List<String>> toMap() => _data;
  bool containsKey(String key) => _data.containsKey(key);
}

class Params extends Values {
  Params(Map<String, List<String>> segments, Uri uri)
    : path = Values(segments),
      query = Values(uri.queryParametersAll),
      super({...uri.queryParametersAll, ...segments});
  final Values path, query;
}

bool isGroup(String part) => part.startsWith('(') && part.endsWith(')');
bool isParam(String part) => part.startsWith('[') && part.endsWith(']');
bool isRest(String part) => part.startsWith('[...');
String keyOf(String part) =>
    part.substring(isRest(part) ? 4 : 1, part.length - 1);
List<String> pattern(String file) {
  final parts = file.split('/').where((s) => !isGroup(s)).toList();
  if (parts.lastOrNull == 'index') parts.removeLast();
  return parts;
}

String buildHref(
  String file,
  Map<String, Object> path, [
  Map<String, Object?> query = const {},
]) {
  final segments = <String>[''];
  for (final part in pattern(file)) {
    if (!isParam(part)) {
      segments.add(part);
      continue;
    }
    final value = path[keyOf(part)];
    final values = isRest(part)
        ? value is List<String>
              ? value
              : null
        : value is String
        ? [value]
        : null;
    if (values == null ||
        values.isEmpty ||
        values.any((s) => s.isEmpty || s == '.' || s == '..')) {
      throw ArgumentError.value(value, keyOf(part), 'Invalid path segment');
    }
    segments.addAll(values);
  }
  if (segments.length == 1) segments.add('');
  final pairs = <String>[];
  for (final e in query.entries) {
    final v = e.value;
    if (v == null) continue;
    if (v is! String && v is! List<String>) throw ArgumentError.value(v, e.key);
    for (final item in v is String ? [v] : v as List<String>) {
      pairs.add(
        '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(item)}',
      );
    }
  }
  return Uri(
    pathSegments: segments,
    query: pairs.isEmpty ? null : pairs.join('&'),
  ).toString();
}

class Destination {
  Destination(this.file, this.uri, Map<String, List<String>> segments)
    : params = Params(segments, uri);
  final String file;
  final Uri uri;
  final Params params;
  bool same(Destination other) =>
      other.file == file && other.uri.path == uri.path;
  String update(Map<String, Object?> changes) {
    final path = <String, Object>{};
    final query = <String, Object?>{...uri.queryParametersAll};
    for (final part in pattern(file).where(isParam)) {
      final key = keyOf(part);
      path[key] = isRest(part) ? params.path.getAll(key) : params.path[key]!;
    }
    for (final entry in changes.entries) {
      if (path.containsKey(entry.key)) {
        path[entry.key] =
            entry.value ?? (throw ArgumentError.notNull(entry.key));
      } else {
        query[entry.key] = entry.value;
      }
    }
    final href = buildHref(file, path, query);
    return uri.hasFragment
        ? Uri.parse(href).replace(fragment: uri.fragment).toString()
        : href;
  }
}

class Matcher {
  Matcher(Iterable<String> files) : _files = files.toList()..sort(_compare);
  final List<String> _files;
  late final Set<String> _known = _files.toSet();
  static int _rank(String s) => isRest(s)
      ? 2
      : isParam(s)
      ? 1
      : 0;
  static int _compare(String a, String b) {
    final x = pattern(a), y = pattern(b);
    for (var i = 0; i < x.length && i < y.length; i++) {
      final delta = _rank(x[i]) - _rank(y[i]);
      if (delta != 0) return delta;
    }
    return x.length == y.length ? a.compareTo(b) : x.length.compareTo(y.length);
  }

  Destination? match(Uri input, {String? active, String? exact}) {
    final groups = input.pathSegments.where(isGroup).toList();
    final values = input.pathSegments
        .where((s) => !isGroup(s) && s.isNotEmpty)
        .toList();
    final uri = Uri(
      pathSegments: ['', ...values, if (values.isEmpty) ''],
      query: input.hasQuery ? input.query : null,
      fragment: input.hasFragment ? input.fragment : null,
    );
    Destination? best;
    int affinity = -1;
    if (exact != null && !_known.contains(exact)) return null;
    for (final file in exact == null ? _files : [exact]) {
      final parts = file.split('/');
      final ancestors = parts.where(isGroup).toList();
      if (groups.isNotEmpty && !groups.every(ancestors.contains)) continue;
      final template = pattern(file);
      if (template.length > values.length ||
          template.length < values.length && !template.any(isRest)) {
        continue;
      }
      final data = <String, List<String>>{};
      var ok = true;
      for (int i = 0, j = 0; i < template.length; i++) {
        final p = template[i];
        final count = isRest(p) ? values.length - template.length + 1 : 1;
        if (isParam(p)) {
          data[keyOf(p)] = values.sublist(j, j + count);
        } else if (p != values[j]) {
          ok = false;
          break;
        }
        j += count;
      }
      if (!ok) continue;
      if (best != null) {
        final first = pattern(best.file);
        if (first.length != template.length ||
            first.indexed.any((e) => _rank(e.$2) != _rank(template[e.$1]))) {
          break;
        }
      }
      final current =
          active?.split('/').where(isGroup).toList() ?? const <String>[];
      var score = 0;
      while (score < ancestors.length &&
          score < current.length &&
          current[score] == ancestors[score]) {
        score++;
      }
      if (score > affinity) {
        best = Destination(file, uri, data);
        affinity = score;
      }
    }
    return best;
  }
}
