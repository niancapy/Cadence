import { createCipheriv, createHash } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

const [, , root, base] = process.argv;
const key = 'fixture-key-1234';
const wrap = 'fixture-wrap-123';
const cipherSite = 'class Site : KeiSource() { val image = ImageDecryptInterceptor() }\n';
const bitmapSite = 'import android.graphics.BitmapFactory';
export const sites = [
  ['zh', 'manwa', '', cipherSite],
  ['zh', 'manwamanhua', '', cipherSite + 'const val IMAGE_KEY = "' + key.repeat(2) + '"'],
  ['zh', 'kutoon', '', cipherSite + 'const val STATIC_KEY = "' + key + '"\nconst val WRAP_KEY = "' + wrap + '"', ['zh', 'zh-Hant']],
  ['zh', 'creativecomic', '', cipherSite, ['zh-Hant']],
  ['zh', 'boylove', '', bitmapSite],
  ['zh', 'roumanwu', '', bitmapSite],
  ['all', 'mangaball', '', '/api/v1/title/search-advanced /chapter-listing-by-title-id /api/v1/chapter-detail chapterLanguage\n' +
    'val langs = when (lang) { "zh" -> listOf("zh", "zh-cn") }', ['zh']],
  ['all', 'toonspace', '', 'apiUrl("toons") apiUrl("episodes") urlSlug viewsCount:desc\nval API_URL = "' + base + '"', ['zh']],
  ['zh', 'bakamh', 'madara', `class Site : MadaraNoAjax() {
    override val mangaSubString = "manhwa"
    override fun archiveSelector() = "article.mkjp-sr__item"
    override val archiveUrlSelector = ".mkjp-sr__title a"
    override val mangaDetailsSelectorTitle = "h1.mkjp-mh__title"
    override fun chapterListSelector() = "ul.version-chap > li"
    override val chapterUrlSelector = "a:not(:has(img))"
    override fun parsePages(document: Document): List<Page> {
      document.selectFirst(".locked")?.let { error(it.text()) }
      return super.parsePages(document)
    }
  }`],
];

// Encrypt the Flutter PNG independently of the host decoder.
const png = readFileSync(join(root, 'original.png'));
const iv = Buffer.alloc(16, 0x91);
const pageKey = Buffer.alloc(16, 0x42);
function encrypt(bytes, secret, vector = iv, padding = true) {
  const cipher = createCipheriv('aes-' + secret.length * 8 + '-cbc', secret, vector);
  cipher.setAutoPadding(padding);
  return Buffer.concat([cipher.update(bytes), cipher.final()]);
}
const prefixed = (bytes, secret) => Buffer.concat([iv, encrypt(bytes, secret)]);
const aligned = Buffer.alloc(Math.ceil(png.length / 16) * 16);
png.copy(aligned);
const manwaKey = 'my2ecret782ecret';
const digest = createHash('sha512').update('freeforccc2020reading').digest();
const pair = pageKey.toString('hex') + ':' + iv.toString('hex');
writeFileSync(join(root, 'manwa.bin'), encrypt(aligned, manwaKey, manwaKey, false));
writeFileSync(join(root, 'manwamanhua.bin'), prefixed(png, key.repeat(2)));
writeFileSync(join(root, 'cover.bin'), prefixed(png, key));
writeFileSync(join(root, 'kutoon.bin'), prefixed(png, pageKey));
writeFileSync(join(root, 'creativecomic.bin'), encrypt('data:image/png;base64,' + png.toString('base64'), pageKey));
writeFileSync(join(root, 'readers.json'), JSON.stringify({
  kutoon: prefixed(pageKey, wrap).toString('base64'),
  creativecomic: encrypt(pair, digest.subarray(0, 32), digest.subarray(15, 31)).toString('base64'),
}));
