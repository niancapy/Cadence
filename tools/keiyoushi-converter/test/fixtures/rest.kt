abstract class Catalog : KeiSource() {
    override suspend fun getPopularMangaList(page: Int) = client.get("$baseUrl/popular/$page").parseAs<Collection>()
    override suspend fun getSearchMangaList(page: Int, query: String): MangasPage {
        val data = client.get("$baseUrl/search/$page?q=$query").parseAs<Collection>()
        val mangas = data.books.map { book ->
            SManga.create().apply {
                title = book.name
                url = book.link
                thumbnailUrl = book.art
            }
        }
        return MangasPage(mangas, data.hasNextPage)
    }
    override suspend fun getMangaUpdate(manga: SManga): SMangaUpdate {
        val data = client.get(baseUrl + manga.url).parseAs<Book>()
        val result = manga.apply { title = data.name }
        val chapters = data.parts.map { part ->
            SChapter.create().apply {
                name = part.caption
                url = part.link
            }
        }
        return SMangaUpdate(result, chapters)
    }
    override suspend fun getPageList(chapter: SChapter): List<Page> {
        val data = client.get(baseUrl + chapter.url).parseAs<Part>()
        return data.images.mapIndexed { i, img -> Page(i, imageUrl = img.file) }
    }
}
