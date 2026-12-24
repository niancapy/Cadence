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
const _quoted = r'''(?:"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')''';
final _selectorToken = RegExp(
    r'\\.|/\*[\s\S]*?\*/'
    '|$_quoted'
    r'|:(containsOwn|contains|matches|nth-child|nth-last-child)\(((?:\\.|[^()\\]|\([^()]*\))*)\)'
    r'|\[\s*([\w-]+)\s*([*^$~|]?=)\s*'
    '($_quoted'
    r'''|(?!=)(?:\\(?:[\da-f]{1,6}\s|.)|[^\s\\\[\]"'()])+)(?:\s+([is]))?\s*\]''',
    caseSensitive: false);
final _escape = RegExp(r'\\(?:([\da-fA-F]{1,6})\s?|(.))');

// csslib does not parse attribute flags. CSS "i" folds ASCII only.
bool _attributeMatches(
    String value, String op, String target, bool insensitive) {
  if (insensitive) {
    String fold(String s) =>
        s.replaceAllMapped(RegExp('[A-Z]'), (m) => m[0]!.toLowerCase());
    value = fold(value);
    target = fold(target);
  }
  return switch (op) {
    '=' => value == target,
    '|=' => value == target || value.startsWith('$target-'),
    '~=' => target.isNotEmpty &&
        value.split(RegExp(r'[\t\n\f\r ]+')).contains(target),
    '^=' => target.isNotEmpty && value.startsWith(target),
    r'$=' => target.isNotEmpty && value.endsWith(target),
    _ => target.isNotEmpty && value.contains(target),
  };
}

List<Element> _select(Node root, String css) {
  final query = root is Element
      ? root.querySelectorAll
      : (root as Document).querySelectorAll;
  final markers = <String, List<Element>>{};
  try {
    final selector = css.replaceAllMapped(_selectorToken, (match) {
      final attribute = match[3]?.toLowerCase();
      if (match[1] == null && attribute == null) return match[0]!;
      final kind = match[1]?.toLowerCase();
      final arg = (match[2] ?? match[5]!).trim();
      final value = arg.length >= 2 &&
              (arg.startsWith('"') || arg.startsWith("'")) &&
              arg.endsWith(arg[0])
          ? arg.substring(1, arg.length - 1)
          : arg;
      if (attribute != null && match[6] == null && !arg.contains('\\')) {
        if (value != arg || !RegExp(r'[/?:.=&%#]').hasMatch(value)) {
          return match[0]!;
        }
        return '[$attribute${match[4]}"$value"]';
      }
      final target = value.replaceAllMapped(_escape, (escape) {
        if (escape[1] == null) return escape[2]!;
        final code = int.parse(escape[1]!, radix: 16);
        if (code == 0 || code > 0x10ffff || code >= 0xd800 && code <= 0xdfff) {
          return '\uFFFD';
        }
        return String.fromCharCode(code);
      });
      final pattern = kind == 'matches' ? RegExp(value) : null;
      final reverse = kind == 'nth-last-child';
      final nth = kind == 'nth-child' || reverse ? _nth(match[2]!) : null;
      final elements = query('*');
      var marker = 'data-cadence-${markers.length}';
      while (elements.any((e) => e.attributes.containsKey(marker))) {
        marker += 'x';
      }
      final marked = markers[marker] = [];
      for (final e in elements) {
        final bool matches;
        if (attribute != null) {
          final actual = e.attributes[attribute];
          matches = actual != null &&
              _attributeMatches(
                  actual, match[4]!, target, match[6]?.toLowerCase() == 'i');
        } else if (nth != null) {
          final siblings = e.parentNode!.children;
          final index = siblings.indexOf(e);
          matches = nth(reverse ? siblings.length - index : index + 1);
        } else {
          matches = pattern?.hasMatch(_text(e)) ??
              _text(e, own: kind == 'containsown')
                  .toLowerCase()
                  .contains(value.toLowerCase());
        }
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

final _nthExpression = RegExp(r'^[\t\n\f\r ]*(?:(odd|even)|([+-]?\d+)|'
    r'([+-]?\d*)n(?:[\t\n\f\r ]*([+-])[\t\n\f\r ]*(\d+))?)[\t\n\f\r ]*$');

bool Function(int) _nth(String value) {
  final match = _nthExpression.firstMatch(value.toLowerCase());
  if (match == null) throw const FormatException('Invalid nth-child');
  if (match[1] == 'odd') return (i) => i.isOdd;
  if (match[1] == 'even') return (i) => i.isEven;
  if (match[2] != null) {
    final index = int.parse(match[2]!);
    return (i) => i == index;
  }
  final a = switch (match[3]!) {
    '' || '+' => 1,
    '-' => -1,
    final n => int.parse(n),
  };
  final b = match[4] == null ? 0 : int.parse('${match[4]}${match[5]}');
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
      return pluginHttpUri(value, base: base, trim: true).toString();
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
