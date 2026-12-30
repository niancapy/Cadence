---
title: Orca 多 Worker 协作契约
paths:
  - "AGENTS.md"
  - "LESSONS.md"
  - "REVIEW.md"
  - "docs/plans/**"
  - "docs/architecture/invariants.md"
  - ".agents/skills/**"
  - ".github/PULL_REQUEST_TEMPLATE.md"
---

# Orca 多 Worker 协作契约

## 角色与边界
- **主控（Antigravity）** 与用户对齐需求，核对源码、官方文档或最小实验，在方案中给出 `Adopt / Adapt / Reject / Ask` 裁决。先确定跨模块接口和验收命令，再按互不重叠的文件范围拆分任务，跟踪 Orca Items，负责集成与汇报。
- **实现 Worker（Codex）** 通过 `orca orchestration worker-start --worktree new-child --agent codex` 在隔离工作树施工。仅改分配文件，越界前报告原因。常规开发对 `AGENTS.md`、`docs/architecture/invariants.md`、`LESSONS.md` 只读，在方案回执或 `worker_done` 附 Before/After、实跑结果、未验证项和候选错题证据。
- **独立 Review Worker** 在高风险或跨模块改动合入 `main` 前另起干净上下文，按 [REVIEW.md](../../REVIEW.md) 审阅 P0/P1 和 AI Slop。实现者自查不能代替独立审阅。

## 合入与维护
- 主控复用同一任务线的 Worker 时优先用 `orca orchestration send --to dispatch:<id>`，按服务并发上限控量。工作树共享 stash，暂存进度用本分支 WIP 提交。
- 集成后实跑 `make verify`。每轮修复或阶段合入收口由主控执行 [compound-lessons](../../.agents/skills/compound-lessons/SKILL.md)，按 `no-prose` 处理重复错题、收紧验证命令并清理过时规则。
- 周期维护按需执行 [repo-hygiene](../../.agents/skills/repo-hygiene/SKILL.md) 的一个子模式。仅在授权范围内处理低风险项，中高风险项提供证据并等待确认。

## 脚手架反馈
主控汇总可复现问题，经授权后在共享群「脚手架使用」向 Miya 反馈。先在上游 `orca` 分支验证并同步项目负责人，再将通用改进提议给上游 `main`。
