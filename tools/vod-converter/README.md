# TVBox 点播转换器

在 Cadence 根目录用 Node.js 24.2+ 或 26 运行。仅依赖 Node 内置模块和仓内的 [Spec v2 校验规则](../../shared/protocol/extension-index.v2.schema.json)。真实配置和生成物放到独立目录，主仓仅保留工具与脱敏测试。

```sh
node tools/vod-converter/cli.mjs --input ./configs --input ./sources.txt --out-dir ./out --probe-live
node tools/vod-converter/cli.mjs --verify-only ./out
node tools/vod-converter/cadence-plugin-check.mjs ./out/plugins/vod.zh.example.js
node tools/vod-converter/cli.mjs --out-dir ./out --merge-into ../cadence-extensions
node tools/vod-converter/cli.mjs --verify-only ../cadence-extensions
```

## 输入与输出

- 位置参数和可重复的 `--input` 接受文件、目录或 HTTP(S) 配置 URL。目录递归扫描 JSON、JSONC、TXT、CONF、PNG 和 JPEG。URL 列表可用 JSON 数组或每行一条 URL 的 TXT，TXT 支持空行和行首 `#` 注释。
- 解析 `sites`、`urls`、`storeHouse`。远程相对地址以最终响应 URL 为基准。本地配置可引用同目录和下级目录的配置及 drpy2 规则文件。站点 API 填公网绝对地址。完全离线运行时请同时使用本地入口、子配置和规则。
- 转换 MacCMS Type 0 XML、Type 1 JSON、Type 4、白名单 `csp_MacCMS` / `csp_AppYsV2` 公开接口，以及静态 drpy2 模板和 CSS 规则。忽略直播，跳过私有爬虫、JAR、Python、动态 JS、嗅探或依赖外部解析器的规则。原始规则仅作数据解析。
- `--out-dir`（别名 `--out`）指定空目录或新路径，默认 `dist/cadence-vod-repo/`。生成 `index.v2.json`、`plugins/*.js`、`report.json`、同内容的 `conversion-report.json` 及汇总 `conversion-report.md`。报告按原始站点、规范化去重候选、通过引擎、分级和跳过原因计数。跳过统计包含配置、线路、直播与重复项。来源用路径或 URL 的 SHA-256 前 16 位标识，报告省略密钥和请求内容。

## 探活、校验与合并

- 配置、规则与媒体请求共用逐跳公网校验。域名解析的全部地址均须通过 IPv4 / IPv6 检查，每次连接固定已检查的地址。URL 字面 IP 仅接受公网 IPv4。每次最多 5 跳、10 秒、8 MiB，并发 8，递归深度 6，配置上限 512，唯一候选上限 8192。
- `--probe-live` 补采分类和样本，运行编译后的 `getPopular(1)`、`getDetail`、`getStream`，在前两部影片各前两条线路试首集。仅收录返回 2xx 且带 HLS 清单头或 MP4 文件头的直链。drpy2 探活使用 Node 选择器子集，真实宿主联调见 [QuickJS 回环测试](../../client/test/e2e_vod_converter_quickjs_test.dart)。
- 站点名、URL、分类及样本用于分级。纯成人标记 `nsfw`，综合站含成人分类标记 `mixed`，其余标记 `safe`。本地配置可在站点提供 `categories: [{type_id, type_name}]`。非成人脚本在运行时过滤受限分类与关键词。发布前人工复核评级和授权范围。
- `--verify-only` 只读校验完整索引、可选视频子索引、唯一 ID、脚本路径、SHA-256、清单一致性和异步导出。单文件检查器打印 ID 与摘要。失败以非零状态退出。
- `--merge-into` 接受现有仓库目录或其 `index.v2.json`。先验证两份仓库，再追加视频，保留原条目、脚本和仓库元数据，同步写出 `video-index.v2.json`。重复 ID 或脚本路径冲突会中止，合并只在本地执行。

## 验证

```sh
node --test tools/vod-converter/test/*.test.mjs
make verify
```
