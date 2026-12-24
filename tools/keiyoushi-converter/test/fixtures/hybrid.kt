class Hybrid : KeiSource() {
  override suspend fun getPopularMangaList(page: Int) = getCards(client.get("$baseUrl/popular").asJsoup())
  private fun getCards(doc: Document) = doc.toCards()
  private fun Document.toCards() = select(
    "article"
  ).map { it.toSManga() }
  private fun Element.toSManga() = SManga.create().apply { title = selectFirst("a.title")!!.text() }
  override suspend fun getSearchMangaList(page: Int, query: String, filters: FilterList): MangasPage {
    val u = baseUrl.toHttpUrl().newBuilder().addPathSegment("search").addQueryParameter("q", query).build()
    val dto = client.get(u).parseAs<Search>()
    return MangasPage(dto.data.hit.map { book -> SManga.create().apply {
      title = book.name
      url = "/book/" + book.slug
    } }, false)
  }
  override suspend fun getMangaUpdate(manga: SManga) {
    val doc = client.get(baseUrl + manga.url).asJsoup()
    return SMangaUpdate(doc.toDetails(), doc.toSChapters())
  }
  private fun Document.toDetails() = SManga.create().apply { title = selectFirst("h1")!!.text() }
  private fun Document.toSChapters() = select(".chapter").map { it.toChapter() }
  override suspend fun getPageList(chapter: SChapter) = client.get(baseUrl + chapter.url).asJsoup()
    .select(
      "img.page"
    )
    .mapIndexed { index, img -> Page(index, imageUrl = img.absUrl("data-original").ifEmpty { img.absUrl("data-file") }) }
}
