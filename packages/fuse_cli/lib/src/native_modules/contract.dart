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

/// The names of the classes that [source] declares.
Set<String> declaredClasses(String source) {
  final tokens = _ContractParser(source, '')._tokens;
  return {
    for (final (index, token) in tokens.indexed)
      if (token.text == 'class')
        // A class can have a constant primary constructor.
        tokens[index + 1].text == 'const'
            ? tokens[index + 2].text
            : tokens[index + 1].text,
  };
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
      final text = match[0]!;
      end = text == '/*' ? _commentEnd(match.start) : match.end;
      if (text.startsWith('///')) {
        docs.add(text.trimRight());
      } else if (!text.startsWith('//') && !text.startsWith('/*')) {
        _tokens.add(_Token(text, match.start, match.end, docs));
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

  static final _lexer = RegExp(
    r"""///[^\r\n]*|//[^\r\n]*|/\*|r?'{3}[\s\S]*?'{3}|r?"{3}[\s\S]*?"{3}|r?"(?:\\.|[^"\\\r\n])*"|r?'(?:\\.|[^'\\\r\n])*'|[A-Za-z_$][\w$]*|\d[\w.]*|\S""",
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
