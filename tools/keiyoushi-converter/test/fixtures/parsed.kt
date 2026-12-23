abstract class Library : ParsedHttpSource() {
    override fun popularMangaRequest(page: Int) = GET("$baseUrl/top/$page")
    override fun popularMangaSelector() = "article"
    override fun popularMangaFromElement(element: Element): SManga {
        val link = element.selectFirst("a.title")!!
        title = element.selectFirst("a.title")!!.text()
        setUrlWithoutDomain(link.absUrl("href"))
    }
    override fun latestUpdatesRequest(page: Int) = GET("$baseUrl/new/$page")
    override fun latestUpdatesSelector() = "article.new"
    override fun searchMangaRequest(page: Int, query: String) = GET("$baseUrl/find?q=$query&p=$page")
    override fun searchMangaSelector() = "article.hit"
    override fun chapterListSelector() = ".chapter"
    override fun pageListParse(document: Document) = document.select("img.page").mapIndexed { i, img ->
        Page(i, imageUrl = img.absUrl("data-file"))
    }
    override fun headersBuilder() = super.headersBuilder().add("Referer", "$baseUrl/read/")
}
