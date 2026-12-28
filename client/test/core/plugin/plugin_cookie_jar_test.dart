import 'package:cadence_client/core/plugin/plugin_cookie_jar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void initCookieStorage() {
  SharedPreferences.setMockInitialValues({});
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
}

void main() {
  setUp(initCookieStorage);
  final uri = Uri.parse('https://a.example.com/books/1');
  test('private suffixes, wildcard exceptions and IP boundaries', () async {
    final jar = PluginCookieJar();
    for (final domain in ['github.io', 'tenant.ck', 'co.jp', 'com.cn']) {
      final site = uri.replace(host: 'sub.$domain');
      await jar
          .saveFromResponseHeaders('r', 'p', site, ['x=y; Domain=$domain']);
      expect(await jar.buildCookieHeader('r', 'p', site), isEmpty);
    }
    final exception = uri.replace(host: 'a.www.ck');
    await jar
        .saveFromResponseHeaders('r', 'p', exception, ['x=y; Domain=www.ck']);
    expect(await jar.buildCookieHeader('r', 'p', exception), 'x=y');
    final ip = uri.replace(host: '127.0.0.1');
    await jar
        .saveFromResponseHeaders('r', 'p', ip, ['bad=x; Domain=0.1', 'ok=y']);
    expect(await jar.buildCookieHeader('r', 'p', ip), 'ok=y');
  });
  test('concurrent writers preserve UA and cookie updates until revocation',
      () async {
    final jar = PluginCookieJar();
    await Future.wait([
      jar.saveSourceUserAgent('r', 'p', 'WebView'),
      jar.importWebViewCookies('r', 'p', uri, ['session=x; HttpOnly']),
      PluginCookieJar().saveFromResponseHeaders('r', 'p', uri, ['theme=y']),
    ]);
    expect(await jar.loadSourceUserAgent('r', 'p'), 'WebView');
    expect(await jar.buildCookieHeader('r', 'p', uri), 'session=x; theme=y');
    await jar.saveFromResponseHeaders('r', 'p', uri,
        ['theme=gone; Max-Age=0; Expires=Wed, 09 Jun 2038 10:18:14 GMT']);
    expect(await jar.buildCookieHeader('r', 'p', uri), 'session=x');
    await jar.clearAllForSource('r', 'p');
    expect(await jar.loadSourceUserAgent('r', 'p'), isNull);
    expect(await jar.buildCookieHeader('r', 'p', uri), isEmpty);
  });
  test('LRU preserves a recently read path under capacity pressure', () async {
    final jar = PluginCookieJar();
    await jar.saveFromResponseHeaders('r', 'p', uri, [
      'read=x; Path=/books',
      for (var i = 0; i < 127; i++) 'c$i=y; Path=/other'
    ]);
    expect(await jar.buildCookieHeader('r', 'p', uri), 'read=x');
    await jar.saveFromResponseHeaders('r', 'p', uri, ['last=z; Path=/other']);
    expect(await jar.buildCookieHeader('r', 'p', uri), 'read=x');
    expect(await jar.buildCookieHeader('r', 'p', uri.replace(path: '/other')),
        isNot(contains('c0=')));
  });
  test(
      'persistent scope, domain, path, transport, expiry and script visibility',
      () async {
    final jar = PluginCookieJar();
    await jar.saveFromResponseHeaders('r', 'p', uri, [
      'sid=a; Domain=.example.com; Path=/books; HttpOnly; Secure; SameSite=Lax',
      'theme=b; Expires=Wed, 09 Jun 2038 10:18:14 GMT',
      'old=c; Max-Age=0',
      'bad=d; Domain=com',
      'bad=e; Domain=ample.com'
    ]);
    final fresh = PluginCookieJar();
    expect(await fresh.buildCookieHeader('r', 'p', uri), 'sid=a; theme=b');
    expect(await fresh.exportReadableCookies('r', 'p', uri), 'theme=b');
    expect(
        await fresh.buildCookieHeader(
            'r', 'p', uri.replace(host: 'b.example.com')),
        'sid=a');
    expect(await fresh.buildCookieHeader('r', 'p', uri.replace(scheme: 'http')),
        'theme=b');
    expect(
        await fresh.buildCookieHeader(
            'r', 'p', uri.replace(path: '/bookshelf')),
        '');
    expect(await fresh.buildCookieHeader('r', 'other', uri), '');
    expect(await fresh.buildCookieHeader('other', 'p', uri), '');
    await jar.clearSiteCookies('r', 'p', domains: ['example.com']);
    expect(await fresh.buildCookieHeader('r', 'p', uri), '');
  });
  test('reject public suffixes and bound stored data', () async {
    final jar = PluginCookieJar();
    final uk = Uri.parse('https://x.co.uk/');
    await jar.saveFromResponseHeaders('r', 'p', uk, ['bad=x; Domain=co.uk']);
    expect(await jar.buildCookieHeader('r', 'p', uk), '');
    await jar.importWebViewCookies(
        'r', 'p', uri, [for (var i = 0; i < 129; i++) 'c$i=x']);
    final value = await jar.buildCookieHeader('r', 'p', uri);
    expect(value.split('; '), hasLength(128));
    expect(value, isNot(contains('c0=')));
    await jar.saveFromResponseHeaders('r', 'p', uri, ['huge=${'a' * 65536}']);
    expect(await jar.buildCookieHeader('r', 'p', uri), value);
  });
}
