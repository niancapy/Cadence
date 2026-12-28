export const manifest = {
  schemaVersion: 2, mediaType: 'comic', name: 'CODA', version: '2.0.0',
  id: 'kei.zh.coda.8219519613124175514', lang: 'zh',
  baseUrl: 'https://coda-cj.jp', nsfw: false, contentWarning: 'safe',
  capabilities: ['popular', 'search', 'detail', 'pages'],
};

export function install() {
  const titles = [
    "漫画家勇士啊 快站起来！消灭盗版的战斗刚刚开始！",
    "ノラガミ STOP! 盗版",
    "違法サイトと×野郎",
    "高岭之兰 STOP! 盗版篇",
    "プリプリちぃちゃん!! ~STOP! 盗版漫画~",
    "なんと！でんぢゃらすじーさん 偷窃行为不可取篇",
    "トリニティセブン 违法行为与非法阅读",
    "尼采老师 领悟世代降临便利店 绝对不行",
    "ミタマセキュ霊ティ 特别篇《盗版恶灵给我走开》",
    "ドロ刑",
    "GALS!! STOP!! 盗版",
    "金田一少年外传 特别篇 盗版网站杀人事件（使用盗版网站等于间接谋杀漫画家）",
    "STOP! 盗版 让我们捍卫自己的未来",
    "ボクらのラブを正しく応援★",
    "ケロロ軍曹 让我来教你如何侵略",
    "重版出来！ ABJ这是什么？"
  ];
  function card(id) {
    return { mediaId: id, title: titles[Number(id) - 1],
      cover: cadence.source.baseUrl + '/closed-assets/img/manga_thumb_' + id.padStart(2, '0') + '.jpg' };
  }
  globalThis.search = async (query, page = 1) => ({
    items: page === 1 ? titles.map((_, i) => card(String(i + 1))).filter(item => item.title.includes(query)) : [],
    hasNextPage: false,
  });
  globalThis.getPopular = async page => globalThis.search('', page);
  globalThis.getDetail = async id => ({
    ...card(id), desc: '', chapters: [{ chapter_id: id, index: 0, title: card(id).title }],
  });
  globalThis.getChapterPages = async (_, id) => {
    if (!titles[Number(id) - 1]) throw cadence.error('parseError');
    return { pages: Array.from({ length: id === '16' ? 3 : 4 }, (_, index) => ({
      index, url: cadence.source.baseUrl + '/closed-assets/img/manga' + Number(id) + '_' + (index + 1) + '_cn.jpg',
    })) };
  };
}
