/// Reads the contracts of native modules and views.
///
/// `package:analyzer` would need one version range per Dart SDK that Fuse
/// supports, and would limit the analyzer version of every app. A contract only
/// has signatures, so a small parser is enough.
library;

/// The types a contract can use, with what each language calls them.
enum ContractKind {
  boolean('bool'),
  integer('int'),
  decimal('double'),
  string('String'),
  bytes('Uint8List'),
  list('List'),
  map('Map');

  const ContractKind(this.dart);

  final String dart;
}

final class ContractType {
  const ContractType(this.kind, {this.item, this.nullable = false});

  final ContractKind kind;

  /// The type of list items and map values.
  final ContractType? item;
  final bool nullable;

  ContractType get required => ContractType(kind, item: item);

  String get dart {
    final name = switch (kind) {
      ContractKind.list => 'List<${item!.dart}>',
      ContractKind.map => 'Map<String, ${item!.dart}>',
      _ => kind.dart,
    };
    return nullable ? '$name?' : name;
  }
}

final class ContractParameter {
  const ContractParameter(
    this.name,
    this.type, {
    this.named = false,
    this.optional = false,
    this.defaultValue,
  });

  final String name;
  final ContractType type;
  final bool named;
  final bool optional;

  /// The Dart source of the default value.
  final String? defaultValue;
}

/// A function of a module, or an event of a view.
final class ContractMethod {
  const ContractMethod(
    this.name,
    this.parameters, {
    this.returns,
    this.docs = const [],
  });

  final String name;
  final List<ContractParameter> parameters;

  /// What the future completes with, or null for `void`.
  final ContractType? returns;
  final List<String> docs;
}

final class ContractProperty {
  const ContractProperty(this.name, this.type, {this.docs = const []});

  final String name;
  final ContractType type;
  final List<String> docs;
}

final class NativeContract {
  const NativeContract({
    required this.name,
    required this.isView,
    required this.methods,
    required this.properties,
    required this.docs,
  });

  /// The name without `Spec`, shared by the Dart, Swift and Kotlin sides.
  final String name;
  final bool isView;

  /// The functions of a module or the events of a view.
  final List<ContractMethod> methods;

  /// The properties of a view.
  final List<ContractProperty> properties;
  final List<String> docs;

  String get spec => '${name}Spec';
}

/// Reads every contract in [source]. Errors start with [path] and a line.
List<NativeContract> parseContracts(String source, {required String path}) =>
    _ContractParser(source, path).parse();

/// The names of the top-level classes that [source] declares.
Set<String> declaredClasses(String source) {
  final tokens = _ContractParser(source, '')._tokens;
  final classes = <String>{};
  var braceDepth = 0;
  for (var index = 0; index < tokens.length; index++) {
    final text = tokens[index].text;
    if (text == '{') {
      braceDepth++;
    } else if (text == '}') {
      if (braceDepth > 0) braceDepth--;
    } else if (braceDepth == 0 && text == 'class') {
      // A class can have a constant primary constructor.
      final nameIndex =
          index + 1 < tokens.length && tokens[index + 1].text == 'const'
              ? index + 2
              : index + 1;
      if (nameIndex < tokens.length && tokens[nameIndex].text.isNotEmpty) {
        classes.add(tokens[nameIndex].text);
      }
    }
  }
  return classes;
}

/// Reads a `part` directive or imported library [uri] relative to [base] and
/// returns its content and canonical URI, or null if it cannot be read.
typedef PartResolver =
    ({String content, Uri uri})? Function(String uri, Uri base);

/// The contracts from [contracts] that [source] declares a concrete web
/// implementation for.
///
/// Modules must import the contract library (directly or through re-exports)
/// and declare a concrete class with a callable unnamed constructor that
/// extends, mixes in, or implements [NativeContract.spec] directly or through
/// a local or imported base class. Views must import Flutter widgets (directly
/// or through re-exports) and declare a concrete class whose unnamed
/// constructor matches the named arguments emitted by the generated wrapper.
Set<String> webImplementations(
  String source,
  Iterable<NativeContract> contracts, {
  required bool Function(String uri) isContractImport,
  PartResolver? readPart,
  Uri? sourceUri,
  Uri? contractUri,
}) {
  final list = contracts.toList();
  if (list.isEmpty) return const {};
  final tokens = _ContractParser(source, '')._tokens;
  final libraryCache = <String, _LibraryInfo>{};
  final rootUri = sourceUri ?? Uri.file('/');
  final canonicalContractUri = contractUri?.toString();

  int skipBalanced(List<_Token> list, int start, String open, String close) {
    var depth = 0;
    var index = start;
    while (index < list.length && list[index].text.isNotEmpty) {
      final text = list[index].text;
      if (text == open) {
        depth++;
      } else if (text == close) {
        depth--;
        if (depth == 0) return index + 1;
      }
      index++;
    }
    return index;
  }

  ({String value, int end})? readUri(List<_Token> list, int start) {
    final buffer = StringBuffer();
    var cursor = start;
    while (cursor < list.length) {
      final part = _unquote(list[cursor].text);
      if (part == null) break;
      buffer.write(part);
      cursor++;
    }
    if (cursor == start) return null;
    return (value: buffer.toString(), end: cursor);
  }

  bool isAbstractClass(List<_Token> list, int classIndex) {
    const modifiers = {
      'abstract',
      'base',
      'final',
      'interface',
      'mixin',
      'sealed',
    };
    for (var i = classIndex - 1; i >= 0; i--) {
      final text = list[i].text;
      if (!modifiers.contains(text)) return false;
      if (text == 'abstract' || text == 'sealed') return true;
    }
    return false;
  }

  bool hasRequiredParameter(List<_Token> list, int openParen, int closeParen) {
    String? group;
    var depth = 0;
    var readingDefault = false;
    for (var i = openParen + 1; i < closeParen - 1; i++) {
      final text = list[i].text;
      if (text == '(' ||
          text == '[' ||
          text == '{' ||
          (!readingDefault && text == '<')) {
        if (depth == 0 && group == null && (text == '[' || text == '{')) {
          group = text;
        } else {
          depth++;
        }
      } else if (text == ')' ||
          text == ']' ||
          text == '}' ||
          (!readingDefault && text == '>')) {
        if (depth > 0) {
          depth--;
        } else if (text == ']' || text == '}') {
          return false;
        }
      } else if (depth == 0) {
        if (group == null) return true;
        if (text == ',') {
          readingDefault = false;
        } else if (text == '=') {
          readingDefault = true;
        } else if (group == '{' && !readingDefault && text == 'required') {
          return true;
        }
      }
    }
    return false;
  }

  String? normalizeType(String raw) {
    final clean = raw.replaceAll(' ', '');
    return clean.isEmpty ? null : clean;
  }

  bool isKnownSimpleType(String type) {
    final base = type.endsWith('?') ? type.substring(0, type.length - 1) : type;
    return const {
      'bool',
      'int',
      'double',
      'num',
      'String',
      'Uint8List',
    }.contains(base);
  }

  List<String> splitTopLevelArgs(String inner) {
    final parts = <String>[];
    var depth = 0;
    var start = 0;
    for (var i = 0; i < inner.length; i++) {
      final ch = inner[i];
      if (ch == '<' || ch == '(' || ch == '{' || ch == '[') {
        depth++;
      } else if (ch == '>' || ch == ')' || ch == '}' || ch == ']') {
        if (depth > 0) depth--;
      } else if (ch == ',' && depth == 0) {
        final part = inner.substring(start, i).trim();
        if (part.isNotEmpty) parts.add(part);
        start = i + 1;
      }
    }
    final last = inner.substring(start).trim();
    if (last.isNotEmpty) parts.add(last);
    return parts;
  }

  ({String head, List<String> args})? splitGeneric(String type) {
    final open = type.indexOf('<');
    if (open == -1 || !type.endsWith('>')) return null;
    return (
      head: type.substring(0, open),
      args: splitTopLevelArgs(type.substring(open + 1, type.length - 1)),
    );
  }

  String joinTypeTokens(List<_Token> tokens, int start, int end) =>
      _joinTypeTokens(tokens, start, end);

  String substituteTypeParams(String type, Map<String, String> env) {
    if (env.isEmpty) return type;
    return type.replaceAllMapped(
      RegExp(r'\b[A-Za-z_$][A-Za-z0-9_$]*\b(\s*\??)'),
      (m) {
        if (m.start > 0 && type[m.start - 1] == '.') return m[0]!;
        final full = m[0]!;
        final nullableSuffix = m[1]!;
        final name = full.substring(0, full.length - nullableSuffix.length);
        final replacement = env[name];
        if (replacement == null) return full;
        if (nullableSuffix.contains('?')) {
          if (replacement.endsWith('?') || replacement == 'dynamic') {
            return replacement;
          }
          return '$replacement?';
        }
        return '$replacement$nullableSuffix';
      },
    );
  }

  bool isPropertyAssignable(
    ContractType expected,
    String rawParam, {
    String Function(String)? resolveType,
  }) {
    final effective = resolveType != null ? resolveType(rawParam) : rawParam;
    final param = normalizeType(effective);
    if (param == null || param == 'dynamic' || param == 'Object?') return true;
    final paramNullable = param.endsWith('?');
    if (expected.nullable && !paramNullable) return false;
    if (param == 'Object') return true;
    final paramBase =
        paramNullable ? param.substring(0, param.length - 1) : param;
    if (expected.kind == ContractKind.bytes) {
      if (paramBase == 'List' || paramBase == 'Iterable') return true;
      final generic = splitGeneric(paramBase);
      if (generic != null &&
          (generic.head == 'List' || generic.head == 'Iterable') &&
          generic.args.length == 1) {
        return isPropertyAssignable(
          const ContractType(ContractKind.integer),
          generic.args.first,
          resolveType: resolveType,
        );
      }
      if (paramBase == 'Set' ||
          paramBase == 'Map' ||
          paramBase.startsWith('Set<') ||
          paramBase.startsWith('Map<')) {
        return false;
      }
    }
    if (expected.kind == ContractKind.list ||
        expected.kind == ContractKind.map) {
      final generic = splitGeneric(paramBase);
      if (generic != null) {
        if (expected.kind == ContractKind.list &&
            (generic.head == 'List' || generic.head == 'Iterable') &&
            generic.args.length == 1) {
          return isPropertyAssignable(
            expected.item!,
            generic.args.first,
            resolveType: resolveType,
          );
        }
        if (expected.kind == ContractKind.map &&
            generic.head == 'Map' &&
            generic.args.length == 2) {
          final key = normalizeType(generic.args.first);
          final keyOk =
              key == null ||
              key == 'String' ||
              key == 'Object' ||
              key == 'Object?' ||
              key == 'dynamic';
          if (!keyOk) return false;
          return isPropertyAssignable(
            expected.item!,
            generic.args.last,
            resolveType: resolveType,
          );
        }
        if (expected.kind == ContractKind.list &&
            (generic.head == 'Map' ||
                generic.head == 'Set' ||
                isKnownSimpleType(generic.head))) {
          return false;
        }
        if (expected.kind == ContractKind.map &&
            (generic.head == 'List' ||
                generic.head == 'Iterable' ||
                generic.head == 'Set' ||
                isKnownSimpleType(generic.head))) {
          return false;
        }
      }
      if (paramBase == 'List' ||
          paramBase == 'Iterable' ||
          paramBase == 'Set' ||
          paramBase == 'Map') {
        return expected.kind == ContractKind.list
            ? (paramBase == 'List' || paramBase == 'Iterable')
            : paramBase == 'Map';
      }
      if (isKnownSimpleType(paramBase)) return false;
      return true;
    }
    final expBase = expected.required.dart;
    if (paramBase == 'List' ||
        paramBase == 'Iterable' ||
        paramBase == 'Set' ||
        paramBase == 'Map' ||
        paramBase.startsWith('List<') ||
        paramBase.startsWith('Iterable<') ||
        paramBase.startsWith('Set<') ||
        paramBase.startsWith('Map<')) {
      return false;
    }
    if (!isKnownSimpleType(paramBase)) return true;
    if (expBase == paramBase) return true;
    if (paramBase == 'num' &&
        (expected.kind == ContractKind.integer ||
            expected.kind == ContractKind.decimal)) {
      return true;
    }
    return false;
  }

  bool isCallbackParamAssignable(String rawWidgetParam, ContractType target) {
    final param = normalizeType(rawWidgetParam);
    if (param == null) return true;
    final paramNullable = param.endsWith('?');
    if (paramNullable && !target.nullable) return false;
    final paramBase =
        paramNullable ? param.substring(0, param.length - 1) : param;
    if (paramBase == 'dynamic' || paramBase == 'Object') return false;
    if (target.kind == ContractKind.list || target.kind == ContractKind.map) {
      final generic = splitGeneric(paramBase);
      if (generic != null) {
        if (target.kind == ContractKind.list &&
            generic.head == 'List' &&
            generic.args.length == 1) {
          return isCallbackParamAssignable(generic.args.first, target.item!);
        }
        if (target.kind == ContractKind.map &&
            generic.head == 'Map' &&
            generic.args.length == 2) {
          final key = normalizeType(generic.args.first);
          if (key != 'String') return false;
          return isCallbackParamAssignable(generic.args.last, target.item!);
        }
        if (target.kind == ContractKind.list &&
            (generic.head == 'Map' ||
                generic.head == 'Iterable' ||
                generic.head == 'Set' ||
                isKnownSimpleType(generic.head))) {
          return false;
        }
        if (target.kind == ContractKind.map &&
            (generic.head == 'List' ||
                generic.head == 'Iterable' ||
                generic.head == 'Set' ||
                isKnownSimpleType(generic.head))) {
          return false;
        }
      }
      if (paramBase == 'List' ||
          paramBase == 'Iterable' ||
          paramBase == 'Set' ||
          paramBase == 'Map') {
        return paramBase == (target.kind == ContractKind.list ? 'List' : 'Map');
      }
      // `Uint8List` implements `List<int>`.
      if (target.kind == ContractKind.list && paramBase == 'Uint8List') {
        return target.item!.kind == ContractKind.integer;
      }
      if (isKnownSimpleType(paramBase)) return false;
      return true;
    }
    if (paramBase == 'List' ||
        paramBase == 'Iterable' ||
        paramBase == 'Set' ||
        paramBase == 'Map' ||
        paramBase.startsWith('List<') ||
        paramBase.startsWith('Iterable<') ||
        paramBase.startsWith('Set<') ||
        paramBase.startsWith('Map<')) {
      return false;
    }
    if (!isKnownSimpleType(paramBase)) return true;
    return paramBase == target.required.dart;
  }

  bool isEventAssignable(
    ContractMethod event,
    String rawParam, {
    String Function(String)? resolveType,
  }) {
    final effective = resolveType != null ? resolveType(rawParam) : rawParam;
    final spaced = effective.trim();
    final compact = normalizeType(effective);
    if (compact == null || compact == 'dynamic' || compact == 'Object?') {
      return true;
    }
    // A typedef name (such as `typedef MaybeCb = void Function(int)?;`) may
    // already be nullable inside the alias definition.
    final fnMatch = RegExp(r'\bFunction\b').firstMatch(spaced);
    final isKnownNonNull = compact == 'Object' || compact == 'Function';
    if (fnMatch == null && !isKnownNonNull) return true;
    // The wrapper always forwards a nullable callback (`void Function(...)?`).
    if (!compact.endsWith('?')) return false;
    if (fnMatch == null) return true;
    final returnType = spaced.substring(0, fnMatch.start).replaceAll(' ', '');
    if (returnType.isNotEmpty &&
        returnType != 'void' &&
        returnType != 'Object?' &&
        returnType != 'dynamic') {
      return false;
    }
    final afterFn = spaced.substring(fnMatch.end).trimLeft();
    if (afterFn.startsWith('<')) return false;
    final open = afterFn.indexOf('(');
    final close = afterFn.lastIndexOf(')');
    if (open == -1 || close == -1 || close <= open) return true;
    final paramsBody = afterFn.substring(open + 1, close).trim();
    if (paramsBody.contains('[') || paramsBody.contains('{')) {
      return false;
    }
    final callbackParams =
        paramsBody.isEmpty ? const <String>[] : splitTopLevelArgs(paramsBody);
    if (callbackParams.length != event.parameters.length) return false;
    // Check contravariance: the widget's argument must be assignable to the
    // generated callback's parameter type.
    for (var i = 0; i < event.parameters.length; i++) {
      final tokensOfParam =
          callbackParams[i]
              .trim()
              .split(RegExp(r'\s+'))
              .where((t) => t.isNotEmpty)
              .toList();
      if (tokensOfParam.length >= 2) {
        final last = tokensOfParam.last;
        if (last != '>' && last != '?') tokensOfParam.removeLast();
      }
      final callbackType = tokensOfParam.join();
      if (!isCallbackParamAssignable(callbackType, event.parameters[i].type)) {
        return false;
      }
    }
    return true;
  }

  Map<String, String> fieldTypesOf(_ClassHeader header) {
    final bodyOpen = header.bodyOpen;
    if (bodyOpen == null) return const {};
    final list = header.tokens;
    final bodyEnd = skipBalanced(list, bodyOpen, '{', '}');
    final fields = <String, String>{};
    var i = bodyOpen + 1;
    while (i < bodyEnd - 1) {
      final start = i;
      while (i < bodyEnd - 1 && list[i].text == '@') {
        i++;
        while (i < bodyEnd - 1 &&
            (list[i].text == '.' ||
                (i + 1 < bodyEnd - 1 && list[i + 1].text == '.'))) {
          i++;
        }
        if (i < bodyEnd - 1) i++;
        if (i < bodyEnd - 1 && list[i].text == '<') {
          i = skipBalanced(list, i, '<', '>');
        }
        if (i + 1 < bodyEnd - 1 && list[i].text == '.') i += 2;
        if (i < bodyEnd - 1 && list[i].text == '(') {
          i = skipBalanced(list, i, '(', ')');
        }
      }
      final memberStart = i;
      while (i < bodyEnd - 1 &&
          const {'final', 'late', 'var', 'const'}.contains(list[i].text)) {
        i++;
      }
      if (i > memberStart &&
          i + 1 < bodyEnd - 1 &&
          !const {'static', 'factory'}.contains(list[memberStart].text)) {
        final typeParts = <String>[];
        while (i < bodyEnd - 1) {
          final current = list[i].text;
          if (current == ';' || current == '=' || current == ',') break;
          if (current == '<') {
            final end = skipBalanced(list, i, '<', '>');
            for (var k = i; k < end; k++) {
              typeParts.add(list[k].text);
            }
            i = end;
            continue;
          }
          if (current == '(' && typeParts.contains('Function')) {
            final end = skipBalanced(list, i, '(', ')');
            for (var k = i; k < end; k++) {
              typeParts.add(list[k].text);
            }
            i = end;
            continue;
          }
          if (current == '(' || current == '{' || current == '[') {
            typeParts.clear();
            break;
          }
          typeParts.add(current);
          i++;
        }
        if (typeParts.length >= 2) {
          final fieldName = typeParts.removeLast();
          fields[fieldName] = typeParts.join(' ');
        }
      }
      i = start;
      while (i < bodyEnd - 1) {
        final current = list[i].text;
        if (current == ';') {
          i++;
          break;
        }
        if (current == '(') {
          i = skipBalanced(list, i, '(', ')');
        } else if (current == '{') {
          i = skipBalanced(list, i, '{', '}');
          break;
        } else if (current == '[') {
          i = skipBalanced(list, i, '[', ']');
        } else {
          i++;
        }
      }
    }
    return fields;
  }

  bool matchesViewConstructor(
    List<_Token> list,
    int openParen,
    int closeParen,
    NativeContract contract,
    Map<String, String> fieldTypes,
    Map<String, String> superParamTypes, {
    bool isPrimary = false,
    String Function(String)? resolveEventType,
  }) {
    final properties = {
      for (final property in contract.properties) property.name: property.type,
    };
    final expectedNamed = {
      ...properties.keys,
      for (final event in contract.methods) event.name,
    };
    String? group;
    var depth = 0;
    var isRequired = false;
    var isThisFormal = false;
    var isSuperFormal = false;
    final paramTokens = <String>[];
    var readingDefault = false;
    final named = <String>{};
    final requiredNamed = <String>{};
    final explicitTypes = <String, String>{};
    final thisFieldNames = <String, String>{};
    final superParamNames = <String, String>{};

    void flushParam() {
      if (group == '{' && paramTokens.isNotEmpty) {
        final rawName = paramTokens.removeLast();
        final isFieldFormal = isThisFormal || isSuperFormal;
        final name =
            isFieldFormal && rawName.startsWith('_') && rawName.length > 1
                ? rawName.substring(1)
                : rawName;
        named.add(name);
        if (isRequired) requiredNamed.add(name);
        if (isSuperFormal) {
          superParamNames[name] = name;
        } else if (isThisFormal) {
          thisFieldNames[name] = rawName;
        }
        if (paramTokens.isNotEmpty) {
          explicitTypes[name] = paramTokens.join(' ');
        }
      }
      isRequired = false;
      isThisFormal = false;
      isSuperFormal = false;
      paramTokens.clear();
      readingDefault = false;
    }

    for (var i = openParen + 1; i < closeParen - 1; i++) {
      final text = list[i].text;
      if (text == '(' ||
          text == '[' ||
          text == '{' ||
          (!readingDefault && text == '<')) {
        if (depth == 0 && group == null && (text == '[' || text == '{')) {
          group = text;
        } else if (group == '{' && !readingDefault && text == '<') {
          // Keep generic type arguments (e.g. `List<String>`, `Map<String, int>`).
          final end = skipBalanced(list, i, '<', '>');
          paramTokens.add(
            [for (var k = i; k < end; k++) list[k].text].join(' '),
          );
          i = end - 1;
        } else if (group == '{' &&
            !readingDefault &&
            text == '(' &&
            paramTokens.contains('Function')) {
          // Keep callback parameter types so event signatures can be checked.
          final end = skipBalanced(list, i, '(', ')');
          paramTokens.add(
            [for (var k = i; k < end; k++) list[k].text].join(' '),
          );
          i = end - 1;
        } else {
          depth++;
        }
      } else if (text == ')' ||
          text == ']' ||
          text == '}' ||
          (!readingDefault && text == '>')) {
        if (depth > 0) {
          depth--;
        } else if (text == ']' || text == '}') {
          flushParam();
          break;
        }
      } else if (depth == 0) {
        if (group == null) return false;
        if (group == '{') {
          if (text == ',') {
            flushParam();
          } else if (text == '=') {
            readingDefault = true;
          } else if (!readingDefault) {
            if (text == 'required') {
              isRequired = true;
            } else if (text == 'this') {
              isThisFormal = true;
            } else if (text == 'super') {
              isSuperFormal = true;
            } else if (text == 'final' || text == 'var') {
              // Primary constructors declare private named fields with final/var.
              if (isPrimary) isThisFormal = true;
            } else if (text != '.' && text != 'covariant' && text != '@') {
              paramTokens.add(text);
            }
          }
        }
      }
    }
    flushParam();
    if (!expectedNamed.every(named.contains) ||
        !requiredNamed.every(expectedNamed.contains)) {
      return false;
    }
    String? typeOf(String key) =>
        explicitTypes[key] ??
        (superParamNames[key] != null
            ? superParamTypes[superParamNames[key]!]
            : (thisFieldNames[key] == null
                ? null
                : fieldTypes[thisFieldNames[key]!]));
    for (final entry in properties.entries) {
      final paramType = typeOf(entry.key);
      if (paramType != null &&
          !isPropertyAssignable(
            entry.value,
            paramType,
            resolveType: resolveEventType,
          )) {
        return false;
      }
    }
    for (final event in contract.methods) {
      final paramType = typeOf(event.name);
      if (paramType != null &&
          !isEventAssignable(event, paramType, resolveType: resolveEventType)) {
        return false;
      }
    }
    return true;
  }

  bool hasCallableConstructor(
    _LibraryInfo scopeLibrary,
    _ClassHeader header,
    NativeContract contract,
    Set<String> visiting, {
    required ({
      _LibraryInfo library,
      _ClassHeader? header,
      _SuperRef? alias,
      _FunctionTypedef? fnAlias,
    })?
    Function(String rawUri, Uri base, String symbol, Set<String> visiting)
    findImported,
    required bool Function(
      String rawUri,
      Uri base,
      NativeContract contract,
      String symbol,
      Set<String> visiting,
    )
    isWidgetBase,
    required bool Function(
      String rawUri,
      Uri base,
      String symbol,
      Set<String> visiting,
    )
    isCoreObjectExport,
    required bool Function(String rawUri) isWidgetImport,
    bool generativeOnly = false,
    bool factoryOnly = false,
  }) {
    if (!visiting.add('${scopeLibrary.uri}::${header.name}')) return false;
    final flutterCallbacks = <String, _FunctionTypedef>{
      'VoidCallback': const _FunctionTypedef([], 'void Function()'),
      'ValueChanged': const _FunctionTypedef(['T'], 'void Function(T)'),
      'ValueSetter': const _FunctionTypedef(['T'], 'void Function(T)'),
      'ValueGetter': const _FunctionTypedef(['T'], 'T Function()'),
      'AsyncCallback': const _FunctionTypedef([], 'Future<void> Function()'),
      'AsyncValueGetter': const _FunctionTypedef(['T'], 'Future<T> Function()'),
      'AsyncValueSetter': const _FunctionTypedef([
        'T',
      ], 'Future<void> Function(T)'),
    };
    String expandFnAlias(
      _FunctionTypedef def,
      List<String> args,
      bool outerNullable,
    ) {
      final env = <String, String>{};
      for (var i = 0; i < def.typeParams.length; i++) {
        env[def.typeParams[i]] = i < args.length ? args[i] : 'dynamic';
      }
      final expanded = substituteTypeParams(def.rhs, env);
      if (outerNullable && !expanded.trimRight().endsWith('?')) {
        return '$expanded?';
      }
      return expanded;
    }

    String resolveEventType(
      String rawParam, [
      _LibraryInfo? activeLib,
      Set<String>? seen,
    ]) {
      final lib = activeLib ?? scopeLibrary;
      final trimmed = rawParam.trim();
      if (trimmed.isEmpty || RegExp(r'\bFunction\b').hasMatch(trimmed)) {
        return trimmed;
      }
      final outerNullable = trimmed.endsWith('?');
      final withoutQ =
          outerNullable
              ? trimmed.substring(0, trimmed.length - 1).trimRight()
              : trimmed;
      final open = withoutQ.indexOf('<');
      final headPart =
          open != -1 && withoutQ.endsWith('>')
              ? withoutQ.substring(0, open).trim()
              : withoutQ;
      final typeArgs =
          open != -1 && withoutQ.endsWith('>')
              ? splitTopLevelArgs(
                withoutQ.substring(open + 1, withoutQ.length - 1),
              )
              : const <String>[];
      final dot = headPart.lastIndexOf('.');
      final prefix = dot == -1 ? null : headPart.substring(0, dot).trim();
      final symbol = dot == -1 ? headPart : headPart.substring(dot + 1).trim();
      if (!RegExp(r'^[A-Za-z_$][A-Za-z0-9_$]*$').hasMatch(symbol)) {
        return trimmed;
      }
      final visited = seen ?? <String>{};
      if (!visited.add('${lib.uri}::$headPart::$outerNullable')) {
        return trimmed;
      }
      if (prefix == null && lib.localTypes.contains(symbol)) {
        final localDef = lib.functionTypedefs[symbol];
        if (localDef != null) {
          return resolveEventType(
            expandFnAlias(localDef, typeArgs, outerNullable),
            lib,
            visited,
          );
        }
        return trimmed;
      }
      for (final imp in lib.imports) {
        if (!imp.exposes(symbol, prefix)) continue;
        final imported = findImported(imp.uri, lib.uri, symbol, {});
        if (imported != null) {
          final fnDef = imported.fnAlias;
          if (fnDef != null) {
            return resolveEventType(
              expandFnAlias(fnDef, typeArgs, outerNullable),
              imported.library,
              visited,
            );
          }
          return trimmed;
        }
        if (isWidgetImport(imp.uri) && flutterCallbacks[symbol] != null) {
          return expandFnAlias(
            flutterCallbacks[symbol]!,
            typeArgs,
            outerNullable,
          );
        }
      }
      return trimmed;
    }

    ({_LibraryInfo library, _ClassHeader header, List<String> typeArgs})?
    resolveClassTarget(
      _LibraryInfo startLib,
      _SuperRef startRef,
      List<String> startArgs,
    ) {
      var curLib = startLib;
      var curRef = startRef;
      var curArgs = startArgs;
      final seen = <String>{};
      while (seen.add(
        '${curLib.uri}::${curRef.prefix ?? ''}::${curRef.typeName}::${curArgs.join(',')}',
      )) {
        if (curRef.prefix == null &&
            curLib.localTypes.contains(curRef.typeName)) {
          final alias = curLib.typedefs[curRef.typeName];
          if (alias != null) {
            final env = <String, String>{};
            for (var i = 0; i < alias.typeParams.length; i++) {
              env[alias.typeParams[i]] =
                  i < curArgs.length ? curArgs[i] : 'dynamic';
            }
            curArgs = [
              for (final a in alias.typeArgs) substituteTypeParams(a, env),
            ];
            curRef = alias;
            continue;
          }
          final target =
              curLib.classes
                  .where((item) => item.name == curRef.typeName)
                  .firstOrNull;
          if (target != null) {
            return (library: curLib, header: target, typeArgs: curArgs);
          }
          return null;
        }
        var advanced = false;
        for (final imp in curLib.imports) {
          if (!imp.exposes(curRef.typeName, curRef.prefix)) continue;
          final imported = findImported(
            imp.uri,
            curLib.uri,
            curRef.typeName,
            {},
          );
          if (imported != null) {
            if (imported.alias != null) {
              final alias = imported.alias!;
              final env = <String, String>{};
              for (var i = 0; i < alias.typeParams.length; i++) {
                env[alias.typeParams[i]] =
                    i < curArgs.length ? curArgs[i] : 'dynamic';
              }
              curArgs = [
                for (final a in alias.typeArgs) substituteTypeParams(a, env),
              ];
              curLib = imported.library;
              curRef = alias;
              advanced = true;
              break;
            }
            if (imported.header != null) {
              return (
                library: imported.library,
                header: imported.header!,
                typeArgs: curArgs,
              );
            }
            return null;
          }
        }
        if (!advanced) return null;
      }
      return null;
    }

    String? findSuperCtorName(List<_Token> tokens, int closeParen, int limit) {
      var init = closeParen;
      var inInitializer = false;
      String? prev;
      while (init < limit) {
        final cur = tokens[init].text;
        if (cur == ':') {
          inInitializer = true;
          prev = cur;
          init++;
          continue;
        }
        if (cur == ';' || (!inInitializer && cur == '=')) break;
        if (cur == 'switch' &&
            init + 1 < limit &&
            tokens[init + 1].text == '(') {
          init = skipBalanced(tokens, init + 1, '(', ')');
          if (init < limit && tokens[init].text == '{') {
            init = skipBalanced(tokens, init, '{', '}');
            prev = '}';
            continue;
          }
          prev = ')';
          continue;
        }
        if (cur == '{') {
          if (inInitializer &&
              const {
                '=',
                '>',
                'const',
                '(',
                '[',
                ':',
                ',',
                '?',
                '??',
                '|',
                '||',
                '&',
                '&&',
                '!',
                'else',
                'in',
                '=>',
              }.contains(prev)) {
            init = skipBalanced(tokens, init, '{', '}');
            prev = '}';
            continue;
          }
          break;
        }
        if (cur == 'super' &&
            init + 2 < limit &&
            tokens[init + 1].text == '.' &&
            init + 3 < limit &&
            tokens[init + 3].text == '(') {
          return tokens[init + 2].text;
        }
        if (cur == '(') {
          init = skipBalanced(tokens, init, '(', ')');
          prev = ')';
        } else if (cur == '[') {
          init = skipBalanced(tokens, init, '[', ']');
          prev = ']';
        } else {
          prev = cur;
          init++;
        }
      }
      return null;
    }

    final expectedNamed =
        contract.isView
            ? {
              for (final property in contract.properties) property.name,
              for (final event in contract.methods) event.name,
            }
            : const <String>{};
    if (header.isMixinApp) {
      final base =
          header.supers.where((ref) => ref.clause == 'extends').firstOrNull;
      if (base != null) {
        var currentLib = scopeLibrary;
        var currentRef = base;
        final aliasSeen = <String>{};
        while (aliasSeen.add(
          '${currentLib.uri}::${currentRef.prefix ?? ''}::${currentRef.typeName}',
        )) {
          if (currentRef.prefix == null &&
              currentLib.localTypes.contains(currentRef.typeName)) {
            final alias = currentLib.typedefs[currentRef.typeName];
            if (alias != null) {
              currentRef = alias;
              continue;
            }
            final target =
                currentLib.classes
                    .where((item) => item.name == currentRef.typeName)
                    .firstOrNull;
            if (target != null) {
              // Mixin applications only forward generative constructors.
              return hasCallableConstructor(
                currentLib,
                target,
                contract,
                visiting,
                findImported: findImported,
                isWidgetBase: isWidgetBase,
                isCoreObjectExport: isCoreObjectExport,
                isWidgetImport: isWidgetImport,
                generativeOnly: true,
              );
            }
            return false;
          }
          var advanced = false;
          for (final imp in currentLib.imports) {
            if (imp.uri == 'dart:core') continue;
            if (!imp.exposes(currentRef.typeName, currentRef.prefix)) continue;
            if (contract.isView &&
                (currentRef.typeName == 'StatelessWidget' ||
                    currentRef.typeName == 'StatefulWidget') &&
                isWidgetBase(
                  imp.uri,
                  currentLib.uri,
                  contract,
                  currentRef.typeName,
                  {},
                )) {
              return expectedNamed.isEmpty;
            }
            final imported = findImported(
              imp.uri,
              currentLib.uri,
              currentRef.typeName,
              {},
            );
            if (imported != null) {
              if (imported.alias != null) {
                currentLib = imported.library;
                currentRef = imported.alias!;
                advanced = true;
                break;
              }
              if (imported.header == null) return false;
              return hasCallableConstructor(
                imported.library,
                imported.header!,
                contract,
                visiting,
                findImported: findImported,
                isWidgetBase: isWidgetBase,
                isCoreObjectExport: isCoreObjectExport,
                isWidgetImport: isWidgetImport,
                generativeOnly: true,
              );
            }
            if (currentRef.typeName == 'Object' &&
                isCoreObjectExport(
                  imp.uri,
                  currentLib.uri,
                  currentRef.typeName,
                  {},
                )) {
              return expectedNamed.isEmpty;
            }
          }
          if (advanced) continue;
          if (currentRef.typeName == 'Object') {
            final coreImports = currentLib.imports.where(
              (imp) => imp.uri == 'dart:core',
            );
            final isCoreObject =
                coreImports.isEmpty
                    ? currentRef.prefix == null
                    : coreImports.any(
                      (imp) => imp.exposes('Object', currentRef.prefix),
                    );
            if (isCoreObject) return expectedNamed.isEmpty;
          }
          break;
        }
      }
      // Cannot verify an unresolvable base class without its library.
      return false;
    }
    final list = header.tokens;
    Map<String, String> resolveCtorParamTypes(
      _LibraryInfo lib,
      _ClassHeader current,
      Set<String> seen, {
      String? ctorName,
      List<String> typeArgs = const [],
    }) {
      if (!seen.add(
        '${lib.uri}::${current.name}::${ctorName ?? ''}::${typeArgs.join(',')}',
      )) {
        return const {};
      }
      final typeEnv = <String, String>{};
      for (var i = 0; i < current.typeParams.length; i++) {
        final param = current.typeParams[i];
        typeEnv[param] =
            i < typeArgs.length
                ? typeArgs[i]
                : (current.typeBounds[param] ?? 'dynamic');
      }
      final ownFields = fieldTypesOf(current);
      // Find the matching constructor (unnamed by default, or named).
      int? openParen;
      int? closeParen;
      String? targetSuperCtor;
      var isPrimary = false;
      if (ctorName == null && (current.primaryUnnamed ?? false)) {
        openParen = current.primaryOpen;
        closeParen = current.primaryClose;
        isPrimary = true;
      } else if (current.bodyOpen != null) {
        final cList = current.tokens;
        final bodyEnd = skipBalanced(cList, current.bodyOpen!, '{', '}');
        var k = current.bodyOpen! + 1;
        while (k < bodyEnd - 1) {
          while (k < bodyEnd - 1 && cList[k].text == '@') {
            k++;
            while (k < bodyEnd - 1 &&
                (cList[k].text == '.' ||
                    (k + 1 < bodyEnd - 1 && cList[k + 1].text == '.'))) {
              k++;
            }
            if (k < bodyEnd - 1) k++;
            if (k < bodyEnd - 1 && cList[k].text == '<') {
              k = skipBalanced(cList, k, '<', '>');
            }
            if (k + 1 < bodyEnd - 1 && cList[k].text == '.') k += 2;
            if (k < bodyEnd - 1 && cList[k].text == '(') {
              k = skipBalanced(cList, k, '(', ')');
            }
          }
          while (k < bodyEnd - 1 &&
              const {'const', 'external', 'factory'}.contains(cList[k].text)) {
            k++;
          }
          var matched = false;
          if (k < bodyEnd - 1) {
            final t = cList[k].text;
            if (ctorName == null) {
              if (t == 'new' &&
                  k + 1 < bodyEnd - 1 &&
                  cList[k + 1].text == '(') {
                openParen = k + 1;
                closeParen = skipBalanced(cList, k + 1, '(', ')');
                matched = true;
              } else if (t == current.name) {
                final exNew =
                    k + 3 < bodyEnd - 1 &&
                    cList[k + 1].text == '.' &&
                    cList[k + 2].text == 'new' &&
                    cList[k + 3].text == '(';
                if (exNew ||
                    (k + 1 < bodyEnd - 1 && cList[k + 1].text == '(')) {
                  openParen = exNew ? k + 3 : k + 1;
                  closeParen = skipBalanced(cList, openParen, '(', ')');
                  matched = true;
                }
              }
            } else if ((t == current.name &&
                    k + 3 < bodyEnd - 1 &&
                    cList[k + 1].text == '.' &&
                    cList[k + 2].text == ctorName &&
                    cList[k + 3].text == '(') ||
                (t == 'new' &&
                    k + 2 < bodyEnd - 1 &&
                    cList[k + 1].text == ctorName &&
                    cList[k + 2].text == '(')) {
              openParen = t == 'new' ? k + 2 : k + 3;
              closeParen = skipBalanced(cList, openParen, '(', ')');
              matched = true;
            }
          }
          if (matched && closeParen != null) {
            targetSuperCtor = findSuperCtorName(cList, closeParen, bodyEnd - 1);
            break;
          }
          while (k < bodyEnd - 1) {
            final cur = cList[k].text;
            if (cur == ';') {
              k++;
              break;
            }
            if (cur == '(') {
              k = skipBalanced(cList, k, '(', ')');
            } else if (cur == '{') {
              k = skipBalanced(cList, k, '{', '}');
              break;
            } else if (cur == '[') {
              k = skipBalanced(cList, k, '[', ']');
            } else {
              k++;
            }
          }
        }
      }
      if (openParen == null || closeParen == null) return const {};
      final superTypes = <String, String>{};
      final base =
          current.supers.where((ref) => ref.clause == 'extends').firstOrNull;
      if (base != null) {
        final baseArgs = [
          for (final arg in base.typeArgs) substituteTypeParams(arg, typeEnv),
        ];
        final resolved = resolveClassTarget(lib, base, baseArgs);
        if (resolved != null) {
          superTypes.addAll(
            resolveCtorParamTypes(
              resolved.library,
              resolved.header,
              seen,
              ctorName: targetSuperCtor,
              typeArgs: resolved.typeArgs,
            ),
          );
        }
      }
      final cList = current.tokens;
      String? grp;
      var dep = 0;
      var isThis = false;
      var isSuper = false;
      var inDefault = false;
      final pTokens = <String>[];
      final result = <String, String>{};
      void flush() {
        if (grp == '{' && pTokens.isNotEmpty) {
          final rawName = pTokens.removeLast();
          final name =
              (isThis || isSuper) &&
                      rawName.startsWith('_') &&
                      rawName.length > 1
                  ? rawName.substring(1)
                  : rawName;
          if (pTokens.isNotEmpty) {
            result[name] = substituteTypeParams(pTokens.join(' '), typeEnv);
          } else if (isThis && ownFields[rawName] != null) {
            result[name] = substituteTypeParams(ownFields[rawName]!, typeEnv);
          } else if (isSuper && superTypes[name] != null) {
            result[name] = superTypes[name]!;
          } else if (isPrimary &&
              rawName.startsWith('_') &&
              rawName.length > 1) {
            if (ownFields[rawName] != null) {
              result[name] = substituteTypeParams(ownFields[rawName]!, typeEnv);
            }
          }
        }
        isThis = false;
        isSuper = false;
        inDefault = false;
        pTokens.clear();
      }

      for (var p = openParen + 1; p < closeParen - 1; p++) {
        final t = cList[p].text;
        if (t == '(' || t == '[' || t == '{' || (!inDefault && t == '<')) {
          if (dep == 0 && grp == null && (t == '[' || t == '{')) {
            grp = t;
          } else if (grp == '{' && !inDefault && t == '<') {
            final end = skipBalanced(cList, p, '<', '>');
            pTokens.add(
              [for (var k = p; k < end; k++) cList[k].text].join(' '),
            );
            p = end - 1;
          } else if (grp == '{' &&
              !inDefault &&
              t == '(' &&
              pTokens.contains('Function')) {
            final end = skipBalanced(cList, p, '(', ')');
            pTokens.add(
              [for (var k = p; k < end; k++) cList[k].text].join(' '),
            );
            p = end - 1;
          } else {
            dep++;
          }
        } else if (t == ')' ||
            t == ']' ||
            t == '}' ||
            (!inDefault && t == '>')) {
          if (dep > 0) {
            dep--;
          } else if (t == ']' || t == '}') {
            flush();
            break;
          }
        } else if (dep == 0 && grp == '{') {
          if (t == ',') {
            flush();
          } else if (t == '=') {
            inDefault = true;
          } else if (!inDefault) {
            if (t == 'this') {
              isThis = true;
            } else if (t == 'super') {
              isSuper = true;
            } else if (t != 'required' &&
                t != 'final' &&
                t != 'var' &&
                t != 'covariant' &&
                t != '.' &&
                t != '@') {
              pTokens.add(t);
            }
          }
        }
      }
      flush();
      return result;
    }

    Map<String, String> superParamTypesFor(int closeParen) {
      final targetSuperCtor =
          header.bodyOpen != null
              ? findSuperCtorName(list, closeParen, list.length)
              : null;
      final base =
          header.supers.where((ref) => ref.clause == 'extends').firstOrNull;
      if (base == null) return const {};
      final resolved = resolveClassTarget(scopeLibrary, base, base.typeArgs);
      if (resolved == null) return const {};
      return resolveCtorParamTypes(
        resolved.library,
        resolved.header,
        {},
        ctorName: targetSuperCtor,
        typeArgs: resolved.typeArgs,
      );
    }

    final fieldTypes =
        contract.isView ? fieldTypesOf(header) : const <String, String>{};
    final className = header.name;
    var hasAny = header.primaryUnnamed != null;
    var hasMatching =
        !factoryOnly &&
        (header.primaryUnnamed ?? false) &&
        (contract.isView
            ? matchesViewConstructor(
              list,
              header.primaryOpen!,
              header.primaryClose!,
              contract,
              fieldTypes,
              superParamTypesFor(header.primaryClose!),
              isPrimary: true,
              resolveEventType: resolveEventType,
            )
            : !hasRequiredParameter(
              list,
              header.primaryOpen!,
              header.primaryClose!,
            ));

    final bodyOpen = header.bodyOpen;
    if (bodyOpen != null) {
      final bodyEnd = skipBalanced(list, bodyOpen, '{', '}');
      var i = bodyOpen + 1;
      while (i < bodyEnd - 1) {
        // Skip annotations at the start of a member, including type arguments.
        while (i < bodyEnd - 1 && list[i].text == '@') {
          i++;
          while (i < bodyEnd - 1 &&
              (list[i].text == '.' ||
                  (i + 1 < bodyEnd - 1 && list[i + 1].text == '.'))) {
            i++;
          }
          if (i < bodyEnd - 1) i++;
          if (i < bodyEnd - 1 && list[i].text == '<') {
            i = skipBalanced(list, i, '<', '>');
          }
          // Skip named constructor suffix on annotations (e.g. `@A<int>.foo()`).
          if (i + 1 < bodyEnd - 1 && list[i].text == '.') {
            i += 2;
          }
          if (i < bodyEnd - 1 && list[i].text == '(') {
            i = skipBalanced(list, i, '(', ')');
          }
        }
        // Skip non-keyword constructor modifiers.
        while (i < bodyEnd - 1 &&
            const {'const', 'external'}.contains(list[i].text)) {
          i++;
        }
        var isFactory = false;
        if (i < bodyEnd - 1 && list[i].text == 'factory') {
          isFactory = true;
          i++;
        }
        void checkUnnamed(int openParen) {
          final end = skipBalanced(list, openParen, '(', ')');
          hasAny = true;
          if ((!generativeOnly || !isFactory) && (!factoryOnly || isFactory)) {
            final ok =
                contract.isView
                    ? matchesViewConstructor(
                      list,
                      openParen,
                      end,
                      contract,
                      fieldTypes,
                      superParamTypesFor(end),
                      resolveEventType: resolveEventType,
                    )
                    : !hasRequiredParameter(list, openParen, end);
            if (ok) hasMatching = true;
          }
        }

        if (i < bodyEnd - 1) {
          final member = list[i].text;
          if (member == 'new' || isFactory && member == '(') {
            if (member == '(') {
              // Concise unnamed factory: `factory() => ...;`
              checkUnnamed(i);
            } else if (i + 1 < bodyEnd - 1 && list[i + 1].text == '(') {
              // Concise unnamed constructor: `new();`
              checkUnnamed(i + 1);
            } else if (i + 2 < bodyEnd - 1 && list[i + 2].text == '(') {
              // Concise named constructor: `new named();`
              hasAny = true;
            }
          } else if (member == className) {
            final explicitNew =
                i + 3 < bodyEnd - 1 &&
                list[i + 1].text == '.' &&
                list[i + 2].text == 'new' &&
                list[i + 3].text == '(';
            if (explicitNew ||
                (i + 1 < bodyEnd - 1 && list[i + 1].text == '(')) {
              checkUnnamed(explicitNew ? i + 3 : i + 1);
            } else if (i + 2 < bodyEnd - 1 &&
                list[i + 1].text == '.' &&
                i + 3 < bodyEnd - 1 &&
                list[i + 3].text == '(') {
              hasAny = true;
            }
          } else if (isFactory &&
              i + 1 < bodyEnd - 1 &&
              list[i + 1].text == '(') {
            // Concise named factory: `factory named() => ...;`
            hasAny = true;
          }
        }
        // Advance to the end of this member (`;` or closing `}`).
        while (i < bodyEnd - 1) {
          final current = list[i].text;
          if (current == ';') {
            i++;
            break;
          }
          if (current == '(') {
            i = skipBalanced(list, i, '(', ')');
          } else if (current == '{') {
            i = skipBalanced(list, i, '{', '}');
            break;
          } else if (current == '[') {
            i = skipBalanced(list, i, '[', ']');
          } else {
            i++;
          }
        }
      }
    }
    if (factoryOnly) return hasMatching;
    if (!hasAny) return expectedNamed.isEmpty;
    return hasMatching;
  }

  _Import? parseDirective(List<_Token> fileTokens, int start) {
    final first = readUri(fileTokens, start + 1);
    if (first == null) return null;
    var uri = first.value;
    var cursor = first.end;
    String? prefix;
    var deferred = false;
    var selected = false;
    var ambiguous = false;
    Set<String>? show;
    final hide = <String>{};

    bool? evalCondition(List<String> parts) {
      if (parts.isEmpty) return null;
      final String name;
      final String expected;
      final equalsIndex =
          [
            for (var i = 0; i + 1 < parts.length; i++)
              if (parts[i] == '=' && parts[i + 1] == '=') i,
          ].firstOrNull ??
          -1;
      if (equalsIndex == -1) {
        name = parts.join();
        expected = 'true';
      } else {
        if (equalsIndex + 2 >= parts.length) return null;
        name = parts.sublist(0, equalsIndex).join();
        final value = _unquote(parts[equalsIndex + 2]);
        if (value == null) return null;
        expected = value;
      }
      if (name == 'dart.library.js_interop') return expected == 'true';
      // Absent dart.library.* entries do not equal any literal.
      if (name == 'dart.library.io' || name == 'dart.library.ffi') return false;
      return null;
    }

    while (cursor < fileTokens.length) {
      final current = fileTokens[cursor].text;
      if (current.isEmpty || current == ';') break;
      if (current == 'if') {
        cursor++;
        final condition = <String>[];
        if (cursor < fileTokens.length && fileTokens[cursor].text == '(') {
          final end = skipBalanced(fileTokens, cursor, '(', ')');
          for (var i = cursor + 1; i < end - 1; i++) {
            condition.add(fileTokens[i].text);
          }
          cursor = end;
        }
        String? branchUri;
        final branch = readUri(fileTokens, cursor);
        if (branch != null) {
          branchUri = branch.value;
          cursor = branch.end;
        }
        if (!selected && !ambiguous) {
          final matches = evalCondition(condition);
          if (matches == null) {
            ambiguous = true;
          } else if (matches && branchUri != null) {
            uri = branchUri;
            selected = true;
          }
        }
      } else if (current == 'deferred') {
        deferred = true;
        cursor++;
      } else if (current == 'as') {
        cursor++;
        if (cursor < fileTokens.length && fileTokens[cursor].text.isNotEmpty) {
          prefix = fileTokens[cursor].text;
          cursor++;
        }
      } else if (current == 'show' || current == 'hide') {
        final isShow = current == 'show';
        final names = <String>{};
        cursor++;
        while (cursor < fileTokens.length) {
          final item = fileTokens[cursor].text;
          if (item.isEmpty || item == ';' || item == 'show' || item == 'hide') {
            break;
          }
          if (item != ',') names.add(item);
          cursor++;
        }
        if (isShow) {
          show = show == null ? names : show.intersection(names);
        } else {
          hide.addAll(names);
        }
      } else {
        cursor++;
      }
    }
    if (deferred || ambiguous) return null;
    return _Import(uri, prefix: prefix, show: show, hide: hide);
  }

  bool isWidgetUri(String uri) =>
      uri == 'package:flutter/widgets.dart' ||
      uri == 'package:flutter/material.dart' ||
      uri == 'package:flutter/cupertino.dart' ||
      uri == 'package:material_ui/material_ui.dart' ||
      uri == 'package:cupertino_ui/cupertino_ui.dart';

  _LibraryInfo parseLibrary(List<_Token> rootTokens, Uri libraryUri) {
    final imports = <_Import>[];
    final exports = <_Import>[];
    final classes = <_ClassHeader>[];
    final typedefs = <String, _SuperRef>{};
    final functionTypedefs = <String, _FunctionTypedef>{};
    final localTypes = <String>{};
    final seenParts = <String>{};

    void scanTokens(
      List<_Token> fileTokens,
      Uri fileUri, {
      required bool isPart,
    }) {
      var braceDepth = 0;
      for (var index = 0; index < fileTokens.length; index++) {
        final text = fileTokens[index].text;
        if (text == '{') {
          braceDepth++;
          continue;
        }
        if (text == '}') {
          if (braceDepth > 0) braceDepth--;
          continue;
        }
        if (braceDepth != 0) continue;
        if (!isPart && (text == 'import' || text == 'export')) {
          final parsed = parseDirective(fileTokens, index);
          if (parsed != null) {
            if (text == 'import') {
              imports.add(parsed);
            } else {
              exports.add(parsed);
            }
          }
          continue;
        }
        if (text == 'part' &&
            index + 1 < fileTokens.length &&
            fileTokens[index + 1].text != 'of') {
          final partUri = readUri(fileTokens, index + 1);
          if (partUri != null && readPart != null) {
            final resolved = readPart(partUri.value, fileUri);
            if (resolved != null && seenParts.add(resolved.uri.toString())) {
              scanTokens(
                _ContractParser(resolved.content, '')._tokens,
                resolved.uri,
                isPart: true,
              );
            }
            index = partUri.end - 1;
          }
          continue;
        }
        if (text == 'typedef') {
          if (index + 1 < fileTokens.length &&
              fileTokens[index + 1].text.isNotEmpty) {
            // Check whether this is legacy syntax (`typedef R Name<T>(...);`)
            // or modern alias syntax (`typedef Name<T> = ...;`).
            var probe = index + 1;
            var pDepth = 0;
            String? stopTok;
            while (probe < fileTokens.length) {
              final tok = fileTokens[probe].text;
              if (tok.isEmpty || tok == ';') {
                stopTok = tok;
                break;
              }
              if (pDepth == 0 && (tok == '=' || tok == '(')) {
                stopTok = tok;
                break;
              }
              if (tok == '<' || tok == '(' || tok == '[' || tok == '{') {
                pDepth++;
              } else if (tok == '>' || tok == ')' || tok == ']' || tok == '}') {
                if (pDepth > 0) pDepth--;
              }
              probe++;
            }
            if (stopTok == '(') {
              // Legacy function typedef: `typedef [ReturnType] Name[<T>](params);`
              var nameIdx = probe - 1;
              var typeParams = const <String>[];
              if (nameIdx > index && fileTokens[nameIdx].text == '>') {
                var depth = 0;
                var lt = nameIdx;
                while (lt > index) {
                  final tok = fileTokens[lt].text;
                  if (tok == '>') depth++;
                  if (tok == '<') {
                    depth--;
                    if (depth == 0) break;
                  }
                  lt--;
                }
                if (lt > index) {
                  typeParams =
                      _parseTypeParams(fileTokens, lt + 1, nameIdx).names;
                  nameIdx = lt - 1;
                }
              }
              if (nameIdx > index && fileTokens[nameIdx].text.isNotEmpty) {
                final aliasName = fileTokens[nameIdx].text;
                localTypes.add(aliasName);
                final returnType =
                    nameIdx > index + 1
                        ? _joinTypeTokens(fileTokens, index + 1, nameIdx)
                        : 'dynamic';
                final paramsEnd = skipBalanced(fileTokens, probe, '(', ')');
                final params = _joinTypeTokens(
                  fileTokens,
                  probe + 1,
                  paramsEnd - 1,
                );
                functionTypedefs[aliasName] = _FunctionTypedef(
                  typeParams,
                  '$returnType Function($params)',
                );
              }
              continue;
            }
            final aliasName = fileTokens[index + 1].text;
            localTypes.add(aliasName);
            var cursor = index + 2;
            var typeParams = const <String>[];
            if (cursor < fileTokens.length && fileTokens[cursor].text == '<') {
              final end = skipBalanced(fileTokens, cursor, '<', '>');
              typeParams =
                  _parseTypeParams(fileTokens, cursor + 1, end - 1).names;
              cursor = end;
            }
            if (cursor < fileTokens.length && fileTokens[cursor].text == '=') {
              cursor++;
              final rhsStart = cursor;
              var rhsEnd = rhsStart;
              var depth = 0;
              while (rhsEnd < fileTokens.length) {
                final tok = fileTokens[rhsEnd].text;
                if (tok.isEmpty) break;
                if (tok == ';' && depth == 0) break;
                if (tok == '<' || tok == '(' || tok == '[' || tok == '{') {
                  depth++;
                } else if (tok == '>' ||
                    tok == ')' ||
                    tok == ']' ||
                    tok == '}') {
                  if (depth > 0) depth--;
                }
                rhsEnd++;
              }
              if (rhsEnd < fileTokens.length &&
                  fileTokens[rhsEnd].text == ';' &&
                  rhsEnd > rhsStart) {
                final rhs = joinTypeTokens(fileTokens, rhsStart, rhsEnd);
                functionTypedefs[aliasName] = _FunctionTypedef(typeParams, rhs);
              }
              if (cursor < fileTokens.length &&
                  fileTokens[cursor].text.isNotEmpty &&
                  fileTokens[cursor].text != 'Function' &&
                  fileTokens[cursor].text != '(') {
                String? qualifier;
                var targetName = fileTokens[cursor].text;
                if (cursor + 2 < fileTokens.length &&
                    fileTokens[cursor + 1].text == '.') {
                  qualifier = targetName;
                  cursor += 2;
                  targetName = fileTokens[cursor].text;
                }
                cursor++;
                var typeArgs = const <String>[];
                if (cursor < fileTokens.length &&
                    fileTokens[cursor].text == '<') {
                  final end = skipBalanced(fileTokens, cursor, '<', '>');
                  typeArgs = splitTopLevelArgs(
                    joinTypeTokens(fileTokens, cursor + 1, end - 1),
                  );
                  cursor = end;
                }
                if (cursor < fileTokens.length &&
                    fileTokens[cursor].text == ';') {
                  typedefs[aliasName] = _SuperRef(
                    'extends',
                    qualifier,
                    targetName,
                    typeArgs,
                    typeParams,
                  );
                }
              }
            }
          }
          continue;
        }
        final isOrdinaryMixin =
            text == 'mixin' &&
            index + 1 < fileTokens.length &&
            fileTokens[index + 1].text != 'class';
        if (_recordLocalType(fileTokens, index, localTypes) &&
            text != 'class' &&
            !isOrdinaryMixin) {
          continue;
        }
        if (text != 'class' && !isOrdinaryMixin) continue;
        final isAbstract =
            isOrdinaryMixin || isAbstractClass(fileTokens, index);
        // A class can have a constant primary constructor.
        var cursor =
            index + 1 < fileTokens.length &&
                    fileTokens[index + 1].text == 'const'
                ? index + 2
                : index + 1;
        if (cursor >= fileTokens.length) break;
        final name = fileTokens[cursor].text;
        if (name.isEmpty) continue;
        localTypes.add(name);
        cursor++;

        final supers = <_SuperRef>[];
        var typeParams = const <String>[];
        var typeBounds = const <String, String>{};
        String? clause;
        var expectType = false;
        var isMixinApp = false;
        bool? primaryUnnamed;
        int? primaryOpen;
        int? primaryClose;
        int? bodyOpen;
        while (cursor < fileTokens.length) {
          final current = fileTokens[cursor].text;
          if (current.isEmpty || current == '{' || current == ';') {
            if (current == '{') bodyOpen = cursor;
            break;
          }
          if (current == '.' &&
              clause == null &&
              cursor + 1 < fileTokens.length &&
              fileTokens[cursor + 1].text.isNotEmpty) {
            primaryUnnamed = fileTokens[cursor + 1].text == 'new';
            cursor += 2;
          } else if (current == '(') {
            final end = skipBalanced(fileTokens, cursor, '(', ')');
            if (clause == null) {
              primaryUnnamed ??= true;
              if (primaryUnnamed) {
                primaryOpen = cursor;
                primaryClose = end;
              }
            }
            cursor = end;
          } else if (current == '<') {
            final end = skipBalanced(fileTokens, cursor, '<', '>');
            if (clause == null && typeParams.isEmpty) {
              final parsed = _parseTypeParams(fileTokens, cursor + 1, end - 1);
              typeParams = parsed.names;
              typeBounds = parsed.bounds;
            }
            cursor = end;
          } else if (current == '[') {
            cursor = skipBalanced(fileTokens, cursor, '[', ']');
          } else if (current == 'extends' ||
              current == 'with' ||
              current == 'implements' ||
              (isOrdinaryMixin && current == 'on')) {
            clause = current;
            expectType = true;
            cursor++;
          } else if (current == '=') {
            clause = 'extends';
            expectType = true;
            isMixinApp = true;
            cursor++;
          } else if (current == ',') {
            expectType = true;
            cursor++;
          } else if (expectType && clause != null) {
            String? qualifier;
            var typeName = current;
            if (cursor + 2 < fileTokens.length &&
                fileTokens[cursor + 1].text == '.') {
              qualifier = current;
              cursor += 2;
              typeName = fileTokens[cursor].text;
              while (cursor + 2 < fileTokens.length &&
                  fileTokens[cursor + 1].text == '.') {
                cursor += 2;
                typeName = fileTokens[cursor].text;
              }
            }
            var typeArgs = const <String>[];
            if (cursor + 1 < fileTokens.length &&
                fileTokens[cursor + 1].text == '<') {
              final end = skipBalanced(fileTokens, cursor + 1, '<', '>');
              typeArgs = splitTopLevelArgs(
                joinTypeTokens(fileTokens, cursor + 2, end - 1),
              );
              cursor = end - 1;
            }
            supers.add(_SuperRef(clause, qualifier, typeName, typeArgs));
            expectType = false;
            cursor++;
          } else {
            cursor++;
          }
        }
        classes.add(
          _ClassHeader(
            name,
            tokens: fileTokens,
            isAbstract: isAbstract,
            supers: supers,
            typeParams: typeParams,
            typeBounds: typeBounds,
            bodyOpen: bodyOpen,
            isMixinApp: isMixinApp,
            primaryUnnamed: primaryUnnamed,
            primaryOpen: primaryOpen,
            primaryClose: primaryClose,
          ),
        );
        // Step back one so the loop processes the closing token (`{` or `;`).
        index = cursor - 1;
      }
    }

    scanTokens(rootTokens, libraryUri, isPart: false);
    return _LibraryInfo(
      uri: libraryUri,
      imports: imports,
      exports: exports,
      classes: classes,
      typedefs: typedefs,
      functionTypedefs: functionTypedefs,
      localTypes: localTypes,
    );
  }

  _LibraryInfo? loadLibrary(String rawUri, Uri base) {
    if (readPart == null || isWidgetUri(rawUri)) return null;
    final resolved = readPart(rawUri, base);
    if (resolved == null) return null;
    final key = resolved.uri.toString();
    return libraryCache.putIfAbsent(
      key,
      () => parseLibrary(
        _ContractParser(resolved.content, '')._tokens,
        resolved.uri,
      ),
    );
  }

  bool isMatchingWidgetOrContract(
    String rawUri,
    Uri base,
    NativeContract contract,
    String symbol,
    Set<String> visiting,
  ) {
    if (contract.isView) {
      if (isWidgetUri(rawUri) &&
          (symbol == 'StatelessWidget' || symbol == 'StatefulWidget')) {
        return true;
      }
    } else if (symbol == contract.spec) {
      if (base == rootUri && isContractImport(rawUri)) return true;
      if (readPart != null && canonicalContractUri != null) {
        final resolved = readPart(rawUri, base);
        if (resolved != null &&
            resolved.uri.toString() == canonicalContractUri) {
          return true;
        }
      }
    }
    final lib = loadLibrary(rawUri, base);
    if (lib == null || !visiting.add('${lib.uri}#$symbol')) return false;
    // A library's own declaration shadows any re-export of the same name.
    if (lib.localTypes.contains(symbol)) return false;
    for (final exp in lib.exports) {
      if (!exp.exposes(symbol, null)) continue;
      if (isMatchingWidgetOrContract(
        exp.uri,
        lib.uri,
        contract,
        symbol,
        visiting,
      )) {
        return true;
      }
    }
    return false;
  }

  ({
    _LibraryInfo library,
    _ClassHeader? header,
    _SuperRef? alias,
    _FunctionTypedef? fnAlias,
  })?
  findExportedType(
    String rawUri,
    Uri base,
    String symbol,
    Set<String> visiting,
  ) {
    final lib = loadLibrary(rawUri, base);
    if (lib == null || !visiting.add('${lib.uri}#$symbol')) return null;
    for (final header in lib.classes) {
      if (header.name == symbol) {
        return (library: lib, header: header, alias: null, fnAlias: null);
      }
    }
    final alias = lib.typedefs[symbol];
    final fnAlias = lib.functionTypedefs[symbol];
    if (alias != null || fnAlias != null) {
      return (library: lib, header: null, alias: alias, fnAlias: fnAlias);
    }
    if (lib.localTypes.contains(symbol)) return null;
    for (final exp in lib.exports) {
      if (!exp.exposes(symbol, null)) continue;
      final found = findExportedType(exp.uri, lib.uri, symbol, visiting);
      if (found != null) return found;
    }
    return null;
  }

  bool classMatchesContract(
    _LibraryInfo lib,
    _ClassHeader header,
    NativeContract contract,
    Set<String> visiting,
  ) {
    if (!visiting.add('${lib.uri}::${header.name}')) return false;
    bool superMatches(
      _LibraryInfo scope,
      _SuperRef ref,
      Set<String> aliasVisiting,
    ) {
      if (!aliasVisiting.add(
        '${scope.uri}::${ref.prefix ?? ''}::${ref.typeName}',
      )) {
        return false;
      }
      if (ref.prefix == null && scope.localTypes.contains(ref.typeName)) {
        final alias = scope.typedefs[ref.typeName];
        if (alias != null) {
          return superMatches(scope, alias, aliasVisiting);
        }
        final localSuper =
            scope.classes
                .where((item) => item.name == ref.typeName)
                .firstOrNull;
        return localSuper != null &&
            classMatchesContract(scope, localSuper, contract, visiting);
      }
      for (final imp in scope.imports) {
        if (!imp.exposes(ref.typeName, ref.prefix)) continue;
        if (isMatchingWidgetOrContract(
          imp.uri,
          scope.uri,
          contract,
          ref.typeName,
          {},
        )) {
          return true;
        }
        final imported = findExportedType(imp.uri, scope.uri, ref.typeName, {});
        if (imported != null) {
          if (imported.alias != null) {
            if (superMatches(
              imported.library,
              imported.alias!,
              aliasVisiting,
            )) {
              return true;
            }
          } else if (classMatchesContract(
            imported.library,
            imported.header!,
            contract,
            visiting,
          )) {
            return true;
          }
        }
      }
      return false;
    }

    for (final ref in header.supers) {
      if (contract.isView && ref.clause != 'extends') continue;
      if (superMatches(lib, ref, {})) return true;
    }
    return false;
  }

  bool isCoreObjectExport(
    String rawUri,
    Uri base,
    String symbol,
    Set<String> visiting,
  ) {
    if (symbol == 'Object' && rawUri == 'dart:core') return true;
    final lib = loadLibrary(rawUri, base);
    if (lib == null || !visiting.add('${lib.uri}#$symbol')) return false;
    if (lib.localTypes.contains(symbol)) return false;
    for (final exp in lib.exports) {
      if (!exp.exposes(symbol, null)) continue;
      if (isCoreObjectExport(exp.uri, lib.uri, symbol, visiting)) return true;
    }
    return false;
  }

  final rootLibrary = parseLibrary(tokens, rootUri);
  libraryCache[rootUri.toString()] = rootLibrary;

  final found = <String>{};
  for (final contract in list) {
    if (rootLibrary.classes.any(
      (header) =>
          header.name == contract.name &&
          classMatchesContract(rootLibrary, header, contract, {}) &&
          hasCallableConstructor(
            rootLibrary,
            header,
            contract,
            {},
            findImported: findExportedType,
            isWidgetBase: isMatchingWidgetOrContract,
            isCoreObjectExport: isCoreObjectExport,
            isWidgetImport: isWidgetUri,
            factoryOnly: header.isAbstract,
          ),
    )) {
      found.add(contract.name);
    }
  }
  return found;
}

bool _recordLocalType(List<_Token> tokens, int index, Set<String> localTypes) {
  final text = tokens[index].text;
  if (text == 'enum' || text == 'typedef') {
    if (index + 1 < tokens.length && tokens[index + 1].text.isNotEmpty) {
      localTypes.add(tokens[index + 1].text);
    }
    return true;
  }
  if (text == 'mixin' &&
      index + 1 < tokens.length &&
      tokens[index + 1].text != 'class' &&
      tokens[index + 1].text.isNotEmpty) {
    localTypes.add(tokens[index + 1].text);
    return true;
  }
  if (text == 'extension' &&
      index + 2 < tokens.length &&
      tokens[index + 1].text == 'type') {
    final nameIndex = tokens[index + 2].text == 'const' ? index + 3 : index + 2;
    if (nameIndex < tokens.length && tokens[nameIndex].text.isNotEmpty) {
      localTypes.add(tokens[nameIndex].text);
    }
    return true;
  }
  if (text == 'class') {
    final nameIndex =
        index + 1 < tokens.length && tokens[index + 1].text == 'const'
            ? index + 2
            : index + 1;
    if (nameIndex < tokens.length && tokens[nameIndex].text.isNotEmpty) {
      localTypes.add(tokens[nameIndex].text);
    }
    return true;
  }
  return false;
}

String? _unquote(String token) {
  final raw = token.startsWith('r');
  final body = raw ? token.substring(1) : token;
  for (final delimiter in const ["'''", '"""', "'", '"']) {
    if (body.length >= delimiter.length * 2 &&
        body.startsWith(delimiter) &&
        body.endsWith(delimiter)) {
      final inner = body.substring(
        delimiter.length,
        body.length - delimiter.length,
      );
      return raw ? inner : _unescapeDartString(inner);
    }
  }
  return null;
}

String _unescapeDartString(String value) {
  if (!value.contains(r'\')) return value;
  final buffer = StringBuffer();
  for (var i = 0; i < value.length; i++) {
    final char = value[i];
    if (char != r'\' || i + 1 >= value.length) {
      buffer.write(char);
      continue;
    }
    final next = value[++i];
    switch (next) {
      case 'n':
        buffer.write('\n');
      case 'r':
        buffer.write('\r');
      case 't':
        buffer.write('\t');
      case 'b':
        buffer.write('\b');
      case 'f':
        buffer.write('\f');
      case 'v':
        buffer.write('\v');
      case 'x' when i + 2 < value.length:
        final code = int.tryParse(value.substring(i + 1, i + 3), radix: 16);
        if (code != null) {
          buffer.writeCharCode(code);
          i += 2;
        } else {
          buffer.write(next);
        }
      case 'u' when i + 1 < value.length && value[i + 1] == '{':
        final close = value.indexOf('}', i + 2);
        final code =
            close == -1
                ? null
                : int.tryParse(value.substring(i + 2, close), radix: 16);
        if (code != null) {
          buffer.writeCharCode(code);
          i = close;
        } else {
          buffer.write(next);
        }
      case 'u' when i + 4 < value.length:
        final code = int.tryParse(value.substring(i + 1, i + 5), radix: 16);
        if (code != null) {
          buffer.writeCharCode(code);
          i += 4;
        } else {
          buffer.write(next);
        }
      default:
        buffer.write(next);
    }
  }
  return buffer.toString();
}

final class _Import {
  const _Import(
    this.uri, {
    required this.prefix,
    required this.show,
    required this.hide,
  });

  final String uri;
  final String? prefix;
  final Set<String>? show;
  final Set<String> hide;

  bool exposes(String name, String? qualifier) {
    if (qualifier != prefix) return false;
    if (show != null && !show!.contains(name)) return false;
    return !hide.contains(name);
  }
}

String _joinTypeTokens(List<_Token> tokens, int start, int end) {
  final out = StringBuffer();
  String? prev;
  for (var i = start; i < end; i++) {
    final t = tokens[i].text;
    if (prev != null &&
        !const {',', '>', '?', '.', ')', ']'}.contains(t) &&
        !const {'<', '.', '(', '['}.contains(prev)) {
      out.write(' ');
    }
    out.write(t);
    prev = t;
  }
  return out.toString();
}

({List<String> names, Map<String, String> bounds}) _parseTypeParams(
  List<_Token> tokens,
  int start,
  int end,
) {
  final names = <String>[];
  final bounds = <String, String>{};
  var depth = 0;
  var takeNext = true;
  String? currentName;
  int? boundStart;
  void flushBound(int boundEnd) {
    if (currentName != null && boundStart != null && boundEnd > boundStart!) {
      bounds[currentName!] = _joinTypeTokens(tokens, boundStart!, boundEnd);
    }
    currentName = null;
    boundStart = null;
  }

  for (var i = start; i < end; i++) {
    final t = tokens[i].text;
    if (t == '<' || t == '(' || t == '[' || t == '{') {
      depth++;
    } else if (t == '>' || t == ')' || t == ']' || t == '}') {
      if (depth > 0) depth--;
    } else if (depth == 0) {
      if (t == ',') {
        flushBound(i);
        takeNext = true;
      } else if (takeNext &&
          t.isNotEmpty &&
          RegExp(r'^[A-Za-z_$][A-Za-z0-9_$]*$').hasMatch(t)) {
        names.add(t);
        currentName = t;
        takeNext = false;
      } else if (currentName != null && boundStart == null && t == 'extends') {
        boundStart = i + 1;
      }
    }
  }
  flushBound(end);
  return (names: names, bounds: bounds);
}

final class _FunctionTypedef {
  const _FunctionTypedef(this.typeParams, this.rhs);

  final List<String> typeParams;
  final String rhs;
}

final class _SuperRef {
  const _SuperRef(
    this.clause,
    this.prefix,
    this.typeName, [
    this.typeArgs = const [],
    this.typeParams = const [],
  ]);

  final String clause;
  final String? prefix;
  final String typeName;
  final List<String> typeArgs;
  final List<String> typeParams;
}

final class _LibraryInfo {
  const _LibraryInfo({
    required this.uri,
    required this.imports,
    required this.exports,
    required this.classes,
    required this.typedefs,
    required this.functionTypedefs,
    required this.localTypes,
  });

  final Uri uri;
  final List<_Import> imports;
  final List<_Import> exports;
  final List<_ClassHeader> classes;
  final Map<String, _SuperRef> typedefs;
  final Map<String, _FunctionTypedef> functionTypedefs;
  final Set<String> localTypes;
}

final class _ClassHeader {
  const _ClassHeader(
    this.name, {
    required this.tokens,
    required this.isAbstract,
    required this.supers,
    required this.typeParams,
    this.typeBounds = const {},
    required this.bodyOpen,
    required this.isMixinApp,
    required this.primaryUnnamed,
    required this.primaryOpen,
    required this.primaryClose,
  });

  final String name;
  final List<_Token> tokens;
  final bool isAbstract;
  final List<_SuperRef> supers;
  final List<String> typeParams;
  final Map<String, String> typeBounds;
  final int? bodyOpen;
  final bool isMixinApp;
  final bool? primaryUnnamed;
  final int? primaryOpen;
  final int? primaryClose;
}

final class _Token {
  const _Token(this.text, this.start, this.end, this.docs);

  final String text;
  final int start;
  final int end;

  /// The `///` lines right before the token.
  final List<String> docs;
}

final class _ContractParser {
  _ContractParser(this.source, this.path) {
    var docs = <String>[];
    var end = 0;
    while (true) {
      final match = _lexer.allMatches(source, end).firstOrNull;
      if (match == null) break;
      final raw = match[0]!;
      final isString = _isStringStart(match.start);
      end = switch (raw) {
        '/*' => _commentEnd(match.start),
        _ when isString => _stringEnd(match.start),
        _ => match.end,
      };
      final text = source.substring(match.start, end);
      if (text.startsWith('///')) {
        docs.add(text.trimRight());
      } else if (!text.startsWith('//') && !text.startsWith('/*')) {
        _tokens.add(_Token(text, match.start, end, docs));
        docs = [];
      }
    }
    _tokens.add(_Token('', source.length, source.length, const []));
  }

  final String source;
  final String path;
  final _tokens = <_Token>[];
  var _index = 0;

  /// Where the block comment at [start] ends. Comments can be nested.
  int _commentEnd(int start) {
    var depth = 0;
    for (final match in RegExp(r'/\*|\*/').allMatches(source, start)) {
      depth += match[0] == '/*' ? 1 : -1;
      if (depth == 0) return match.end;
    }
    return source.length;
  }

  bool _isStringStart(int index) {
    final char = source[index];
    if (char == "'" || char == '"') return true;
    return char == 'r' &&
        index + 1 < source.length &&
        (source[index + 1] == "'" || source[index + 1] == '"');
  }

  /// Where the string literal at [start] ends, including any `${...}` inside.
  int _stringEnd(int start) {
    final raw = source[start] == 'r';
    var index = raw ? start + 1 : start;
    final quote = source[index];
    final triple =
        index + 2 < source.length &&
        source[index + 1] == quote &&
        source[index + 2] == quote;
    final delimiter = triple ? quote * 3 : quote;
    index += delimiter.length;
    while (index < source.length) {
      if (source.startsWith(delimiter, index)) return index + delimiter.length;
      if (!raw && source[index] == r'\') {
        index += 2;
      } else if (!raw && source.startsWith(r'${', index)) {
        index = _interpolationEnd(index + 2);
      } else {
        index++;
      }
    }
    return source.length;
  }

  /// Where `${...}` ends, starting right after `${`.
  int _interpolationEnd(int start) {
    var index = start;
    var depth = 0;
    while (index < source.length) {
      final char = source[index];
      if (source.startsWith('/*', index)) {
        index = _commentEnd(index);
      } else if (source.startsWith('//', index)) {
        var lineEnd = index + 2;
        while (lineEnd < source.length &&
            source[lineEnd] != '\n' &&
            source[lineEnd] != '\r') {
          lineEnd++;
        }
        index = lineEnd;
      } else if (_isStringStart(index)) {
        index = _stringEnd(index);
      } else if (char == '{') {
        depth++;
        index++;
      } else if (char == '}') {
        if (depth == 0) return index + 1;
        depth--;
        index++;
      } else {
        index++;
      }
    }
    return source.length;
  }

  static final _lexer = RegExp(
    r"""///[^\r\n]*|//[^\r\n]*|/\*|r?'{3}|r?"{3}|r?'|r?"|[A-Za-z_$][\w$]*|\d[\w.]*|\S""",
  );
  static final _identifier = RegExp(r'^[A-Za-z_$][\w$]*$');

  _Token get _token => _tokens[_index];
  String get _text => _token.text;
  String get _next =>
      _index + 1 < _tokens.length ? _tokens[_index + 1].text : '';

  Never _fail(String message, [_Token? token]) {
    final start = (token ?? _token).start;
    final line = '\n'.allMatches(source.substring(0, start)).length + 1;
    throw FormatException('$path:$line: $message');
  }

  bool _take(String text) {
    if (_text != text) return false;
    _index++;
    return true;
  }

  void _expect(String text, String where) {
    if (!_take(text)) _fail('Expected "$text" $where, found "$_text".');
  }

  String _name(String what) {
    final text = _text;
    if (!_identifier.hasMatch(text)) _fail('Expected $what, found "$text".');
    _index++;
    return text;
  }

  /// Refuses names that Swift or Kotlin cannot have.
  void _checkName(String name, _Token token) {
    if (name.startsWith('_')) _fail('$name cannot be private.', token);
    if (name.contains(r'$')) _fail('$name cannot have a dollar sign.', token);
  }

  /// Skips `(…)` when the current token opens it.
  void _skipArguments() {
    if (_text != '(') return;
    var depth = 0;
    do {
      if (_text == '(') depth++;
      if (_text == ')') depth--;
      if (_text.isEmpty) _fail('Unbalanced parentheses.');
      _index++;
    } while (depth > 0);
  }

  List<NativeContract> parse() {
    final contracts = <NativeContract>[];
    while (_text.isNotEmpty) {
      final docs = _token.docs;
      if (_text != '@') {
        _index++;
        continue;
      }
      final view = _annotation();
      if (view != null) contracts.add(_contract(view, docs));
    }
    if (contracts.isEmpty) {
      throw FormatException(
        '$path: Found no contract. Add a class with @NativeModule() or @NativeView().',
      );
    }
    return contracts;
  }

  /// Reads one annotation. Returns whether it marks a view, or null when it is
  /// about something else.
  bool? _annotation() {
    _index++;
    var name = _name('an annotation');
    while (_take('.')) {
      name = _name('an annotation');
    }
    _skipArguments();
    return switch (name) {
      'NativeModule' => false,
      'NativeView' => true,
      _ => null,
    };
  }

  NativeContract _contract(bool isView, List<String> docs) {
    while (_text == '@') {
      if (_annotation() != null) {
        _fail('A contract is a module or a view, not both.');
      }
    }
    if (docs.isEmpty) docs = _token.docs;
    final start = _token;
    if (!_take('abstract')) _fail('A contract must be an abstract class.');
    _take('interface');
    _take('base');
    if (!_take('class')) _fail('A contract must be an abstract class.', start);
    final token = _token;
    final spec = _name('a class name');
    if (!RegExp(r'^[A-Z][A-Za-z0-9]*Spec$').hasMatch(spec)) {
      _fail(
        'Name the contract like BatterySpec, with letters and digits and '
        'ending in Spec. Found "$spec".',
        token,
      );
    }
    if (_text != '{') {
      _fail('$spec cannot have type parameters or a superclass.');
    }
    _index++;

    final methods = <ContractMethod>[];
    final properties = <ContractProperty>[];
    final names = <String>{};
    while (!_take('}')) {
      if (_text.isEmpty) _fail('$spec has no closing brace.');
      final memberDocs = _token.docs;
      while (_text == '@') {
        _annotation();
      }
      final member = _token;
      final String name;
      if (_text == spec || _text == 'const' || _text == 'factory') {
        _fail('Remove the constructor of $spec. Fuse creates the object.');
      }
      if (const {'static', 'final', 'late', 'var', 'set'}.contains(_text)) {
        _fail(
          isView
              ? '$spec can only have getters and void methods.'
              : '$spec can only have methods that return a Future.',
        );
      }
      if (isView) {
        if (_take('void')) {
          name = _name('an event name');
          methods.add(ContractMethod(name, _parameters(), docs: memberDocs));
        } else {
          final type = _type();
          if (!_take('get')) {
            _fail(
              'Properties are getters, such as "String get url;", and events '
              'return void.',
              member,
            );
          }
          name = _name('a property name');
          properties.add(ContractProperty(name, type, docs: memberDocs));
        }
      } else {
        if (_text != 'Future' || _next != '<') {
          _fail('Functions of a module return a Future, such as Future<int>.');
        }
        _index += 2;
        final returns = _take('void') ? null : _type();
        _expect('>', 'after the type of the Future');
        if (_text == 'get') {
          _fail('Use a method, such as "Future<int> level();".', member);
        }
        name = _name('a function name');
        methods.add(
          ContractMethod(
            name,
            _parameters(),
            returns: returns,
            docs: memberDocs,
          ),
        );
      }
      if (_text == '{' || _text == '=' || _text == 'async') {
        _fail('$name cannot have a body. Write it in Swift and Kotlin.');
      }
      _expect(';', 'after $name');
      _checkName(name, member);
      if (!names.add(name)) _fail('$spec has two members named $name.', member);
      if (isView && _widgetMembers.contains(name)) {
        _fail('Rename $name. Flutter widgets already have it.', member);
      }
    }
    if (!isView && methods.isEmpty) _fail('$spec has no functions.', token);
    return NativeContract(
      name: spec.substring(0, spec.length - 4),
      isView: isView,
      methods: methods,
      properties: properties,
      docs: docs,
    );
  }

  static const _widgetMembers = {
    'key',
    'build',
    'createElement',
    'debugFillProperties',
    'hashCode',
    'runtimeType',
    'toString',
    'toStringDeep',
    'toStringShallow',
    'toStringShort',
    'toDiagnosticsNode',
    'debugDescribeChildren',
    'noSuchMethod',
  };

  List<ContractParameter> _parameters() {
    _expect('(', 'before the parameters');
    final parameters = <ContractParameter>[];
    String? close;
    while (!_take(')')) {
      if (close == null && (_text == '{' || _text == '[')) {
        close = _text == '{' ? '}' : ']';
        _index++;
      }
      final required = close == '}' && _take('required');
      final start = _token;
      final type = _type();
      final name = _name('a parameter name');
      _checkName(name, start);
      String? defaultValue;
      if (_take('=')) defaultValue = _defaultValue();
      final optional = close != null && !required;
      if (optional && defaultValue == null && !type.nullable) {
        _fail('$name needs a default value, required or a nullable type.');
      }
      parameters.add(
        ContractParameter(
          name,
          type,
          named: close == '}',
          optional: optional,
          defaultValue: defaultValue,
        ),
      );
      final comma = _take(',');
      if (close != null && _take(close)) {
        _expect(')', 'after the parameters');
        break;
      }
      if (!comma && _text != ')') {
        _fail('Expected "," or ")" after $name, found "$_text".');
      }
    }
    return parameters;
  }

  String _defaultValue() {
    final start = _token.start;
    var end = start;
    var depth = 0;
    while (_text.isNotEmpty) {
      if (depth == 0 && const {',', '}', ']'}.contains(_text)) break;
      if (const {'(', '[', '{'}.contains(_text)) depth++;
      if (const {')', ']', '}'}.contains(_text)) depth--;
      end = _token.end;
      _index++;
    }
    return source.substring(start, end);
  }

  ContractType _type() {
    final token = _token;
    final name = _name('a type');
    ContractType? item;
    final kind =
        ContractKind.values.where((kind) => kind.dart == name).firstOrNull;
    if (kind == null) {
      _fail(
        '$name is not supported. Use bool, int, double, String, Uint8List, '
        'List or Map<String, …>.',
        token,
      );
    }
    if (kind == ContractKind.list) {
      _expect('<', 'after List');
      item = _type();
      _expect('>', 'after the item type');
    } else if (kind == ContractKind.map) {
      _expect('<', 'after Map');
      if (!_take('String')) _fail('The keys of a Map must be String.');
      _expect(',', 'after the key type');
      item = _type();
      _expect('>', 'after the value type');
    }
    return ContractType(kind, item: item, nullable: _take('?'));
  }
}
