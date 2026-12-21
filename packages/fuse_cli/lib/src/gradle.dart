/// Locates a directly nested named Gradle DSL block, ignoring comments and
/// quoted strings. Offsets refer to the interior of the block.
({int start, int end})? gradleBlock(
  String source,
  String name, {
  int start = 0,
  int? end,
}) {
  final limit = end ?? source.length;
  var depth = 0;
  int? blockStart;
  final previous = <String>[];
  for (final token in _gradleTokens.allMatches(source, start)) {
    if (token.start >= limit) break;
    final value = token[0]!;
    if (value.startsWith('//') || value.startsWith('/*')) continue;
    if (value == '{') {
      final named =
          previous.length == 4 &&
          const {
            'getByName',
            'named',
            'create',
            'register',
          }.contains(previous[0]) &&
          previous[1] == '(' &&
          (previous[2] == '"$name"' || previous[2] == "'$name'") &&
          previous[3] == ')';
      if (depth == 0 && (previous.lastOrNull == name || named)) {
        blockStart = token.end;
      }
      depth++;
    } else if (value == '}') {
      depth--;
      if (depth == 0 && blockStart != null) {
        return (start: blockStart, end: token.start);
      }
    }
    previous.add(value);
    if (previous.length > 4) previous.removeAt(0);
  }
  return null;
}

final _gradleTokens = RegExp(
  r"""/\*[\s\S]*?\*/|//[^\r\n]*|'{3}[\s\S]*?'{3}|"{3}[\s\S]*?"{3}|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|[a-zA-Z_]\w*|\S""",
);

String rewriteGradleProperties(
  String source,
  ({int start, int end}) block,
  Map<String, String> properties, {
  bool insertMissing = false,
  Map<String, String> aliases = const {},
}) {
  var result = source;
  var depth = 0;
  final edits = <({int start, int end, String value})>[];
  final edited = <String>{};
  final tokens =
      _gradleTokens
          .allMatches(source, block.start)
          .takeWhile((token) => token.start < block.end)
          .where((token) => !_isComment(token[0]!))
          .toList();
  for (var index = 0; index < tokens.length; index++) {
    final token = tokens[index];
    final name = token[0]!;
    if (name == '{') {
      depth++;
    } else if (name == '}') {
      depth--;
    }
    final key = aliases[name] ?? name;
    final value = properties[key];
    if (depth != 0 || value == null || edited.contains(key)) continue;
    final previous = index == 0 ? null : tokens[index - 1];
    if (previous != null &&
        previous[0] != ';' &&
        previous[0] != '}' &&
        !source.substring(previous.end, token.start).contains('\n')) {
      continue;
    }
    final assignment = _gradleAssignment.matchAsPrefix(source, token.end);
    if (assignment == null &&
        !(insertMissing && source.startsWith('(', token.end))) {
      continue;
    }
    final valueStart = assignment?.end ?? token.end;
    final first = tokens.indexWhere(
      (candidate) => candidate.start >= valueStart,
      index + 1,
    );
    if (first == -1 ||
        source.substring(valueStart, tokens[first].start).trim().isNotEmpty) {
      throw FormatException('Unsupported Gradle assignment for $name.');
    }
    final last = _expressionEnd(tokens, first, source, name);
    final replaceAssignment = assignment == null || name != key;
    edits.add((
      start: replaceAssignment ? token.start : tokens[first].start,
      end: tokens[last].end,
      value: replaceAssignment ? '$key = $value' : value,
    ));
    edited.add(key);
    index = last;
  }
  if (insertMissing) {
    final missing = [
      for (final entry in properties.entries)
        if (!edited.contains(entry.key))
          '        ${entry.key} = ${entry.value}',
    ];
    if (missing.isNotEmpty) {
      result = result.replaceRange(
        block.end,
        block.end,
        '\n${missing.join('\n')}\n',
      );
    }
  }
  for (final edit in edits.reversed) {
    result = result.replaceRange(edit.start, edit.end, edit.value);
  }
  return result;
}

bool _isComment(String token) =>
    token.startsWith('//') || token.startsWith('/*');

final _gradleAssignment = RegExp(r'(?:[ \t]*=[ \t\r\n]*|[ \t]+)');

int _expressionEnd(
  List<RegExpMatch> tokens,
  int first,
  String source,
  String name,
) {
  const open = {'(': ')', '[': ']', '{': '}'};
  const continuation = {
    '.',
    '?',
    ':',
    '+',
    '-',
    '*',
    '/',
    '%',
    '|',
    '&',
    '=',
    '!',
  };
  final expected = <String>[];
  var index = first;
  for (; index < tokens.length; index++) {
    final token = tokens[index];
    final current = token[0]!;
    if (index > first && expected.isEmpty) {
      final prior = tokens[index - 1];
      if (current == ';' || current == ',') break;
      if (source.substring(prior.end, token.start).contains('\n') &&
          !continuation.contains(current) &&
          !continuation.contains(prior[0])) {
        break;
      }
    }
    if (open[current] case final closing?) {
      expected.add(closing);
    } else if (open.containsValue(current)) {
      if (expected.isEmpty || expected.removeLast() != current) {
        throw FormatException('Unbalanced Gradle expression for $name.');
      }
    }
  }
  if (expected.isNotEmpty || index == first) {
    throw FormatException('Incomplete Gradle expression for $name.');
  }
  return index - 1;
}
