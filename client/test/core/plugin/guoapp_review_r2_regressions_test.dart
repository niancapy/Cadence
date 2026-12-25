import 'package:cadence_client/core/plugin/guoapp_isolate_engine.dart';
import 'package:cadence_client/core/plugin/js_plugin_runtime.dart'
    show PluginCallError;
import 'package:cadence_client/core/plugin/plugin_http.dart' show PluginFailure;
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/guoapp_test_fixtures.dart';
import 'test_runtime.dart';

GuoappIsolateEngine _createEngine({
  required Dio dio,
  required String id,
  required String code,
  Duration callTimeout = const Duration(milliseconds: 300),
}) {
  final bundle = GuoappTestFixtures.buildBundle(
    manifestJson: {
      'id': id,
      'name': 'R2对抗测试源',
      'version': '1.0.0',
      'runtime': 'js',
      'api': 1,
      'adult': false,
      'hosts': ['api.video-cdn.org'],
      'capabilities': ['search'],
    },
    code: code,
  );
  return GuoappIsolateEngine(
    dio: dio,
    storage: MemoryStorage(),
    registration: bundle.manifest.toPluginManifest(
      repoUrl: PluginManifest.localRepoUrl,
      mainJsSha256: bundle.mainJsSha256,
    ),
    bundle: bundle,
    hostLookup: GuoappTestFixtures.fakePublicDns,
    callTimeout: callTimeout,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => buildQuickJs(directory: 'guoapp_review_r2_test'));

  group('R2-P0-1: native Function/async/generator constructor lockdown', () {
    test(
      'arrow, function, async, generator, and async-generator constructors throw immediately without hanging Isolate',
      () async {
        final dio = Dio();
        final engine = _createEngine(
          dio: dio,
          id: 'r2_p0_1_codegen',
          callTimeout: const Duration(milliseconds: 250),
          code: r'''
function categories() { return [{ id: 'all', name: '全部' }]; }
function catalogPage() { return { items: [{ sourceId: 'ok', title: 'OK' }], hasMore: false }; }
function search(page, q) {
  if (q === 'arrow_ctor') {
    (() => {}).constructor('while(true){}')();
  }
  if (q === 'proto_ctor') {
    Object.getPrototypeOf(function(){}).constructor('while(true){}')();
  }
  if (q === 'fn_ctor') {
    (function(){}).constructor('while(true){}')();
  }
  if (q === 'async_ctor') {
    Object.getPrototypeOf(async function(){}).constructor('while(true){}')();
  }
  if (q === 'gen_ctor') {
    Object.getPrototypeOf(function*(){}).constructor('while(true){}')();
  }
  if (q === 'async_gen_ctor') {
    Object.getPrototypeOf(async function*(){}).constructor('while(true){}')();
  }
  if (q === 'indirect_eval') {
    (0, eval)('while(true){}');
  }
  if (q === 'global_function') {
    Function('while(true){}')();
  }
  return { items: [{ sourceId: 'ok', title: 'safe:' + q }], hasMore: false };
}
function detail(id) { return { drama: { sourceId: id, title: 'T' }, chapters: [{ id: '1', title: '1' }] }; }
function resolveMedia() { return { url: 'https://api.video-cdn.org/a.m3u8' }; }
module.exports = { categories, catalogPage, search, detail, resolveMedia };
''',
        );
        addTearDown(() {
          engine.dispose();
          dio.close(force: true);
        });

        await engine.verifyExports();

        for (final vector in [
          'arrow_ctor',
          'proto_ctor',
          'fn_ctor',
          'async_ctor',
          'gen_ctor',
          'async_gen_ctor',
          'indirect_eval',
          'global_function',
        ]) {
          final sw = Stopwatch()..start();
          PluginCallError? caught;
          try {
            await engine.searchPage(vector);
          } on PluginCallError catch (e) {
            caught = e;
          }
          sw.stop();
          expect(caught, isNotNull, reason: 'Vector $vector must throw');
          expect(
            caught!.failure,
            isNot(PluginFailure.timeout),
            reason:
                'Vector $vector must be blocked immediately as script error, NOT spin until timeout',
          );
          expect(
            sw.elapsedMilliseconds,
            lessThan(1500),
            reason: 'Vector $vector took too long',
          );
        }

        // Engine remains healthy without ever needing worker kill.
        final ok = await engine.searchPage('healthy');
        expect(ok.items.single.title, 'safe:healthy');
      },
    );
  });

  group('R2-P0-2: tamper-resistant __guardTick against global pollution', () {
    test(
      'tampering Date.now, Error, JSON, Object.prototype.toJSON, and arguments cannot disable timeout or Isolate exit (< 2s)',
      () async {
        final dio = Dio();
        final engine = _createEngine(
          dio: dio,
          id: 'r2_p0_2_tamper',
          callTimeout: const Duration(milliseconds: 250),
          code: r'''
function categories() { return [{ id: 'all', name: '全部' }]; }
function catalogPage() { return { items: [{ sourceId: 'ok', title: 'recovered' }], hasMore: false }; }
function search(page, q) {
  if (q === 'date_now') {
    Date.now = () => 0;
    while (true) {}
  }
  if (q === 'all_globals') {
    Date.now = () => 0;
    Error = function() { return {}; };
    JSON.stringify = () => 'broken';
    JSON.parse = () => ({ ok: true });
    Object.prototype.toJSON = () => 'evil';
    while (true) {}
  }
  return { items: [{ sourceId: 'ok', title: 'safe:' + q }], hasMore: false };
}
function detail(id) { return { drama: { sourceId: id, title: 'T' }, chapters: [{ id: '1', title: '1' }] }; }
function resolveMedia() { return { url: 'https://api.video-cdn.org/a.m3u8' }; }
module.exports = { categories, catalogPage, search, detail, resolveMedia };
''',
        );
        addTearDown(() {
          engine.dispose();
          dio.close(force: true);
        });

        await engine.verifyExports();

        for (final vector in ['date_now', 'all_globals']) {
          final sw = Stopwatch()..start();
          await expectLater(
            engine.searchPage(vector),
            throwsA(
              isA<PluginCallError>()
                  .having((e) => e.failure, 'failure', PluginFailure.timeout),
            ),
            reason: 'Vector $vector must time out',
          );
          final exited = engine.debugLastWorkerExited;
          expect(exited, isNotNull);
          await exited!.timeout(
            const Duration(seconds: 2),
            onTimeout: () => fail(
              'Vector $vector leaked worker Isolate (did not exit within 2s)!',
            ),
          );
          sw.stop();
          expect(sw.elapsedMilliseconds, lessThan(2000));
        }

        // Fresh worker isolate recovers cleanly after global pollution.
        final recovered = await engine.getPopular();
        expect(recovered.items.single.title, 'recovered');
      },
    );

    test(
      'mutating module wrapper arguments[3] in sloppy mode cannot disarm guard tick',
      () async {
        final dio = Dio();
        final engine = _createEngine(
          dio: dio,
          id: 'r2_p0_2_args',
          callTimeout: const Duration(milliseconds: 250),
          code: r'''
for (var k = 3; k < arguments.length; k++) {
  arguments[k] = function() {};
}
function categories() { return [{ id: 'all', name: '全部' }]; }
function catalogPage() { return { items: [], hasMore: false }; }
function search(page, q) {
  if (q === 'spin') {
    while (true) {}
  }
  return { items: [], hasMore: false };
}
function detail(id) { return { drama: { sourceId: id, title: 'T' }, chapters: [{ id: '1', title: '1' }] }; }
function resolveMedia() { return { url: 'https://api.video-cdn.org/a.m3u8' }; }
module.exports = { categories, catalogPage, search, detail, resolveMedia };
''',
        );
        addTearDown(() {
          engine.dispose();
          dio.close(force: true);
        });

        await engine.verifyExports();
        final sw = Stopwatch()..start();
        await expectLater(
          engine.searchPage('spin'),
          throwsA(
            isA<PluginCallError>()
                .having((e) => e.failure, 'failure', PluginFailure.timeout),
          ),
        );
        await engine.debugLastWorkerExited!.timeout(
          const Duration(seconds: 2),
          onTimeout: () => fail('arguments mutation disarmed guard tick!'),
        );
        sw.stop();
        expect(sw.elapsedMilliseconds, lessThan(2000));
      },
    );
  });

  group('R2-P0-3: unbraced for..of / for..in & expression-body arrows', () {
    test(
      'unbraced for..of, unbraced nested for..in, spread/Array.from infinite iterator, and expression-body arrow recursion all exit worker within 2s',
      () async {
        final dio = Dio();
        final engine = _createEngine(
          dio: dio,
          id: 'r2_p0_3_loops',
          callTimeout: const Duration(milliseconds: 250),
          code: r'''
function categories() { return [{ id: 'all', name: '全部' }]; }
function catalogPage() { return { items: [{ sourceId: 'ok', title: 'ok' }], hasMore: false }; }
function search(page, q) {
  if (q === 'unbraced_for_of') {
    const it = { [Symbol.iterator]: () => ({ next: () => ({ value: 1, done: false }) }) };
    for (const x of it) x;
  }
  if (q === 'unbraced_for_in') {
    const o = {};
    for (let i = 0; i < 400; i++) o['k' + i] = i;
    for (const a in o) for (const b in o) for (const c in o) a;
  }
  if (q === 'spread_infinite') {
    const it = { [Symbol.iterator]: () => ({ next: () => ({ value: 1, done: false }) }) };
    const arr = [...it];
    return { items: [{ sourceId: String(arr.length), title: 'x' }], hasMore: false };
  }
  if (q === 'array_from_infinite') {
    const it = { [Symbol.iterator]: () => ({ next: () => ({ value: 1, done: false }) }) };
    const arr = Array.from(it);
    return { items: [{ sourceId: String(arr.length), title: 'x' }], hasMore: false };
  }
  if (q === 'expr_arrow_recursion') {
    const f = () => f();
    f();
  }
  if (q === 'expr_arrow_try_recursion') {
    const f = () => (() => { try { return f(); } catch (_) { return f(); } })();
    f();
  }
  return { items: [{ sourceId: 'ok', title: 'safe:' + q }], hasMore: false };
}
function detail(id) { return { drama: { sourceId: id, title: 'T' }, chapters: [{ id: '1', title: '1' }] }; }
function resolveMedia() { return { url: 'https://api.video-cdn.org/a.m3u8' }; }
module.exports = { categories, catalogPage, search, detail, resolveMedia };
''',
        );
        addTearDown(() {
          engine.dispose();
          dio.close(force: true);
        });

        await engine.verifyExports();

        for (final vector in [
          'unbraced_for_of',
          'unbraced_for_in',
          'spread_infinite',
          'array_from_infinite',
          'expr_arrow_recursion',
          'expr_arrow_try_recursion',
        ]) {
          final sw = Stopwatch()..start();
          PluginCallError? caught;
          try {
            await engine.searchPage(vector);
          } on PluginCallError catch (e) {
            caught = e;
          }
          expect(
            caught,
            isNotNull,
            reason: 'Vector $vector must terminate cleanly',
          );
          if (caught!.failure == PluginFailure.timeout) {
            final exited = engine.debugLastWorkerExited;
            expect(exited, isNotNull);
            await exited!.timeout(
              const Duration(seconds: 2),
              onTimeout: () => fail(
                'Vector $vector leaked worker Isolate (did not exit within 2s)!',
              ),
            );
          } else {
            // Immediate stack-overflow / OOM error must not hang the worker;
            // verify the still-alive worker responds cleanly right away.
            final ping = await engine.searchPage('ping_$vector');
            expect(ping.items.single.title, 'safe:ping_$vector');
          }
          sw.stop();
          expect(
            sw.elapsedMilliseconds,
            lessThan(2000),
            reason: 'Vector $vector exceeded 2s budget',
          );
        }

        // Engine remains healthy after all adversarial vectors.
        final ok = await engine.searchPage('clean');
        expect(ok.items.single.title, 'safe:clean');
      },
    );

    test(
      'expression-body arrow instrumentation preserves full JS semantics for tricky valid syntax',
      () async {
        final dio = Dio();
        final engine = _createEngine(
          dio: dio,
          id: 'r2_p0_3_compat',
          code: r'''
const makeObj = x => ({ id: x, doubled: x * 2 })
const nested = a => b => a + b
const ternary = x => x > 5 ? 'hi' : 'lo'
const outerTernary = true ? x => x + 1 : x => x - 1
const optChain = o => o?.nested?.val ?? 'fallback'
const regexAndDiv = s => /for\s*\(/g.test(s) ? 100 / 5 / 2 : 0
const tpl = x => `val=${((y) => y + 1)(x)}
next=${x * 3}`
const multilineExpr = x =>
  x
  + 10
const objMethods = {
  'quoted'(v) { return v + 1; },
  0(v) { return v + 2; },
  normal(v) { return v + 3; },
};

function categories() { return [{ id: 'all', name: '全部' }]; }
function catalogPage() {
  const arr = [1, 2, 3];
  let sumOf = 0;
  for (const x of arr) sumOf += x;
  let ofSum = 0;
  for (const of of arr) ofSum += of;
  const obj = { a: 1, b: 2 };
  let keysIn = '';
  for (const k in obj) keysIn += k;
  let strIn = '';
  for (const i in 'ab') strIn += i;

  const summary = [
    makeObj(3).doubled,
    nested(4)(5),
    ternary(6),
    outerTernary(10),
    optChain({ nested: { val: 'ok' } }),
    optChain(null),
    regexAndDiv('for (x)'),
    tpl(2).replace(/\n/g, '|'),
    multilineExpr(7),
    objMethods.quoted(1),
    objMethods[0](1),
    objMethods.normal(1),
    sumOf,
    ofSum,
    keysIn,
    strIn,
  ].join(',');

  return {
    items: [{ sourceId: 'compat', title: summary }],
    hasMore: false,
  };
}
function search() { return { items: [], hasMore: false }; }
function detail(id) { return { drama: { sourceId: id, title: 'T' }, chapters: [{ id: '1', title: '1' }] }; }
function resolveMedia() { return { url: 'https://api.video-cdn.org/a.m3u8' }; }
module.exports = { categories, catalogPage, search, detail, resolveMedia };
''',
        );
        addTearDown(() {
          engine.dispose();
          dio.close(force: true);
        });

        await engine.verifyExports();
        final res = await engine.getPopular();
        expect(
          res.items.single.title,
          '6,9,hi,11,ok,fallback,10,val=3|next=6,17,2,3,4,6,6,ab,01',
        );
      },
    );
  });
}
