import { createCipheriv } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { overrideSites } from './overrides.mjs';

const fixture = name => readFileSync(new URL(name + '.kt', import.meta.url), 'utf8');
const post = body => fixture('parsed').replace(/fun searchMangaRequest[^\n]+/, () =>
  'fun searchMangaRequest(page: Int, query: String): Request {\n' +
  'val body = ' + body + '\nreturn POST("$baseUrl/find", headers, body)\n}');
const key = 'fixture-key-1234';
const paramsKey = 'const val PARAMS_KEY = "' + key + '"';
const cookie = 'class Site : KeiSource() { override fun headersBuilder() = super.headersBuilder().addHeader("Cookie", "lang=zh") }';
const conditional = 'super.headersBuilder().apply { if (showR18Default) add("Cookie", "isAdult=1") }';
export const sites = [
  ...Object.entries(overrideSites).map(([slug, site]) => ['en', slug, ...site]),
  ['en', 'hybrid', '', fixture('hybrid')],
  ['en', 'parsed', '', fixture('parsed').replace('super.headersBuilder()', conditional)],
  ['en', 'form', '', post('FormBody.Builder().apply { add("q", query)\nadd("p", "$page") }.build()')],
  ['en', 'json', '', post('buildJsonObject { put("query", query); put("page", page) }.toJsonRequestBody()')],
  ['en', 'catalog', 'hentaihand', 'override val chapters = false\nval hhLangId = when (lang) { "en" -> listOf(2, 27) }'],
  ['en', 'themesia', 'mangathemesia', 'class Site : MangaThemesia() {\noverride val searchQueryParameter = "term"\noverride fun headersBuilder() = ' + conditional + '\n}'],
  ['en', 'hubstandard', 'mangahub', 'override val mangaSource = "example"'],
  ['en', 'huburl', 'mangahub', 'override val mangaSource = "example"'],
  ['zh', 'wnacg', '', 'class Wnacg : KeiSource()'],
  ['zh', 'mccms', 'mccms', 'val encryptedPageList = true\n' + paramsKey],
  ['zh', 'mmlook', 'mmlook', 'fun decrypt() { val key = when (index) { 0 -> "test" } }'],
  ['zh', 'kaobeimanhua', '', cookie],
  ['zh', 'manwame', '', paramsKey],
  ['zh', 'manhuagui', '', 'if (showR18Default) addHeader("Cookie", "isAdult=1")'],
  ['zh', 'kuaikanmanhua', '', cookie],
  ['zh', 'zerobyw', '', fixture('zerobyw')],
  ['zh', 'iqiyi', '', 'const val API_KEY = "' + key + '"'],
  ['zh', 'komiic', '', 'class Komiic : KeiSource()'],
];

// Produce independent binary inputs for the Dart host. Only the ciphertext crosses HTTP.
const page = 'https://img.example/1.jpg';
function encrypt(data, iv) {
  const cipher = createCipheriv('aes-128-cbc', key, iv);
  return Buffer.concat([cipher.update(JSON.stringify(data)), cipher.final()]);
}
const iv = Buffer.from('ff008099de0544778899aabbccddeeff', 'hex');
function params(data) {
  return "<script>params = '" + Buffer.concat([iv, encrypt(data, iv)]).toString('base64') + "'</script>";
}
const textIv = 'example-iv-12345';
const encoded = Buffer.from(JSON.stringify([page])).toString('base64');
const packed = Buffer.from(encoded).map((v, i) => v ^ 'test'.charCodeAt(i % 4)).toString('base64');
const hubKey = Buffer.alloc(16, 255);
const nonce = Buffer.alloc(12, 251);
const gcm = createCipheriv('aes-128-gcm', hubKey, nonce);
const payload = Buffer.concat([gcm.update(JSON.stringify({ p: 'https://img.example/', i: ['1.jpg', '2.jpg'] })), gcm.final()]);
function hub(encoding) {
  const data = [nonce, gcm.getAuthTag(), payload].map(bytes => bytes.toString(encoding));
  return { key: hubKey.toString(encoding), pages: 'enc:v1:demo:' + data.join(':') };
}
writeFileSync(join(process.argv[2], 'readers.json'), JSON.stringify({
  hubstandard: hub('base64'),
  huburl: hub('base64url'),
  kaobeimanhua: "var cct = '" + key + "';var contentKey = '" + textIv + encrypt([{ url: page }], textIv).toString('hex') + "'",
  manwame: params({ chapter_images: [page] }),
  mccms: params({ images: [page] }),
  mmlook: '<div class="readerContainer" data-id="0"></div><script>function(p,a,c,k,e,d){}(\'0 1="' +
    packed + '"\',2,2,\'var|data\'.split(\'|\'),0,{})</script>',
}));
