---
name: repo-hygiene
description: Cadence 周期维护或排查构建变慢、测试不稳、冗余代码与性能回退时使用。每次只运行一个指定子模式。
---

# repo-hygiene

先明确本次子模式与检查范围。记录分支、工具版本、缓存条件和改前基线，对照 [量化护栏](../../../docs/architecture/invariants.md)。使用隔离工作树、临时数据与动态回环端口，严禁连接生产库。

## 子模式
- **`tool-speed`**。先计时根目录 `make verify`，再分测 `make test-server`、`make test-plugins`、`make e2e-smoke`、`make test-client`。对比 CI 记录，定位构建、依赖下载、静态分析或测试瓶颈，评估缓存或安全并行的收益。保留 Go race、严格分析和全部联调。
- **`test-purge`**。记录全量及 CI 耗时，按 [测试规范](../../../docs/rules/test-standards.md) 复跑可疑用例。例如根目录 `go -C server test -race -count=3 ./internal/hub`，或在 `client/` 重跑 `flutter test --no-pub test/e2e_comic_sync_wiring_test.dart`。排查端口、时序和共享状态，证明替代断言能拦截原缺陷后再清理重复测试，禁止跳过或削弱断言。
- **`slop-audit`**。按 [REVIEW.md](../../../REVIEW.md) 检查指定目录的废话注释、空壳封装、死代码、过度防御和灌水测试。核对调用方与错误语义，保留鉴权、输入校验、资源释放和回滚。
- **`deep-perf`**。围绕指定模块提出可证伪的性能假设，例如房间广播重复序列化、QuickJS 重复解析或漫画预取重复请求。在相同输入下用 Go profile、Flutter DevTools 或确定性操作计数定位成本，附代码位置与测量结果。

## 交付
按收益和风险（Low / Medium / High）排序。仅在授权范围内直接处理 Low 项，Medium / High 只交证据和方案，待确认再改。改后实跑 `make verify`，提供同条件 Before / After、复现命令、未验证项和风险。缺少可比数据时明确标注，不宣称提速。

**错题提醒（非阻断）**：汇报时统计 `LESSONS.md` 活跃条目，达到 18 条提醒接近上限，达到 20 条提醒清理。列出超过 30 天仍未下沉为 Lint 或绑定回归测试的条目。仅提示，不影响 CI。
