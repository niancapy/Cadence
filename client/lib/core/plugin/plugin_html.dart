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
    r'|:(containsOwn|contains|matches|nth-child|nth-last-child|nth-of-type|nth-last-of-type)\(((?:\\.|[^()\\]|\([^()]*\))*)\)'
    r'|\[\s*([\w-]+)\s*([*^$~|]?=)\s*'
    '($_quoted'
    r'''|(?!=)(?:\\(?:[\da-f]{1,6}\s|.)|[^\s\\\[\]"'()])+)(?:\s+([is]))?\s*\]'''
    r'|:(has|not)\(|:(first-of-type|last-of-type)\b|[(),]',
    caseSensitive: false);
final _relativeToken = RegExp(r'\\.|/\*[\s\S]*?\*/'
    '|$_quoted'
    r'|\[(?:'
    '$_quoted'
    r"|[^\]\x22\x27])*\]|([>+~]|\s+)");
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

RegExp _cssPattern(String value) {
  // Avoid repeated groups, backreferences and competing quantifiers.
  if (value.length > 256) throw const FormatException('CSS pattern too long');
  final syntax = value.replaceAll(RegExp(r'\\.|\[(?:\\.|[^\]\\])*\]'), '');
  if (RegExp(r'\)[*+?{]|\\[1-9]').hasMatch(value) ||
      RegExp(r'[*+?{]').allMatches(syntax).length > 1) {
    throw const FormatException('Unsafe CSS pattern');
  }
  return RegExp(value);
}

List<Element> _select(Node root, String css) {
  final query = root is Element
      ? root.querySelectorAll
      : (root as Document).querySelectorAll;
  final markers = <String, List<Element>>{};
  late final elements = query('*');
  String mark(Iterable<Element> matches) {
    var name = 'data-cadence-${markers.length}';
    while (elements.any((e) => e.attributes.containsKey(name))) {
      name += 'x';
    }
    final marked = markers[name] = matches.toList();
    for (final e in marked) {
      e.attributes[name] = '';
    }
    return '[$name]';
  }

  String replace(Match match) {
    final position = (match[8] ?? match[1])?.toLowerCase();
    if (match[8] != null || (position?.startsWith('nth-') ?? false)) {
      final nth = _nth(match[2] ?? '1');
      final reverse = position!.contains('last-');
      final byType = position.endsWith('-of-type');
      final counts = <(Node, String?), int>{};
      return mark((reverse ? elements.reversed : elements).where((e) {
        final key = (e.parentNode!, byType ? e.localName : null);
        return nth(counts.update(key, (n) => n + 1, ifAbsent: () => 1));
      }));
    }
    final attribute = match[3]?.toLowerCase();
    if (match[1] == null && attribute == null) return match[0]!;
    final kind = match[1]?.toLowerCase();
    final arg = (match[2] ?? match[5]!).trim();
    final value = arg.length >= 2 &&
            (arg.startsWith('"') || arg.startsWith("'")) &&
            arg.endsWith(arg[0])
        ? arg.substring(1, arg.length - 1)
        : arg;
    // Jsoup accepts unquoted anchored regexes for ~=.
    if (attribute != null &&
        match[4] == '~=' &&
        arg.startsWith('^') &&
        match[6] == null) {
      final pattern = _cssPattern(arg);
      return mark(elements.where((e) {
        final actual = e.attributes[attribute];
        return actual != null && pattern.hasMatch(actual);
      }));
    }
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
    if (kind != null && value.isEmpty) {
      throw const FormatException('Empty CSS argument');
    }
    final pattern = kind == 'matches' ? _cssPattern(value) : null;
    return mark(elements.where((e) {
      final bool matches;
      if (attribute != null) {
        final actual = e.attributes[attribute];
        matches = actual != null &&
            _attributeMatches(
                actual, match[4]!, target, match[6]?.toLowerCase() == 'i');
      } else {
        matches = pattern?.hasMatch(_text(e)) ??
            _text(e, own: kind == 'containsown')
                .toLowerCase()
                .contains(value.toLowerCase());
      }
      return matches;
    }));
  }

  const invalid = FormatException('Invalid CSS selector');
  // Walk each relative selector backwards from its rightmost compound.
  Set<Element> relative(String group) {
    final parts = <String>[];
    final links = <String>[];
    var start = 0;
    var link = ' ';
    void part(int end) {
      final value = group.substring(start, end).trim();
      if (value.isEmpty) return;
      parts.add(value);
      links.add(link);
      link = ' ';
    }

    for (final m in _relativeToken.allMatches(group)) {
      if (m[1] == null) continue;
      part(m.start);
      if (m[1]!.trim().isNotEmpty) {
        if (link != ' ') throw invalid;
        link = m[1]!;
      }
      start = m.end;
    }
    if (start == group.length) throw invalid;
    part(group.length);
    Set<Element>? candidates;
    for (var i = parts.length - 1; i >= 0; i--) {
      final seen = <Element>{};
      for (final e in query(parts[i])) {
        if (candidates != null && !candidates.contains(e)) continue;
        final sibling = links[i] == '+' || links[i] == '~';
        final single = links[i] == '+' || links[i] == '>';
        Element? node = e;
        while (node != null) {
          node = sibling ? node.previousElementSibling : node.parent;
          if (node == null || !seen.add(node) || single) break;
        }
      }
      candidates = seen;
    }
    return candidates!;
  }

  final tokens = _selectorToken.allMatches(css).iterator;
  var offset = 0;
  List<String> parse(int depth) {
    if (depth > 4) {
      throw const FormatException('CSS nesting exceeds four levels');
    }
    final groups = <String>[];
    final buffer = StringBuffer();
    void finish() {
      final group = buffer.toString().trim();
      if (group.isEmpty) throw invalid;
      groups.add(group);
      buffer.clear();
    }

    while (tokens.moveNext()) {
      final match = tokens.current;
      buffer.write(css.substring(offset, match.start));
      offset = match.end;
      if (match[7] != null) {
        final has = match[7]!.toLowerCase() == 'has';
        final args = parse(depth + 1);
        if (has) {
          final anchors = args.expand(relative).toSet();
          buffer.write(mark(elements.where(anchors.contains)));
        } else {
          if (args.any((s) => RegExp(r'^[>+~]').hasMatch(s))) throw invalid;
          final excluded = query(args.join(',')).toSet();
          buffer.write(mark(elements.where((e) => !excluded.contains(e))));
        }
      } else if (match[0] == ',') {
        finish();
      } else if (match[0] == ')') {
        if (depth == 0) throw invalid;
        finish();
        return groups;
      } else if (match[0] == '(') {
        throw invalid;
      } else {
        buffer.write(replace(match));
      }
    }
    if (depth != 0) throw invalid;
    buffer.write(css.substring(offset));
    finish();
    return groups;
  }

  try {
    return query(parse(0).join(','));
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
