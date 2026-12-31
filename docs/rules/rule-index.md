---
title: 规则索引维护
paths:
  - "docs/rules/**"
  - "docs/architecture/**"
  - "scripts/rule-index.mjs"
  - "scripts/rule-index.test.mjs"
---

# 规则索引

改动前在仓库根目录运行 `node scripts/rule-index.mjs for <路径…>`，可同时传入多个文件或目录。结果列出命中的规则，末尾单列按主题查阅的文档。完整列表见 [INDEX.json](INDEX.json)。

- `node scripts/rule-index.mjs for --diff` 查询暂存、未暂存与未跟踪文件（排除忽略项）。追加基准如 `origin/main` 时仅查 `origin/main...HEAD`。两种方式均排除删除项，无变更时静默成功。
- 递归扫描 `docs/rules/` 和 `docs/architecture/`（含 `subsystems/`），按统一为 `/` 的相对路径以 UTF-8 字节序排序。规则文件头用 `---` 包围 YAML，必填 `title` 及 `paths` 或 `applies_to`，两种路径字段合并去重。架构文档未声明路径字段时跳过，缺标题时取文件名。路径支持带引号的逐行列表或行内数组，`paths: []` 表示按主题查阅。
- `server/**` 匹配目录本身和后代，`**/*_test.go` 匹配任意层级的 Go 测试，不含斜杠的 `*.test.*` 只看文件名。
- 修改规则头后运行 `node scripts/rule-index.mjs write` 和 `node scripts/rule-index.mjs check`，提交生成的索引。用 `node scripts/rule-index.mjs for client/lib/core/plugin server/internal/hub` 核对插件与同步规则。
- 修改路由脚本时，运行 `node --test scripts/rule-index.test.mjs` 检查目录、文件名、路径别名、子系统排序、Git 差异、Windows 换行及过期索引。
