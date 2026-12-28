import { htmlSource } from '../../keiyoushi-converter/engines/zh-templates/html-sites.mjs';
import { zhTemplates } from '../../keiyoushi-converter/engines/zh-templates/index.mjs';
export const { manifest, install } = htmlSource({
  id: 'kei.zh.kanman', name: '看漫画', baseUrl: 'https://www.kanman.com',
}, zhTemplates.kanman, {}, function customize(host, create) {
  return {
    ...create(host),
    async pages(path) {
      const [, id, chapter] = path.match(/^\/(\d+)\/([\w-]+)\.html$/);
      const result = await host.json('/api/getchapterinfov2?comic_id=' + id + '&chapter_newid=' + chapter,
        undefined, { Referer: host.base + path, 'X-Requested-With': 'XMLHttpRequest' });
      const current = result.data?.current_chapter;
      const message = result.msg || result.message || '';
      if (current?.is_lock === 1 || /购买|付费|锁定|VIP/i.test(message)) throw host.failure('lockedChapter', '付费章节');
      if (/登录/.test(message)) throw host.failure('loginRequired', '请登录');
      if (!current?.chapter_img_list?.length) throw host.failure('parseError', '未找到章节图片');
      return current.chapter_img_list;
    },
  };
});
