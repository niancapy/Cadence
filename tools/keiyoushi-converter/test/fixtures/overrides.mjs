import { readFileSync } from 'node:fs';

const parsed = readFileSync(new URL('parsed.kt', import.meta.url), 'utf8');
const referer = 'add("Referer", "$baseUrl/read/")';
const direct = 'doc.select("img.page").mapIndexed { i, node -> Page(i, imageUrl = node.absUrl("data-file")) }';
const joined = direct.replace('node.absUrl("data-file")', '"https://cdn.example/" + node.attr("data-id") + ".jpg"');
const helper = 'private fun pageListParse(doc: Document) = ' + direct;
const theme = code => ['mangathemesia', 'override val searchQueryParameter = "term"\n' + code];

// Both the Node host and Flutter's loopback repository convert these Kotlin declarations.
export const overrideSites = {
  overload: theme('override fun pageListParse(response: Response) = pageListParse(response.asJsoup()).drop(1)\n' + helper),
  complexhelper: theme('override fun pageListParse(response: Response) = ' + joined.replace('doc.', 'response.asJsoup().') + '\n' + helper),
  modifier: theme('override final fun pageListParse(doc: Document) = ' +
    direct.replace('node.absUrl("data-file")', 'node.absUrl("data-file").ifEmpty { node.absUrl("src") }')),
  backticks: theme('override fun `pageListParse`(doc: Document) = ' + joined),
  directattr: theme('protected override final fun `pageListParse`(doc: Document) = ' +
    direct.replace('node.absUrl("data-file")', 'node.attr("abs:data-file")')),
  directabs: theme('override open fun pageListParse(doc: Document): List<Page> { return ' + direct + ' }'),
  refdirect: ['', parsed],
  refchain: ['', parsed.replace(referer, referer + '.add("Accept", "text/html")')],
  refapply: ['', parsed.replace(referer, 'apply {\n' + referer + '\nset("Accept", "text/html")\n}')],
  refconditional: ['', parsed.replace(referer, referer + '.apply { if (mobile) set("User-Agent", "Mobile") }')],
};
