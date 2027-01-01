# 运维日志与指标兼容性

AFP、任务投递与结果协调、网关、tasks-service 和 Watcher 使用 `internal/logsafe` 格式化动态日志字段。自 2026-11-13 起，P2P 层（`pkg/network`）与网关 HTTP 路由（`pkg/gateway`）也采用该格式。旧 P2P 处理器曾在信任检查前原样记录对端提供的消息类型和 ID，换行符可能被误读为本节点另写的一条日志。现在由 AFP 处理器的 `event=request_started` 记录请求，P2P 不再输出该消息横幅。其他节点发来的、没有被放行的请求超过每分钟的记录上限（总共 120 个，同一节点 30 个）时，不再写这一行：之后放行的请求在 `request_completed` 行带上 `method` 和 `peer_id`，其余的由 `event=requests_not_logged` 计数。这次变更仅影响观测数据，消息正文、签名、授权和持久化结果仍遵循原协议。

## 日志值

- 简单标识符和数字保持原样，如 `delivery_id=abc-123 count=2`。包含空白、控制字符、引号、反斜杠或等号的值按 Go 引号字符串格式编码。如 `error="connection refused"`，值内换行写成 `\n`。CR、LF、NUL、ANSI 转义符、Unicode 行或段分隔符和不可打印的方向控制字符不会在运维或审计日志里产生另一行。
- 每个动态值在编码前按 UTF-8 字符边界截取，限 1024 字节，截断时附加 `...[truncated]`。后面的投递 ID、关联 ID 等字段仍会输出。这个上限约束日志输出，无法约束任意 `error` 或 `Stringer` 实现在生成字符串时分配的内存。
- 原先的 `%q` 字段在限长内保持原有引号形式。审计字段按键排序。解析器须识别引号内的空格；完整值可用 Go 的字符串反转义规则还原。调用方仍负责排除令牌、Authorization 标头及任务结果正文，格式化器不检测秘密。
- 网关记录收到的 `system/notify` 或 `task/run` 时仅写 `from=`、`message_id=`、`bytes=`。通知正文在 `logs/notify.log`，任务提示在任务存储中。过去正文里的日志样例会误中运维检索。执行调用格式为 `[exec] capability= from= command= args=<count> outcome= duration_ms=`；只记命令名称和参数个数，避免泄露参数中的秘密。

### 文件位置、轮转与监听状态

`openafp init` 创建的节点在 `<node>/logs/` 保存以下文件。

| 文件 | 内容与保留规则 |
| --- | --- |
| `gateway.log`、`agent.log`、`tasks-service.log`、`watcher.log` | `openafp-launch --log` 写入各服务输出。启动时和之后每分钟检查，满 10 MB 就另起新文件，之前那一份改名为 `<name>.log.<UTC 时间>` 永久保留。 |
| `gateway-<YYYY-MM-DD>.log`、`tasks-service-<YYYY-MM-DD>.log` | 对应服务的相同日志，跨本地午夜后的第一行切换到新文件，每天的文件都永久保留（2026-12-21 以前只留最近 14 天）。2026-10-16 以前，sidecar 会写入网关的按日文件，旧档中的 `[tasks]`、`[runtime-delivery]` 可能来自任一进程。两个进程用同一套投递存储，所以 `[runtime-delivery]` 指两个库：`tasks-service.log` 里是任务投递库（`tasks.delivery_db_path`），`gateway.log` 里是运行时钩子的消息队列（`notifications.runtime_hook.durable.database_path`）；两个文件可能都叫 `runtime-delivery.db`，只是在不同目录（[OPERATIONS_READINESS_CN.md](OPERATIONS_READINESS_CN.md)）。 |
| `audit.log` | 默认网关审计文件，可由 `observability.audit_log.path` 指定。逐行检查，满 10 MB 另起新文件，之前那一份为 `audit.log.<UTC 时间>`，永久保留。2026-11-13 前文件会持续增长，未获授权的调用者也会留下记录。 |
| `notify.log` | 写入收到的完整通知，沿用专用转义格式及输入限长，并转义不可打印的 Unicode 字符。运维字段的截断不影响通知正文及该专用记录。逐条检查，满 10 MB 另起新文件，之前那一份为 `notify.log.<UTC 时间>`，永久保留；v0.76.0 前尚未轮转。 |

每行带本地时间，`openafp-agent` 自身的日志自 2026-10-15 起也带时间戳。

服务启动发现端口占用时，网关 HTTP、私有接口、P2P、任务 sidecar、adapter 及远程入口、A2A gRPC 均会等待最多 30 秒。查找 `[listen] … is in use or not available` 和 `… is free now (waited …)` 可判断端口是暂时未释放还是一直不可用。Windows 的独占占用和排除端口范围都可能返回 WSAEACCES；若位于排除范围，等待结束后仍会失败。

P2P 只要一个地址绑定成功即可启动，其余被占用的地址暂时在后台重试。日志会标明地址已释放，或本次运行将缺少该地址直至重启。旧版曾在 IPv4 TCP 端口占用时只提供 IPv6 TCP 和 QUIC，却没有相应提示。网关 HTTP 服务若因端口始终不可用而自行停止，会在关闭后写入 `[gateway] exiting with status 1: the HTTP server stopped: …` 并返回 1，启动器可据此重启。旧版返回 0，`Restart=on-failure` 会将其视为正常停止。

网关的 sidecar 代理、任务管理及事件路由、sidecar 收件匣和 A2A 日志也使用 Go 格式化器。导入检查限制这些入口目录直接引入标准 log 包，保留四个经审查的本地或审计用途。其覆盖范围仅限这些入口；全局标准 logger、第三方日志配置及其他扩展各自维护。

## 调用指标

HTTP 和 P2P AFP 调用都从服务端当前的本地能力目录取得 capability 标签。未知名称以及仅在远端存在的名称归入同一个 `unknown` 桶，拒绝请求仍计数。tenant 和 status 标签保留原固定取值；直方图的 agent 身份取自服务端。

已注册的本地能力各有计数器和直方图。某能力从目录删除后，下次调用时清理它的序列；若重新注册，会建立新序列。Prometheus 已抓取的历史样本保留。仍在目录中的纯元数据能力也保留序列。

活动序列数取决于本地目录的大小，另加一个未知桶，外部传入多少任意名称都不会扩大该范围。节点所有者仍可配置更多本地能力。仅转发的远端能力若未列入本地目录，可通过追踪或审计记录诊断单次路由。目录访问、清理与观测串行协调，任务执行、对端信任、协议信封和结果载荷沿用原有语义。


所有日志永久保留，不删、不覆盖。分出来的旧份名为 `<文件>.<UTC 时间>`，例如 `gateway.log.20261222T070405.000000006Z`，按名字排序就是时间顺序；Agent 和交接文件夹的 `audit.jsonl` 也一样。2026-12-21 以前只留上一份 `<文件>.1`（每次覆盖），按日文件只留 14 天；从那种版本升级的节点，原有的 `<文件>.1` 原样保留。文件会随使用一直增长（一个节点每天约 0.5 MB 按日文件、每月约 10 MB `gateway.log`），磁盘需要时自己删旧的。Agent 搬到另一个节点时带走 `audit.jsonl` 和 `audit.jsonl.1`，其余旧份留在原节点。