export const apiUrl = 'https://example.test/api.php/provide/vod/';
export const categories = [
  { type_id: 1, type_name: '电影' },
  { type_id: 2, type_name: '剧集' },
  { type_id: 19, type_name: '福利' },
];

export const movie = {
  vod_id: 42, type_id: 1, type_name: '电影', vod_name: '晨光',
  vod_pic: 'https://mock.invalid/poster.jpg', vod_year: '2025', vod_area: '中国',
  vod_actor: '小宇', vod_content: '第一场雪', vod_remarks: '完结',
  vod_play_from: '首页$$$线路二$$$线路三',
  vod_play_url: '未知$https://example.test/view?url=fake.mp4$$$' +
    '正片$https://mock.invalid/a.m3u8?token=a$b#次集$https://mock.invalid/b.mp4$$$' +
    '加长版$https://mock.invalid/c.mp4',
};

export const blockedRows = [
  { ...movie, vod_id: 51, type_id: '19' },
  { ...movie, vod_id: 52, type_name: '伦理片' },
  { ...movie, vod_id: 53, vod_class: '港台三级' },
  { ...movie, vod_id: 54, vod_name: '里番动漫' },
  { ...movie, vod_id: 55, vod_name: '成人' },
];

export const xml = `<?xml version="1.0"?>
<rss>
  <class><ty id="1">电影</ty><ty id="2">剧集</ty><ty id="19">福&#21033;</ty></class>
  <list page="1" pagecount="2">
    <video>
      <id>42</id><tid>1</tid><type>电影</type><name><![CDATA[晨光 <A>]]></name>
      <note>甲 &amp; 乙</note><des><![CDATA[初雪]]></des><actor>小宇</actor>
      <dl>
        <dd flag='一号'><![CDATA[第一集$https://mock.invalid/a.m3u8#第二集$https://mock.invalid/b.mp4]]></dd>
        <dd flag="备用">原声$https://mock.invalid/c.mp4?a=1&amp;b=2</dd>
      </dl>
    </video>
    <video><id>51</id><tid>19</tid><name>样本</name></video>
  </list>
</rss>`;
