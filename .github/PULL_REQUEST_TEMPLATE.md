## 语义变更
- 关联 Issue / 方案、裁决与理由
- 影响模块、触发条件、Before / After 和兼容性影响

## 实跑验证
- [ ] 列出运行目录、静态检查与测试命令、关键输出、用例数、耗时和未验证项
- [ ] 根目录 `make verify` 通过。规则变更已运行 `node scripts/rule-index.mjs write` 和 `node scripts/rule-index.mjs check`
- [ ] 对照 `docs/architecture/invariants.md` 核查量化护栏，附可比实测值或注明缺口

## 自查
- [ ] 契约变动已同步更新 `docs/architecture/`
- [ ] 新增回归测试在撤回业务改动后会失败，支持多工作区隔离运行
- [ ] 已检查废话注释、空壳封装、过度防御与灌水测试
- [ ] 常规开发分支未私改 `AGENTS.md`、`docs/architecture/invariants.md` 或 `LESSONS.md`

## 候选错题（可选）
- 无 / 复现证据、根因与建议的自动检查，供主控执行 `compound-lessons` 时核对
