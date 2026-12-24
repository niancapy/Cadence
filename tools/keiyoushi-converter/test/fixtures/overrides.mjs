import { readFileSync } from 'node:fs';

const parsed = readFileSync(new URL('parsed.kt', import.meta.url), 'utf8');
const referer = 'add("Referer", "$baseUrl/read/")';
const chinese = parsed.replace('class Library', 'class 图书馆');
const factory = 'class LibraryFactory : SourceFactory {\n    override fun createSources() = listOf(Library())\n';
const library = parsed.replace('abstract class', 'private class');
const preview = 'super.headersBuilder().apply { add("Referer", "$baseUrl/preview/") }';
const withBuilder = declaration => ['', parsed.replace('override fun headersBuilder() = super.headersBuilder().' + referer, declaration)];
const previewType = 'class Preview : PreviewClient() { override fun headersBuilder() = ' + preview + ' }';
const previewRequest = 'return GET(page.url, Preview().headersBuilder().build())';
const withPreview = member => ['', withBuilder(member)[1] +
  '\nopen class PreviewClient { open fun headersBuilder() = Headers.Builder() }'];
const direct = 'doc.select("img.page").mapIndexed { i, node -> Page(i, imageUrl = node.absUrl("data-file")) }';
const joined = direct.replace('node.absUrl("data-file")', '"https://cdn.example/" + node.attr("data-id") + ".jpg"');
const helper = 'private fun pageListParse(doc: Document) = ' + direct;
const theme = code => ['mangathemesia', 'override val searchQueryParameter = "term"\n' + code];

// Both the Node host and Flutter's loopback repository convert these Kotlin declarations.
export const overrideSites = {
  inherited: withBuilder(''),
  privatehelper: withBuilder('private fun headersBuilder(page: Page) = ' + preview +
    '\n    fun preview(page: Page) = GET(page.url, headersBuilder(page).build())'),
  localhelper: withBuilder(`fun preview(page: Page): Request {
        fun headersBuilder() = ${preview}
        return GET(page.url, headersBuilder().build())
    }`),
  realoverride: withBuilder('override fun headersBuilder() = ' + preview),
  localpreview: withPreview(`fun preview(page: Page): Request { ${previewType}\n        ${previewRequest} }`),
  nestedpreview: withPreview(`private ${previewType}\n    fun preview(page: Page): Request { ${previewRequest} }`),
  objectpreview: withPreview(`private ${previewType.replace('class', 'object')}
    fun preview(page: Page): Request { ${previewRequest.replace('Preview()', 'Preview')} }`),
  overload: theme('override fun pageListParse(response: Response) = pageListParse(response.asJsoup()).drop(1)\n' + helper),
  complexhelper: theme('override fun pageListParse(response: Response) = ' + joined.replace('doc.', 'response.asJsoup().') + '\n' + helper),
  modifier: theme('override final fun pageListParse(doc: Document) = ' +
    direct.replace('node.absUrl("data-file")', 'node.absUrl("data-file").ifEmpty { node.absUrl("src") }')),
  backticks: theme('override fun `pageListParse`(doc: Document) = ' + joined),
  directattr: theme('protected override final fun `pageListParse`(doc: Document) = ' +
    direct.replace('node.absUrl("data-file")', 'node.attr("abs:data-file")')),
  directabs: theme('override open fun pageListParse(doc: Document): List<Page> { return ' + direct + ' }'),
  refdirect: ['', parsed],
  refchinese: ['', chinese],
  refjapanese: ['', parsed.replace('class Library', 'class ライブラリ')],
  refescaped: ['', parsed.replace('class Library', 'class `图书 馆`')],
  reffactoryouter: ['', factory + '}\n' + library],
  reffactory: ['', factory + library + '\n}'],
  refchineseconditional: ['', chinese.replace(referer, referer + '.apply { if (mobile) add("User-Agent", "mobile") }')],
  refconflict: ['', parsed + '\nclass Other : ParsedHttpSource() { override fun headersBuilder() = super.headersBuilder() }'],
  refchain: ['', parsed.replace(referer, referer + '.add("Accept", "text/html")')],
  refapply: ['', parsed.replace(referer, 'apply {\n' + referer + '\nset("Accept", "text/html")\n}')],
  refconditional: ['', parsed.replace(referer, referer + '.apply { if (mobile) set("User-Agent", "Mobile") }')],
};
