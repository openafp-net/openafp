# 维护控制：迁移回滚退役已移除

> English: [MAINTENANCE_CONTROLS.md](MAINTENANCE_CONTROLS.md)

`openafp upgrade` 把 `openafp-maintenance` 装在节点的 `releases/<版本>/` 目录里，不在 `bin/` 里，所以通常不在 `PATH` 上；节点打印的命令都写了完整路径，下面的示例只写命令名。

原有 admission、外部 guard、租约回收和状态集搬迁流程见英文完整版；恢复限制见[恢复说明](CONTROLLED_RECOVERY_CN.md)。

`openafp-maintenance state-set-retire-rollback` 在 0.83.x 之后（v0.84.0）已移除，现在只回一行，说出 0.83.x 的程序。追加成员用 `state-set-append-member`（或 `openafp a2a on`），不用先退役（见[运行拓扑](OPERATIONS_READINESS_CN.md#5-离线任务库诊断不自动修库)）。从旧 schema 迁移来的状态集，不管退役过没有，这个版本的追加、回滚、搬迁和启动都会在改动任何东西之前拒绝；这样的状态集只来自 v0.84.0 之前的版本。
