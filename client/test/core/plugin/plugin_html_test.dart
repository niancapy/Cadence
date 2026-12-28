import 'package:cadence_client/core/plugin/plugin_html.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('relative selectors and complex negation', () {
    final parser = PluginHtml();
    final id = parser.parse({
      'html':
          '<div class="detail-list"><span><strong>作者</strong></span><b id="x"></b><a href="/album/123"><img></a><a>text</a><img></div><dl class="gameshows"><dd>A</dd><dd>B</dd><dt>C</dt></dl>'
    });
    List<Object> find(String css) => parser.query({'doc': id, 'css': css});
    for (final css in [
      r'div:has(a[href~=^/album/\d+$])',
      'div:has(> a[href^=/album/] img)',
      'a:not(:has(img))',
      'a:not(:not(:not(:has(img))))',
      'img:not(a img)',
      '.detail-list span:has(> strong:contains(作者))',
      'span:has(+ b[id=x], i)',
      'span:has(~ a:containsOwn(text))',
      'span:has(strong:matches(作者))',
      '.gameshows dd:last-of-type',
      'dd:first-of-type:nth-last-of-type(2)',
      'dd:nth-of-type(2n)'
    ]) {
      expect(find(css), hasLength(1), reason: css);
    }
    for (final css in [
      'a:has()',
      'a:not(> img)',
      'a:has(> > img)',
      'a:has(img:matches((a+)+))',
      'a:not(img,)',
      'a:has(>)',
      'a:not(:has(img)',
      'a:has(img))',
      'a:not(:not(:not(:not(:has(img)))))',
      'dd:nth-of-type(2 n)'
    ]) {
      expect(() => find(css), throwsFormatException, reason: css);
    }
  });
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

  for (final kind in ['nth-child', 'nth-last-child']) {
    for (final arg in ['2 n+1', '"odd"', 'o d d', '0x2', '1 2', 'n2', 'blah']) {
      test('$kind rejects $arg', () {
        expect(() => select('li:$kind($arg)'), throwsFormatException);
      });
    }
    test('$kind matches decimal positions and An+B in document order', () {
      for (final (arg, forward, reverse) in [
        ('1', '1', '4'),
        ('2', '2', '3'),
        ('odd', '13', '24'),
        ('even', '24', '13'),
        ('2n+1', '13', '24'),
        ('0', '', ''),
        ('-1', '', ''),
        ('-2n + 4', '24', '13'),
      ]) {
        final expected = kind == 'nth-child' ? forward : reverse;
        expect(select('li:$kind($arg)'), expected.split(''), reason: arg);
      }
    });
  }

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
