import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

import 'plugin_models.dart';

class PluginHtml {
  final _documents = <int, _Document>{};
  int _next = 0;

  Object parse(Map<String, dynamic> params) {
    final base = params['baseUrl'] as String? ?? '';
    final doc = html.parse(params['html'] as String);
    if (_documents.length == 8) _documents.remove(_documents.keys.first);
    _documents[++_next] =
        _Document(doc, base.isEmpty ? null : pluginHttpUri(base));
    return _next;
  }

  List<Object> query(Map<String, dynamic> params) {
    final doc = _documents[params['doc']];
    if (doc == null) throw StateError('Expired document');
    final node = params['node'] as int?;
    final root = node == null ? doc.root : doc.nodes[node];
    final matches = _select(root, params['css'] as String);
    final fields = params['fields'] as Map<String, dynamic>?;
    if (fields != null) {
      return [
        for (final match in matches)
          {
            for (final field in fields.entries)
              field.key: doc.extract(match, field.value),
          }
      ];
    }
    return [
      for (final element
          in (params['first'] == true ? matches.take(1) : matches))
        doc.snapshot(element)
    ];
  }
}

String _text(Element element, {bool own = false}) {
  final buffer = StringBuffer();
  void append(Node node) {
    if (node is Text) {
      buffer.write(node.data);
    } else if (node is Element &&
        node.localName != 'script' &&
        node.localName != 'style') {
      final block = const {
        'br',
        'p',
        'div',
        'article',
        'section',
        'li',
        'ul',
        'ol',
        'h1',
        'h2',
        'h3',
        'h4',
        'h5',
        'h6',
        'tr',
        'td',
        'th',
        'header',
        'footer',
        'main',
        'aside',
        'hr'
      }.contains(node.localName);
      if (block) buffer.write(' ');
      if (!own) node.nodes.forEach(append);
      if (block) buffer.write(' ');
    }
  }

  element.nodes.forEach(append);
  return buffer.toString().trim().replaceAll(RegExp(r'\s+'), ' ');
}

// Mark matching elements temporarily so combinators and selector groups keep
// their native CSS semantics even when a Jsoup pseudo-class is in the middle.
final _pseudo = RegExp(
    r'''"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|:(containsOwn|contains|matches|nth-child)\(((?:\\.|[^()\\]|\([^()]*\))*)\)''',
    caseSensitive: false);

List<Element> _select(Node root, String css) {
  final query = root is Element
      ? root.querySelectorAll
      : (root as Document).querySelectorAll;
  final markers = <String, List<Element>>{};
  try {
    final selector = css.replaceAllMapped(_pseudo, (match) {
      if (match[1] == null) return match[0]!;
      final kind = match[1]!.toLowerCase();
      final arg = match[2]!.trim();
      final value = arg.length >= 2 &&
              (arg.startsWith('"') || arg.startsWith("'")) &&
              arg.endsWith(arg[0])
          ? arg.substring(1, arg.length - 1)
          : arg;
      final pattern = kind == 'matches' ? RegExp(value) : null;
      final nth = kind == 'nth-child' ? _nth(value) : null;
      final elements = query('*');
      var marker = 'data-cadence-${markers.length}';
      while (elements.any((e) => e.attributes.containsKey(marker))) {
        marker += 'x';
      }
      final marked = markers[marker] = [];
      for (final e in elements) {
        final matches = nth != null
            ? nth(e.parentNode!.children.indexOf(e) + 1)
            : pattern?.hasMatch(_text(e)) ??
                _text(e, own: kind == 'containsown')
                    .toLowerCase()
                    .contains(value.toLowerCase());
        if (matches) {
          e.attributes[marker] = '';
          marked.add(e);
        }
      }
      return '[$marker]';
    });
    return query(selector);
  } on UnimplementedError {
    throw const FormatException('Unsupported CSS selector');
  } finally {
    markers.forEach((marker, elements) {
      for (final e in elements) {
        e.attributes.remove(marker);
      }
    });
  }
}

bool Function(int) _nth(String value) {
  final expr = value.toLowerCase().replaceAll(RegExp(r'\s+'), '');
  if (expr == 'odd') return (i) => i.isOdd;
  if (expr == 'even') return (i) => i.isEven;
  if (!expr.contains('n')) {
    final index = int.parse(expr);
    return (i) => i == index;
  }
  final parts = expr.split('n');
  if (parts.length != 2) throw const FormatException('Invalid nth-child');
  final a = switch (parts.first) {
    '' || '+' => 1,
    '-' => -1,
    final n => int.parse(n)
  };
  final b = parts.last.isEmpty ? 0 : int.parse(parts.last);
  return (i) => a == 0 ? i == b : (i - b) % a == 0 && (i - b) ~/ a >= 0;
}

class _Document {
  final Document root;
  final Uri? base;
  final nodes = <Element>[];
  _Document(this.root, this.base);

  String absolute(String? value) {
    if (value == null || value.trim().isEmpty) return '';
    try {
      final uri = base?.resolve(value.trim()) ?? Uri.parse(value.trim());
      return pluginHttpUri(uri.toString()).toString();
    } on FormatException {
      return '';
    }
  }

  String extract(Element row, Map<String, dynamic> field) {
    final select = field['select'] as String?;
    final element = select == null ? row : _select(row, select).firstOrNull;
    if (element == null) return '';
    final attr = field['attr'] as String? ?? 'text';
    final value = switch (attr) {
      'text' => _text(element),
      'ownText' => _text(element, own: true),
      'html' => element.innerHtml,
      'data' => element.text,
      _ => element.attributes[attr.toLowerCase()] ?? '',
    };
    return field['absUrl'] == true ? absolute(value) : value;
  }

  Map<String, Object?> snapshot(Element element) {
    nodes.add(element);
    final attrs = {
      for (final entry in element.attributes.entries)
        entry.key.toString(): entry.value
    };
    return {
      'node': nodes.length - 1,
      'tag': element.localName,
      'text': _text(element),
      'own': _text(element, own: true),
      'html': element.innerHtml,
      'outer': element.outerHtml,
      'data': element.text,
      'attrs': attrs,
      'urls': {
        for (final entry in attrs.entries) entry.key: absolute(entry.value)
      },
    };
  }
}
