import 'package:xml/xml.dart';

Map<String, Object?> decodePlist(String source) {
  final document = XmlDocument.parse(source);
  final value = _decode(document.rootElement.childElements.single);
  if (value is! Map<String, Object?>) {
    throw const FormatException('Expected a top-level plist dictionary.');
  }
  return value;
}

Object? _decode(XmlElement element) {
  if (element.name.local == 'dict') {
    final nodes = element.childElements.toList();
    final result = <String, Object?>{};
    for (var i = 0; i < nodes.length; i += 2) {
      if (nodes[i].name.local != 'key' || i + 1 == nodes.length) {
        throw const FormatException('Invalid plist dictionary.');
      }
      result[nodes[i].innerText] = _decode(nodes[i + 1]);
    }
    return result;
  }
  return switch (element.name.local) {
    'array' => element.childElements.map(_decode).toList(),
    'true' => true,
    'false' => false,
    'integer' => int.parse(element.innerText),
    'real' => double.parse(element.innerText),
    'string' => element.innerText,
    'date' || 'data' => PlistLiteral(element.name.local, element.innerText),
    _ => throw FormatException('Unsupported plist node ${element.name}.'),
  };
}

final class PlistLiteral {
  const PlistLiteral(this.type, this.text);

  final String type;
  final String text;

  String toJson() => text;
}

String encodePlist(Map<String, Object?> values) {
  final builder =
      XmlBuilder()
        ..processing('xml', 'version="1.0" encoding="UTF-8"')
        ..doctype(
          'plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"',
        )
        ..element('plist', attributes: {'version': '1.0'}, nest: () {});
  final document = builder.buildDocument();
  document.rootElement.children.add(_encode(values));
  return '${document.toXmlString(pretty: true, indent: '\t')}\n';
}

XmlElement _encode(Object? value) => switch (value) {
  Map<String, Object?>() => XmlElement.tag(
    'dict',
    children: [
      for (final entry in value.entries) ...[
        _scalar('key', entry.key),
        _encode(entry.value),
      ],
    ],
  ),
  List<Object?>() => XmlElement.tag('array', children: value.map(_encode)),
  bool() => XmlElement.tag(value ? 'true' : 'false'),
  int() => _scalar('integer', '$value'),
  double() => _scalar('real', '$value'),
  String() => _scalar('string', value),
  PlistLiteral() => _scalar(value.type, value.text),
  _ => throw FormatException('Unsupported plist value: $value.'),
};

XmlElement _scalar(String name, String text) =>
    XmlElement.tag(name, children: [XmlText(text)]);
