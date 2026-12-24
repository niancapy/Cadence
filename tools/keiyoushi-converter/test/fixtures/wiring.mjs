import assert from 'node:assert/strict';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { buildRepo } from '../../cli.mjs';

// The Flutter test owns the temporary directory and serves the unmodified output.
const [, , root, baseUrl] = process.argv;
const dated = 'override val chapterDateFormat = SimpleDateFormat("dd/MM/yyyy")';
const sites = ['v11', 'v12'].includes(process.argv[4]) ? (await import(`./${process.argv[4]}.mjs`)).sites : [
  ['en', 'madara', 'madara', dated],
  ['en', 'mangathemesia', 'mangathemesia', dated],
  ['zh', 'mccms', 'mccms', 'class Site : MCCMS() { val api = listOf("/api/data/pic?cid=", "/api/data/comicinfo?cid=") }'],
  ['en', 'mangadex', '', 'const val API_URL = "https://api.example"\nval routes = listOf("/at-home/server/", "availableTranslatedLanguage[]", "/feed")'],
  ['en', 'parsed', '', readFileSync(new URL('parsed.kt', import.meta.url))],
];
const extensions = sites.map(([lang, slug, theme, code, languages = [lang]]) => {
  const dir = join(root, 'src', lang, slug);
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, 'build.gradle.kts'), theme ? `keiyoushi { theme = "${theme}" }` : 'keiyoushi {}');
  writeFileSync(join(dir, 'Site.kt'), code);
  return {
    pkg: `eu.kanade.tachiyomi.extension.${lang}.${slug}`, version: '1.6.1', nsfw: false, contentWarning: 'safe',
    sources: languages.map((language, i) => ({
      id: String(9007199254740993n + BigInt(i)), name: lang === 'zh' ? '中文漫画' : slug, lang: language, baseUrl,
    })),
  };
});
const report = buildRepo({ root, out: join(root, 'out'), index: { extensions }, commit: 'a'.repeat(40) });
const expectedManual = process.argv[4] === 'v11' ? 7 : 0;
assert.equal(report.stats.passed, extensions.flatMap(ext => ext.sources).length - expectedManual, JSON.stringify(report.rows));
