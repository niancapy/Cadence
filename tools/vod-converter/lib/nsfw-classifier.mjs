export const adult = /伦理|倫理|福利|三级|三級|成人|里番|裏番|情色|无码|無碼|有码|有碼|麻豆|18\+|AV女优|AV女優|色情|写真|寫真|热舞|熱舞|擦边|擦邊|两性|兩性|偷拍|自拍|约炮|約炮|情欲|情慾|黄片|黃片|爆乳|人妻|乱伦|亂倫|\bjav\b|porn|hentai|adult|nsfw|xxx/i;

export function classifySiteNsfw({ name, url = '', categories = [], sampleTitles = [] }) {
  const blocked = new Set();
  let total = 0;
  let hits = 0;
  for (const category of categories) {
    const title = typeof category === 'string' ? category : category?.type_name ?? category?.name;
    if (typeof title !== 'string' || !title.trim()) continue;
    total++;
    if (!adult.test(title)) continue;
    hits++;
    const id = category.type_id ?? category.id;
    if (id != null && String(id).trim()) blocked.add(String(id).trim());
  }
  const nsfw = adult.test(name) || adult.test(decodeURIComponent(url)) || (total > 0 && hits * 2 >= total);
  const mixed = hits > 0 || sampleTitles.some(title => adult.test(title));
  return {
    nsfw, contentWarning: nsfw ? 'nsfw' : mixed ? 'mixed' : 'safe',
    blockedCategoryIds: [...blocked], blockedCategoryPattern: adult.source,
  };
}
