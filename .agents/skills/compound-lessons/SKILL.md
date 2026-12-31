---
name: compound-lessons
description: 每轮修复或阶段合入收口时由主控复盘候选错题，执行 no-prose 下沉、验证命令收紧与僵尸规则清理。
---

# Compound Lessons

1. 对照近期 `git log` 的 fix / revert / hotfix、重复返工模块、PR、方案回执与 Worker 汇报，提取会复发的系统性根因，忽略一次性需求调整。
2. 按根因核对 [错题本](../../../LESSONS.md) 的证据。同一日期只计一次，同一修复的多份报告去重。按模板补充复现步骤、提交和 `Seen` 日期，活跃清单上限 20 条，超限先复核旧项。
3. 执行 **no-prose**。不同日期累计 `Seen >= 3×` 或 P0 优先下沉，同时检查 `AGENTS.md` 的重复文字。
   - 优先用类型、lint 或静态脚本。在隔离环境验证能拦住原错误后接入门禁，立即删除对应文字。
   - 无法静态检查时绑定具体回归测试，隔离验证先红后绿并接入门禁，将测试路径或名称归档到 PR 或方案单，移出活跃池。
   - 仅将机器无法判断的原则浓缩为一句话迁入[架构不变量](../../../docs/architecture/invariants.md)，随即移除原条目。
4. 检查 60 天未触发或主力模型换代后可能失效的僵尸规则。核验证据、现有覆盖与适用范围，清理已失效或重复项，存疑项标 `stale` 并列出理由。未经授权的变更只列建议。
5. 对照 `Makefile`、`.github/workflows/ci.yml` 和 `AGENTS.md`。新增正式门禁、补齐测试或清零历史告警后，同步收紧过时命令，保留 Go `-race`、严格 Flutter 分析及真实回环联调。规则变更先运行 `node scripts/rule-index.mjs write` 和 `node scripts/rule-index.mjs check`，再实跑根目录 `make verify`。

汇报新增、合并、下沉并删除原文的条数，附拦截证据、命令收紧情况、未验证项及建议淘汰清单。常规实现 Worker 只通过方案或汇报提交候选证据。
