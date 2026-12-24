import 'package:cadence_client/core/plugin/plugin_html.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final html = PluginHtml();
  final doc = html.parse({
    'html': '''
    <div class="grid">
      <a href="/details/?kuid=42&amp;p=1" title='He said "Hi"'>one</a>
      <a href="/view/index.php" data-url="https://example.test/a">two</a>
      <a href="other" title="[href*=/foo]">three</a>
    </div>
    <ul class="pagination">
      <li><a>1</a></li><li><a>2</a></li>
      <li><a>3</a></li><li><a>4</a></li>
    </ul>'''
  });
  List<String> select(String css) => html
      .query({'doc': doc, 'css': css})
      .map((row) => (row as Map)['text'] as String)
      .toList();

  test('Jsoup attribute paths, quoted literals, escapes and modifiers', () {
    expect(select('a[href*=/details/?kuid=]'), ['one']);
    expect(select('div.grid a[href*=/view/index.php]'), ['two']);
    expect(select('a[href=/details/?kuid=42&p=1]'), ['one']);
    expect(select('a[data-url^=https://example.test/]'), ['two']);
    expect(select(r'a[href$=.php]'), ['two']);
    expect(select('a[href~=/view/index.php]'), ['two']);
    expect(select('a[href|=/view/index.php]'), ['two']);
    expect(select('a[title="[href*=/foo]"]'), ['three']);
    expect(select(r'''a[title='He said "Hi"']'''), ['one']);
    expect(select(r'a[title="He said \"Hi\""]'), ['one']);
    expect(select(r'a[href^=\2f view]'), ['two']);
    expect(select(r'a[href*=\/view\/index\.php]'), ['two']);
    expect(select("a[href*='/VIEW/' i]"), ['two']);
    expect(select('a[href*=/VIEW/ s]'), isEmpty);
    expect(select('a[href*=/VIEW/ i]'), ['two']);
  });

  test('reverse child counts element siblings and preserves combinators', () {
    const list = 'ul.pagination li';
    expect(select('$list:nth-last-child(2) a'), ['3']);
    expect(select('$list:nth-last-child(odd) a'), ['2', '4']);
    expect(select('$list:nth-last-child(even) a'), ['1', '3']);
    expect(select('$list:nth-last-child(-n + 2) a'), ['3', '4']);
    expect(select('$list:nth-last-child(2n+1) a'), ['2', '4']);
    expect(select('$list:nth-child(2) a'), ['2']);
  });

  test('malformed selectors still fail', () {
    for (final css in [
      'a[href*=]',
      'a[href*=/path extra]',
      'a[href*="/unterminated]',
      'li:nth-last-child(n2)',
      'li:nth-last-child(garbage)',
    ]) {
      expect(() => select(css), throwsFormatException, reason: css);
    }
  });
}
