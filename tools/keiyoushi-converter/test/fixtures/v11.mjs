import { createCipheriv } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

const fixture = name => readFileSync(new URL(name + '.kt', import.meta.url), 'utf8');
const post = body => fixture('parsed').replace(/fun searchMangaRequest[^\n]+/, () =>
  'fun searchMangaRequest(page: Int, query: String): Request {\n' +
  'val body = ' + body + '\nreturn POST("$baseUrl/find", headers, body)\n}');
const key = 'fixture-key-1234';
const paramsKey = 'const val PARAMS_KEY = "' + key + '"';
const cookie = 'addHeader("Cookie", "lang=zh")';
export const sites = [
  ['en', 'hybrid', '', fixture('hybrid')],
  ['en', 'form', '', post('FormBody.Builder().apply { add("q", query)\nadd("p", "$page") }.build()')],
  ['en', 'json', '', post('buildJsonObject { put("query", query); put("page", page) }.toJsonRequestBody()')],
  ['en', 'catalog', 'hentaihand', 'override val chapters = false\nval hhLangId = when (lang) { "en" -> listOf(2, 27) }'],
  ['en', 'themesia', 'mangathemesia', 'override val searchQueryParameter = "term"'],
  ['zh', 'mccms', 'mccms', 'val encryptedPageList = true\n' + paramsKey],
  ['zh', 'mmlook', 'mmlook', 'fun decrypt() { val key = when (index) { 0 -> "test" } }'],
  ['zh', 'kaobeimanhua', '', cookie],
  ['zh', 'manwame', '', paramsKey],
  ['zh', 'manhuagui', '', 'if (showR18Default) addHeader("Cookie", "isAdult=1")'],
  ['zh', 'kuaikanmanhua', '', cookie],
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
writeFileSync(join(process.argv[2], 'readers.json'), JSON.stringify({
  kaobeimanhua: "var cct = '" + key + "';var contentKey = '" + textIv + encrypt([{ url: page }], textIv).toString('hex') + "'",
  manwame: params({ chapter_images: [page] }),
  mccms: params({ images: [page] }),
  mmlook: '<div class="readerContainer" data-id="0"></div><script>function(p,a,c,k,e,d){}(\'0 1="' +
    packed + '"\',2,2,\'var|data\'.split(\'|\'),0,{})</script>',
}));
