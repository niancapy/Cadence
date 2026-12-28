import { htmlSource } from '../../keiyoushi-converter/engines/zh-templates/html-sites.mjs';
import { zhTemplates } from '../../keiyoushi-converter/engines/zh-templates/index.mjs';
export const { manifest, install } = htmlSource({
  id: 'kei.zh.komiic', name: 'Komiic', baseUrl: 'https://komiic.com', contentWarning: 'mixed',
  mirrors: ['https://komiic.cc'], preferences: [{
    key: 'chapterType', label: '章节类型', type: 'select', defaultValue: 'all',
    options: [{ value: 'all', label: '全部' }, { value: 'chapter', label: '话' }, { value: 'book', label: '卷' }],
  }],
}, zhTemplates.komiic, {}, function customize(host, create) {
  const site = create(host);
  return {
    ...site,
    async detail(path) {
      const book = await site.detail(path);
      const type = await cadence.prefs.get('chapterType');
      if (type && type !== 'all') {
        book.chapters = book.chapters.filter(ch => ch.title.endsWith(type === 'book' ? ' 卷' : ' 話'));
      }
      return book;
    },
  };
});
