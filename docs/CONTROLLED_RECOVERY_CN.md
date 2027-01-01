# 受控恢复：迁移回滚退役已移除

> English: [CONTROLLED_RECOVERY.md](CONTROLLED_RECOVERY.md)

执行不确定性、结果重投、完整恢复包、损坏诊断及 CLI 凭据流程见英文完整版。这些都是本机操作工具，不是远程能力，也不授权操作其他节点。

`openafp-maintenance state-set-retire-rollback` 在 0.83.x 之后（v0.84.0）已移除，一起移除的还有读从旧存储迁移来的状态集的代码。现在它只回一行，说出 0.83.x 的程序。还记着那次迁移的状态集，不管退役过（清单版本 2）没有，这个版本都拒绝：`state-set-rollback` 在准备或改动任何东西之前就拒绝，节点也不启动。这样的状态集只来自 v0.84.0 之前的版本。重定过基准的状态集没有可回滚的迁移：它的备份是现行库的拷贝。

`state-set-rollback` 的完整检查和步骤见[英文恢复文档](CONTROLLED_RECOVERY.md#matched-recovery-bundle)。
