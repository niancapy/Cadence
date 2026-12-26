// Sanitized drpy2 test fixtures — 100% example.test / mock.invalid domains, zero third-party real domains.

export const MXPRO_RULE_JS = `
// Standard mxpro template rule with mixed categories (sanitized)
var rule = {
  title: '极光影视 [HD]',
  模板: 'mxpro',
  host: 'https://mxpro.example.test',
  headers: {
    'User-Agent': 'MOBILE_UA',
    'Cookie': 'sid=secret_session_value',
  },
  class_name: '伦理片&电影&电视剧&动漫',
  class_url: '19&1&2&4',
  cate_exclude: '首页|留言',
  play_parse: true,
  lazy: '',
};
`;

export const SHOUTU2_OBJECT_ASSIGN_RULE_JS = `
var rule = Object.assign(muban['首图2'], {
  title: '星辰影院',
  host: 'https://shoutu2.example.test/',
  class_name: '电影&剧集',
  class_url: '1&2',
  play_parse: true,
});
`;

export const MXONE5_RULE_JS = `
var rule = {
  title: '蓝鲸点播',
  模板: 'mxone5',
  host: 'https://mxone5.example.test',
  play_parse: true,
};
`;

export const DUANSHI2_RULE_JS = `
var rule = {
  title: '云端短视',
  模板: '短视2',
  host: 'https://duanshi2.example.test',
  class_name: '电影&综艺',
  class_url: '1&3',
  play_parse: true,
};
`;

export const VFED_RULE_JS = `
var rule = {
  title: '极速影库',
  模板: 'vfed',
  host: 'https://vfed.example.test',
  class_name: '电影&动漫',
  class_url: '1&4',
  play_parse: true,
};
`;

export const CUSTOM_DIRECT_PLAY_FALSE_RULE_JS = `
var rule = {
  title: '直链测试站',
  host: 'https://direct.example.test',
  url: '/cat/fyclass-fypage.html[/cat/fyclass.html]',
  searchUrl: '/find?q=**&p=fypage',
  class_name: '纪录片&科幻',
  class_url: 'doc&scifi',
  play_parse: false,
  推荐: '*',
  一级: '.vod-card;a.title&&Text;img&&data-src||src;.badge&&Text;a.title&&href',
  二级: {
    title: 'h1.vod-title&&Text;.vod-genre&&Text',
    img: '.poster img&&data-original||src',
    desc: '.meta-year&&Text;.meta-area&&Text',
    content: '.synopsis&&Text',
    tabs: '.line-tabs span',
    lists: '.line-eps:eq(#id) a',
  },
  搜索: '*',
};
`;

export const PURE_NSFW_RULE_JS = `
var rule = {
  title: '成人伦理影院',
  模板: 'mxpro',
  host: 'https://adult.mock.invalid',
  class_name: '伦理片&福利&港台三级',
  class_url: '1&2&3',
};
`;

export const BLOCKED_RULES = Object.freeze({
  maliciousIifeHost: `
    var rule = {
      模板: 'mxpro',
      host: (() => { process.exit(1); return 'https://evil.mock.invalid'; })(),
    };
  `,
  maliciousIifeLazy: `
    var rule = {
      模板: 'mxpro',
      host: 'https://vod.example.test',
      lazy: (() => { process.exit(1); })(),
    };
  `,
  customLevel1JsHook: `
    var rule = {
      title: '钩子站',
      host: 'https://hook.example.test',
      url: '/vod/fyclass-fypage.html',
      searchUrl: '/s/**',
      一级: 'js:let html = request(input); setResult([]);',
      二级: { title: 'h1&&Text', lists: '.ep a' },
    };
  `,
  customDetailJsHook: `
    var rule = {
      模板: 'mxpro',
      host: 'https://hook.example.test',
      二级: 'js:VOD = { vod_name: "x" };',
    };
  `,
  customPreJsHook: `
    var rule = {
      模板: 'mxpro',
      host: 'https://hook.example.test',
      预处理: 'rule_fetch_params.headers.Cookie = "a=1";',
    };
  `,
  customHostJsHook: `
    var rule = {
      模板: 'mxpro',
      host: 'https://hook.example.test',
      hostJs: 'HOST = request("https://nav.example.test");',
    };
  `,
  customLazyJs: `
    var rule = {
      模板: 'mxpro',
      host: 'https://lazy.example.test',
      play_parse: true,
      lazy: 'js:input = { parse: 1, url: input };',
    };
  `,
  snifferEnabled: `
    var rule = {
      模板: 'mxpro',
      host: 'https://sniff.example.test',
      sniffer: true,
      isVideo: 'http((?!http).){26,}\\\\.(m3u8|mp4)',
    };
  `,
  externalVipParser: `
    var rule = {
      模板: 'mxpro',
      host: 'https://vip.example.test',
      parse_url: 'https://jx.mock.invalid/?url=',
    };
  `,
  catvodEsm: `
    import { _ } from 'assets://js/lib/cat.js';
    async function init(cfg) {}
    async function home() { return '{}'; }
    export function __jsEvalReturn() { return { init, home }; }
  `,
  nonDrpyJson: `{"hello": "world"}`,
  missingHost: `
    var rule = {
      模板: 'mxpro',
      title: '无域名站',
    };
  `,
  missingSelectors: `
    var rule = {
      title: '缺选择器站',
      host: 'https://incomplete.example.test',
      url: '/list/fyclass-fypage.html',
    };
  `,
  leadingExecutableJs: `
    function hijack() { return 'https://evil.mock.invalid'; }
    var rule = {
      模板: 'mxpro',
      host: 'https://vod.example.test',
    };
  `,
  protoPollution: `
    var rule = {
      模板: 'mxpro',
      host: 'https://vod.example.test',
      __proto__: { polluted: true },
    };
  `,
});

// Helper to build MacCMS player_aaaa script payloads for encrypt 0 / 1 / 2
export function buildPlayerAaaaHtml({ url, encrypt = 0, extra = '' }) {
  let encoded = url;
  if (encrypt === 1) {
    encoded = encodeURIComponent(url);
  } else if (encrypt === 2) {
    encoded = Buffer.from(encodeURIComponent(url), 'utf8').toString('base64');
  }
  const payload = JSON.stringify({
    flag: 'play',
    encrypt,
    trysee: 0,
    points: 0,
    link: '/vodplay/101-1-1.html',
    note: 'brace {test} inside string',
    url: encoded,
    url_next: '',
  });
  return `<!doctype html><html><body>${extra}<script type="text/javascript">var player_aaaa=${payload}</script></body></html>`;
}

export const MXPRO_PAGES = Object.freeze({
  'https://mxpro.example.test/': `
    <html><body>
      <ul class="navbar-items">
        <li><a href="/">首页</a></li>
        <li><a href="/hot.html">热门</a></li>
        <li><a href="/vodtype/19.html">伦理片</a></li>
        <li><a href="/vodtype/1.html">电影</a></li>
        <li><a href="/vodtype/2.html">电视剧</a></li>
      </ul>
      <div class="tab-list active">
        <a class="module-poster-item module-item" title="星际漫游" href="/voddetail/101.html">
          <img class="lazyload" data-original="https://cdn.example.test/covers/101.jpg" />
          <div class="module-poster-item-title">星际漫游</div>
          <div class="module-item-note">HD中字</div>
        </a>
        <a class="module-poster-item module-item" title="午夜伦理剧场" href="/voddetail/999.html">
          <img class="lazyload" data-original="https://cdn.example.test/covers/999.jpg" />
          <div class="module-poster-item-title">午夜伦理剧场</div>
          <div class="module-item-note">伦理片</div>
        </a>
      </div>
    </body></html>
  `,
  'https://mxpro.example.test/vodshow/1--------1---.html': `
    <html><body>
      <a class="module-poster-item module-item" title="深空回响" href="/voddetail/201.html">
        <img class="lazyload" data-original="/img/201.jpg" />
        <div class="module-item-note">更新至12集</div>
      </a>
      <a class="module-poster-item module-item" title="港台三级合集" href="/voddetail/998.html">
        <img class="lazyload" data-original="/img/998.jpg" />
        <div class="module-item-note">福利</div>
      </a>
      <div class="pagination"><div class="next"><a href="/vodshow/1--------2---.html">下一页</a></div></div>
    </body></html>
  `,
  'https://mxpro.example.test/vodshow/1--------2---.html': `
    <html><body>
      <a class="module-poster-item module-item" title="第二页影片" href="/voddetail/202.html">
        <img class="lazyload" data-original="/img/202.jpg" />
        <div class="module-item-note">全集</div>
      </a>
    </body></html>
  `,
  'https://mxpro.example.test/vodsearch/%E6%98%9F%E9%99%85----------1---.html': `
    <html><body>
      <div class="module-item">
        <div class="module-card-item-title">星际漫游</div>
        <img class="lazyload" data-original="https://cdn.example.test/covers/101.jpg" />
        <div class="module-item-note">HD中字</div>
        <a href="/voddetail/101.html">播放</a>
        <div class="module-info-item-content">科幻 冒险</div>
      </div>
      <div class="module-item">
        <div class="module-card-item-title">星际福利番</div>
        <img class="lazyload" data-original="https://cdn.example.test/covers/997.jpg" />
        <div class="module-item-note">里番</div>
        <a href="/voddetail/997.html">播放</a>
        <div class="module-info-item-content">成人</div>
      </div>
    </body></html>
  `,
  'https://mxpro.example.test/voddetail/101.html': `
    <html><body>
      <h1>星际漫游</h1>
      <div class="module-info-tag">科幻 2025</div>
      <img class="lazyload" data-original="https://cdn.example.test/covers/101.jpg" />
      <div class="module-info-item">忽略项0</div>
      <div class="module-info-item">导演：林远</div>
      <div class="module-info-item">主演：陈安 / 苏晴</div>
      <div class="module-info-item">地区：中国大陆</div>
      <div class="module-info-introduction">跨越光年的深空探索旅程。</div>
      <div class="module-tab-item">极速线路</div>
      <div class="module-tab-item">备用线路</div>
      <div class="module-play-list">
        <a href="/vodplay/101-1-1.html">第01集</a>
        <a href="/vodplay/101-1-2.html">第02集</a>
      </div>
      <div class="module-play-list">
        <a href="/vodplay/101-2-1.html">HD正片</a>
      </div>
    </body></html>
  `,
  'https://mxpro.example.test/voddetail/999.html': `
    <html><body>
      <h1>隐蔽标题电影</h1>
      <div class="module-info-tag">伦理片 2024</div>
      <img class="lazyload" data-original="https://cdn.example.test/covers/999.jpg" />
      <div class="module-info-item">x</div>
      <div class="module-info-item">导演：未知</div>
      <div class="module-info-introduction">仅限成人观看</div>
      <div class="module-tab-item">线路1</div>
      <div class="module-play-list"><a href="/vodplay/999-1-1.html">第01集</a></div>
    </body></html>
  `,
  'https://mxpro.example.test/vodplay/101-1-1.html': buildPlayerAaaaHtml({
    url: 'https://stream.example.test/hls/101/ep1/index.m3u8?v=1',
    encrypt: 2,
  }),
  'https://mxpro.example.test/vodplay/101-2-1.html': buildPlayerAaaaHtml({
    url: 'https://vip.example.test/watch/need-external-parser.html',
    encrypt: 0,
  }),
});

export const SHOUTU2_PAGES = Object.freeze({
  'https://shoutu2.example.test/list/1_1.html': `
    <html><body>
      <ul class="stui-vodlist">
        <li>
          <a href="/detail/301.html" title="首图科幻片">
            <img class="lazyload" data-original="/p/301.jpg" />
            <span class="pic-text">1080P</span>
          </a>
        </li>
      </ul>
    </body></html>
  `,
  'https://shoutu2.example.test/vodsearch/%E7%A7%91%E5%B9%BB----------1---.html': `
    <html><body>
      <ul class="stui-vodlist__media">
        <li>
          <a href="/detail/301.html" title="首图科幻片">
            <img class="lazyload" data-original="/p/301.jpg" />
            <span class="pic-text">1080P</span>
          </a>
          <p class="text-muted">2025</p>
          <p class="text-muted">剧情介绍</p>
        </li>
      </ul>
    </body></html>
  `,
  'https://shoutu2.example.test/detail/301.html': `
    <html><body>
      <div class="stui-content__thumb"><img class="lazyload" data-original="https://cdn.example.test/301.jpg" /></div>
      <div class="stui-content__detail">
        <h1 class="title">首图科幻片</h1>
        <p>年份：2025</p>
        <p>导演：张明</p>
        <p>分类：科幻</p>
        <p>状态：完结</p>
      </div>
      <div class="detail">首图模板详情简介。</div>
      <div class="stui-pannel__head"><h3>主线</h3></div>
      <ul class="stui-content__playlist">
        <li><a href="/play/301-1-1.html">正片</a></li>
      </ul>
    </body></html>
  `,
  'https://shoutu2.example.test/play/301-1-1.html': buildPlayerAaaaHtml({
    url: 'https://media.example.test/v/301/main.m3u8',
    encrypt: 1,
  }),
});

export const MXONE5_PAGES = Object.freeze({
  'https://mxone5.example.test/': `
    <html><body>
      <div class="nav-menu-items">
        <ul>
          <li><a href="/type/99.html">伦理片</a></li>
          <li><a href="/type/5.html">电影</a></li>
        </ul>
      </div>
      <div class="module-list">
        <div class="module-items">
          <div class="module-item">
            <a title="蓝鲸物语" href="/v/501.html"><img data-src="https://cdn.example.test/501.jpg" /></a>
            <div class="module-item-text">4K</div>
          </div>
        </div>
      </div>
    </body></html>
  `,
  'https://mxone5.example.test/show/5--------1---.html': `
    <html><body>
      <div class="module-items">
        <div class="module-item">
          <a title="深海来信" href="/v/502.html"><img data-src="https://cdn.example.test/502.jpg" /></a>
          <div class="module-item-text">HD</div>
        </div>
      </div>
    </body></html>
  `,
  'https://mxone5.example.test/v/501.html': `
    <html><body>
      <h1>蓝鲸物语</h1>
      <a class="tag-link">纪录片</a>
      <div class="module-item-pic"><img data-src="https://cdn.example.test/501.jpg" /></div>
      <div class="video-info-items">2025</div>
      <div class="video-info-items">海洋探索</div>
      <div class="vod_content">深海蓝鲸迁徙纪录。</div>
      <div class="module-tab-item">直连线路</div>
      <div class="module-player-list"><div class="scroll-content"><a href="/p/501-1.html">全一集</a></div></div>
    </body></html>
  `,
  'https://mxone5.example.test/p/501-1.html': buildPlayerAaaaHtml({
    url: 'https://media.example.test/mp4/whale501.mp4',
    encrypt: 0,
  }),
});

export const DUANSHI2_PAGES = Object.freeze({
  'https://duanshi2.example.test/voddetail/601.html': `
    <html><body>
      <h3 class="slide-info-title">云端奇遇</h3>
      <img class="detail-pic" data-src="https://cdn.example.test/601.jpg" />
      <div class="fraction">9.1</div>
      <div class="slide-info-remarks">HD</div>
      <div class="slide-info-remarks">2025</div>
      <div class="slide-info-remarks">大陆</div>
      <div class="slide-info"><strong>导演：</strong>李华</div>
      <div class="slide-info"><strong>主演：</strong>王磊</div>
      <div class="slide-info"><strong>类型：</strong>奇幻 冒险</div>
      <div id="height_limit">云端之上的冒险故事。</div>
      <div class="anthology wow fadeInUp animated">
        <div class="swiper-wrapper"><a>极速源</a></div>
      </div>
      <div class="anthology-list-box"><ul><li><a href="/vodplay/601-1.html">第1集</a></li></ul></div>
    </body></html>
  `,
});

export const VFED_PAGES = Object.freeze({
  'https://vfed.example.test/detail/701.html': `
    <html><body>
      <h1 class="fed-part-eone">极速战纪</h1>
      <div class="fed-list-info"><a data-original="https://cdn.example.test/701.jpg"></a></div>
      <div class="fed-deta-content">
        <ul class="fed-part-rows">
          <li>动漫</li>
          <li>2025</li>
          <li>日本</li>
          <li>连载中</li>
        </ul>
      </div>
      <div class="fed-part-esan">热血机甲番剧。</div>
      <div class="fed-drop-boxs"><ul class="fed-part-rows"><li>线路A</li><li>线路B</li></ul></div>
      <div class="fed-play-item">
        <ul><li>线路A标题</li></ul>
        <ul><li><a href="/play/701-a-1.html">第01话</a></li></ul>
      </div>
      <div class="fed-play-item">
        <ul><li>线路B标题</li></ul>
        <ul><li><a href="/play/701-b-1.html">第01话B</a></li><li><a href="/play/701-b-2.html">第02话B</a></li></ul>
      </div>
    </body></html>
  `,
});

export const DIRECT_PAGES = Object.freeze({
  'https://direct.example.test/cat/doc.html': `
    <html><body>
      <div class="vod-card">
        <a class="title" href="/item/801.html">自然纪实</a>
        <img src="https://cdn.example.test/801.jpg" />
        <span class="badge">HD</span>
      </div>
    </body></html>
  `,
  'https://direct.example.test/item/801.html': `
    <html><body>
      <h1 class="vod-title">自然纪实</h1>
      <div class="vod-genre">纪录片</div>
      <div class="poster"><img data-original="https://cdn.example.test/801.jpg" /></div>
      <div class="meta-year">2025</div>
      <div class="meta-area">全球</div>
      <div class="synopsis">高清自然生态纪录片。</div>
      <div class="line-tabs"><span>直链源</span><span>HTML播放页</span></div>
      <div class="line-eps">
        <a href="https://cdn.example.test/direct/801.m3u8">直链M3U8</a>
      </div>
      <div class="line-eps">
        <a href="/watch/801-2.html">网页MP4</a>
      </div>
    </body></html>
  `,
  'https://direct.example.test/watch/801-2.html': `
    <html><body>
      <video controls><source src="https://cdn.example.test/direct/801-2.mp4" type="video/mp4" /></video>
    </body></html>
  `,
});
