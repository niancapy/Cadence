# 中文漫画源构建与验收

在仓库根目录使用 Node.js 24 或更高版本。准备 Keiyoushi 源码、同一批次的 index.pb、含 video-index.v2.json 和 plugins/ 的影视仓检出目录。

```sh
node tools/zh-manga-sources/build.mjs --upstream /path/extensions-source --index-pb /path/index.pb --video-index /path/cadence-extensions/video-index.v2.json --out /path/bundle
node tools/zh-manga-sources/build.mjs --base /path/converted-zh --video-index /path/cadence-extensions/video-index.v2.json --out /path/bundle
```

两种输入任选其一。第一条调用转换器的 `--zh-only`，省略 `--index-pb` 时下载上游索引。第二条读取已有中文基础包。单独运行转换器时可传 `--langs zh,zh-Hans,zh-Hant,zh-TW,zh-HK,zh-CN`，或以 `--zh-only` 选择全部中文变体。扫描数包含 blocked 和 manual，只有通过校验的脚本进入基础包。

输出使用独立目录。构建先在同盘临时目录生成两个索引、plugins/ 和 manifest-summary.json，两个转换器的 `--verify-only` 都通过后才替换旧包并清除过期脚本和旧验收报告。影视索引必须有 33 条中文视频记录，所有脚本按原 SHA-256 检查。Git 自动检出 CRLF 时仅接受还原 LF 后摘要完全一致的文件。

## 手写模块

每个源使用一个 `sources/*.js` ES 模块，构建器按文件名顺序加载。可用 `--sources DIR` 指定测试目录。导出完整 Spec v2.1 漫画清单 `manifest` 及独立函数 `install`。构建器序列化函数体并在 QuickJS 调用，函数只能依赖局部定义、标准 JS 和宿主 SDK。示例展示导出结构，站点实现需在函数体内定义对应方法。

```js
export const manifest = {
  schemaVersion: 2, id: 'kei.zh.example', name: '示例', mediaType: 'comic',
  version: '1.0.0', lang: 'zh', nsfw: false, contentWarning: 'safe',
  baseUrl: 'https://example.org', capabilities: ['search', 'detail', 'pages'],
};
export function install() {
  // 在此定义异步 search、getDetail、getChapterPages。
  Object.assign(globalThis, { search, getDetail, getChapterPages });
}
```

- 已发布源原样保留完整 `kei.zh.*` 或中文变体 ID，包括历史数字后缀。相同 ID 覆盖基础包，新增源分配唯一 ID。两个手写模块使用同一 ID 会终止构建。升级脚本同步递增 version。
- 在调用方法时读取 `cadence.source.baseUrl` 和 `await cadence.prefs.get(key)`。声明 lazyPages 时导出异步 `resolvePageUrl(comicId, chapterId, pageToken)`，页表使用本地 token。锁章、登录和验证分别抛出 `cadence.error` 对应错误。字段约束见[扩展规范](../../docs/architecture/subsystems/extension-spec-v2.md)。
- 每个手写模块配套 `fixtures/<id>.json` 和离线测试。夹具使用相对路径、匿名 HTML 或 JSON 响应、预期卡片、章节和页表。删除账号、Cookie、令牌、签名、个人信息及真实图片。测试覆盖正常流程与异常边界。
- 执行 `node --test tools/keiyoushi-converter/test/*.test.mjs tools/zh-manga-sources/test/*.test.mjs`。同时设置 CADENCE_ZH_UPSTREAM 和 CADENCE_ZH_INDEX_PB 可对 b7e8d357b1ed 快照逐包核对 139 包、157 源。

Comico.moe 简繁体共用页表逻辑。仅当站点代理返回 500、502、503 或 504，且站点明确提供 Atsu 公开章节时，才向 Atsu 请求页表。图片 Referer 仅用于 `cdn.atsu.moe`。登录、锁章、站点挑战和受保护页表均不触发切换。

## 真实宿主验收

在 client/ 准备好 Flutter 依赖和 QuickJS 测试环境后，从根目录运行：

```sh
node tools/zh-manga-sources/verify-live.mjs --out /path/bundle --region CN
```

region 填实际测试网络区域，可省略。命令在副本上设置 CADENCE_LIVE_ZH_AUDIT=1 和 CADENCE_ZH_BUNDLE，普通 Flutter 测试直接返回。逐源校验声明式 CSS、热门、最新、搜索、详情、章节和首图。Wave 1 宿主通过同一 QuickJS 上下文中的页表桥接调用 resolvePageUrl。JSON 与 Markdown 报告仅记录 ID、阶段、计数、像素和错误类别。

最高通过阶段依次为 catalog、detail、pages、first_image。无有效列表时清除旧 verified。回填脚本清单、摘要和索引后再次双重校验。以 verification-report.json 和 verification-report.md 判断逐站结果，测试进程退出成功只说明验收流程执行完毕。
