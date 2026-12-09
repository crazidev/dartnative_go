/// Minimal Apple XML plist encoder/decoder using `package:xml`.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:xml/xml.dart';

/// Encodes a Dart Map/List/primitive into an Apple XML plist string.
String encodePlist(Object value) {
  final builder = XmlBuilder();
  builder.processing('xml', 'version="1.0" encoding="UTF-8"');
  builder.element(
    'plist',
    attributes: {'version': '1.0'},
    nest: () => _writeValue(builder, value),
  );
  return builder.buildDocument().toXmlString(pretty: true);
}

void _writeValue(XmlBuilder b, Object? value) {
  if (value is Map) {
    b.element(
      'dict',
      nest: () {
        for (final entry in value.entries) {
          b.element('key', nest: '${entry.key}');
          _writeValue(b, entry.value);
        }
      },
    );
  } else if (value is List) {
    b.element(
      'array',
      nest: () {
        for (final item in value) {
          _writeValue(b, item);
        }
      },
    );
  } else if (value is bool) {
    b.element(value ? 'true' : 'false');
  } else if (value is int) {
    b.element('integer', nest: '$value');
  } else if (value is double) {
    b.element('real', nest: '$value');
  } else if (value is Uint8List) {
    b.element('data', nest: base64Encode(value));
  } else if (value is DateTime) {
    b.element('date', nest: value.toUtc().toIso8601String());
  } else {
    b.element('string', nest: '${value ?? ''}');
  }
}

/// Decodes an Apple XML plist string into Dart objects.
Object? decodePlist(String xmlString) {
  final doc = XmlDocument.parse(xmlString);
  final plist = doc.rootElement;
  final first = plist.childElements.firstOrNull;
  if (first == null) return null;
  return _readValue(first);
}

Object? _readValue(XmlElement el) {
  switch (el.name.local) {
    case 'dict':
      final map = <String, Object?>{};
      final children = el.childElements.toList();
      for (var i = 0; i + 1 < children.length; i += 2) {
        if (children[i].name.local == 'key') {
          map[children[i].innerText] = _readValue(children[i + 1]);
        }
      }
      return map;
    case 'array':
      return el.childElements.map(_readValue).toList();
    case 'true':
      return true;
    case 'false':
      return false;
    case 'integer':
      return int.tryParse(el.innerText.trim()) ?? 0;
    case 'real':
      return double.tryParse(el.innerText.trim()) ?? 0.0;
    case 'data':
      final cleaned = el.innerText.replaceAll(RegExp(r'\s+'), '');
      return base64Decode(cleaned);
    case 'date':
      return DateTime.tryParse(el.innerText.trim()) ?? el.innerText.trim();
    case 'string':
    default:
      return el.innerText;
  }
}
