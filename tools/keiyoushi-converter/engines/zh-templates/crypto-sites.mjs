export function copyComics({ config, json, request }) {
  async function api(path) {
    const headers = config.desktop ? { platform: '1', version: '2026.10.16' } : {};
    const response = await json(config.api + path, undefined, headers);
    if (response.code !== 200) throw Error('Comic API error');
    return response.results;
  }

  return {
    async list(mode, page, keyword) {
      const path = keyword.trim()
        ? 'search/comic?platform=1&q=' + encodeURIComponent(keyword.trim()) + '&q_type='
        : 'comics?' + (config.desktop ? '' : 'free_type=1&') + 'ordering=' + (mode === 'popular' ? '-popular' : '-datetime_updated');
      const { list, total, offset } = await api(path + '&limit=30&offset=' + (page - 1) * 30);
      const rows = list.map(book => ({ title: book.name, cover: book.cover, url: '/comic/' + book.path_word }));
      return { rows, hasNextPage: offset + rows.length < total };
    },
    async detail(path) {
      const id = path.match(/^\/comic\/([^/?]+)$/)[1];
      const { comic, groups } = await api('comic2/' + id + '?platform=1');
      const chapters = [];
      for (const group of Object.values(groups)) {
        const batch = [];
        const route = 'comic/' + id + '/group/' + encodeURIComponent(group.path_word) + '/chapters?limit=500&offset=';
        while (true) {
          const { list, total } = await api(route + batch.length);
          batch.push(...list);
          if (!list.length || batch.length >= total) break;
        }
        for (const chapter of batch.reverse()) {
          chapters.push({ url: path + '/chapter/' + chapter.uuid,
            title: group.path_word === 'default' ? chapter.name : group.name + '：' + chapter.name });
        }
      }
      return { title: comic.name, cover: config.desktop ? comic.cover?.replace(/\.\d+x\d+\.\w+$/, '') : comic.cover,
        author: comic.author?.map(tag => tag.name).join(', '), desc: comic.brief, chapters };
    },
    async pages(path) {
      if (!config.desktop) {
        const result = await api(path.slice(1) + '?platform=1');
        if (result.is_lock) throw Error('Locked chapter');
        return result.chapter.contents.map(image => image.url);
      }
      const { body } = await request(path, undefined, { 'User-Agent': config.desktop });
      const key = body.match(/var cct\s*=\s*'([^']+)'/)[1];
      const content = body.match(/var contentKey\s*=\s*'([^']+)'/)[1];
      const images = await cadence.crypto.aesDecrypt({
        cipher: 'CBC', key, iv: content.slice(0, 16), ciphertext: content.slice(16), inputEncoding: 'hex',
      });
      return JSON.parse(images).map(image => image.url);
    },
  };
}

export function encryptedParams({ config, request, json, html, cards, details }) {
  return {
    async list(mode, page, keyword) {
      const query = encodeURIComponent(keyword.trim());
      if (config.items) {
        const rank = mode === 'latest' ? 'update' : 'top';
        const path = query ? '/index.php/search?key=' + query : '/custom/' + rank + (page > 1 ? '/page/' + page : '');
        const doc = await html(path);
        const { rows } = await cards(doc, mode);
        return { rows, hasNextPage: !!await doc.selectFirst('a[href$="/page/' + (page + 1) + '"]') };
      }
      const order = mode === 'latest' ? 'update' : 'views';
      const path = query ? '/search?q=' + query + '&format=json&page=' + page : '/category/order/' + order + '/page/' + page + '?format=json';
      const result = await json(path, undefined, { 'X-Requested-With': 'XMLHttpRequest' });
      const rows = result.rows.map(book => ({ title: book.name, url: book.url, cover: book.image }));
      return { rows, hasNextPage: result.has_more };
    },
    async detail(path) {
      const result = await details(await html(path), path);
      result.chapters.reverse();
      return result;
    },
    async pages(path) {
      const { body } = await request(path);
      const encoded = body.match(/\bparams\s*=\s*'([^']+)'/)[1].replace(/\\\//g, '/');
      // The first 16 bytes are a binary IV. A zero XOR transcodes Base64 to hex without UTF-8 loss.
      const hex = await cadence.crypto.xorBytes({ data: encoded, dataEncoding: 'base64', key: '00', keyEncoding: 'hex', outputEncoding: 'hex' });
      const result = JSON.parse(await cadence.crypto.aesDecrypt({
        cipher: 'CBC', key: config.key, iv: hex.slice(0, 32), ivEncoding: 'hex',
        ciphertext: hex.slice(32), inputEncoding: 'hex',
      }));
      if (!config.items) return result.chapter_images;
      return result.images.map(url => url.startsWith('/') ? 'https://img1.baipiaoguai.org' + url : url);
    },
  };
}

export function miaoqu({ base, html, text, image, headers, config }) {
  return {
    async list(mode, page, keyword) {
      const route = mode === 'search' ? '/search/' + encodeURIComponent(keyword) + '/'
        : '/category/order/' + (mode === 'popular' ? 'hits' : 'addtime') + '/page/';
      const doc = await html(route + page);
      if (await doc.selectFirst('#code-div')) throw Error('Verification required');
      const rows = [];
      for (const item of await doc.select('#mangawrap > *')) {
        const link = await item.selectFirst('a[style]');
        const cover = link.attr('style').match(/url\(\s*['"]?([^'")]+)/)[1];
        rows.push({ url: link.attr('href'), title: await text(item, '.manga-name'), cover });
      }
      const next = (await doc.selectFirst('#next'))?.attr('href');
      return { rows, hasNextPage: !!next && next.split('/').pop() !== String(page) };
    },
    async detail(path) {
      const doc = await html(base.replace('//www.', '//m.') + path);
      const chapters = (await doc.select('ul.list > li a')).map(a => ({ title: a.text(), url: a.attr('href').replace(/^\/index\.php/, '') }));
      return {
        title: await text(doc, '.infobox .title'), cover: image(await doc.selectFirst('.infobox img')),
        desc: await text(doc, '.text'), chapters: chapters.reverse(),
      };
    },
    async pages(path) {
      // The reader can return the complete document with status 500.
      const { status, body } = await cadence.http.get(base + path, { headers });
      if (status !== 200 && status !== 500) throw Error('HTTP ' + status);
      const key = config.keys[path.match(/(\d)(?:\.html)?$/)[1]];
      const data = body.match(/var DATA='([^']+)'/)[1].replace(/\s/g, '');
      const inner = await cadence.crypto.xorBytes({ key, data: data.padEnd(Math.ceil(data.length / 4) * 4, '=') });
      return JSON.parse(await cadence.crypto.base64UrlDecode(inner)).map(img => img.url);
    },
  };
}
