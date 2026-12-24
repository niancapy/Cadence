abstract class Zerobyw : ParsedHttpSource() {
    override fun popularMangaRequest(page: Int) = GET("$baseUrl/pc/pc/?page=$page")
    override fun popularMangaSelector() = "a[href*=/details/?kuid=]"
    override fun popularMangaNextPageSelector() = "a:contains(下一页)"
    override fun popularMangaFromElement(element: Element): SManga {
        title = element.selectFirst("h3")!!.text()
        setUrlWithoutDomain(element.absUrl("href"))
    }
    override fun searchMangaRequest(page: Int, query: String) = GET("$baseUrl/pc/pc/?keyword=$query&page=$page")
    override fun searchMangaSelector() = "a[href*=/details/?kuid=]"
    override fun chapterListSelector() = "div.grid a[href*=/view/index.php]"
    override fun pageListParse(document: Document) = document.select("#image-container img.manga-image").mapIndexed { i, img ->
        Page(i, imageUrl = img.absUrl("src"))
    }
}
