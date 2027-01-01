# Notification Runtime Hooks
> English: [RUNTIME_HOOKS.md](RUNTIME_HOOKS.md)

Runtime Hook 是目标 Gateway 到本机 Agent 运行时的最后一跳。它不创建第二个
Gateway、Registry、Router 或任务系统，也不属于 A2A/MCP 生态适配。

> **与 watcher 路径的区别**：watcher 路径（gateway task-only + `contrib/watcher`，见 `docs/WATCHER_INSTALL.md`）
> 为每个任务新开一个品牌官方 CLI 执行，Agent 本体零修改，但**没有会话上下文、人看不到执行过程**。
> Runtime Hook 把通知和结果通知（v0.73.0 起不再有任务）交给本机**常驻的**品牌 Bridge（节点的适配器 `contrib/agent` 只收通知和回来的结果，任务走 watcher 加 `openafp-handoff`；http provider 直接投递；exec provider 只允许一次短时交接，
> 不得自己跑 Agent 回合，见下文 exec Provider），由 Bridge 送进正在运行的 Agent 会话；仓库内要进入在线会话只有这条路，
> 现在的接收方是节点的适配器 `contrib/agent`（openafp-agent）。它把每次投递存进节点收件箱，不认识任何 Agent 产品：Agent 经 MCP 读收件箱；主人用的收件箱命令（`openafp-agent inbox wait|settle|session-event`，见 `contrib/agent/README.md`）把到期的内容租给负责敲会话的程序（产品自己窗口的门铃是社区方案）；`command`、`webhook` 门铃和 MCP Events 用于别的办法够不着的 Agent。
> 产品自己窗口的门铃是用这些命令的社区方案，核心不带。


## 调用语义

`system/notify` 必须显式指定 `agent_id`。缺少目标、空目标或把目标误写成
`to` 都返回 JSON-RPC `-32602`，不会广播。远程调用依次经过来源认证、
`trust.peers[].allow` 能力授权和本机目标校验；只有最终目标确实是本机时才会
触发 Runtime Hook。发送节点不会执行目标节点的 Hook。

接受结果始终区分两层：

- `delivered=true`：目标 Gateway 已接受通知；`logs/notify.log` 只是尽力写入的
  辅助审计，日志写入失败会单独记录，不改变此字段。
- `runtime_accepted=false`：未配置 Hook、Provider 没有在本次/先前尝试中成功
  接受，或相同请求仍在处理中；Gateway 层接收仍然成立。
- `runtime_accepted=true`：配置的 Provider 已在本次或先前尝试中返回成功。它不
  证明 Agent 完成处理、产生回复或用户界面可见。对 openafp-agent，它只表示记录已落盘；
  是否进入会话由适配器自己的送达状态（`pending`/`accepted`）表示。
- `duplicate=true`：同一认证来源已接收过内容完全相同的通知，本次没有再次调用
  Provider。同一 `message_id` 的重试在记录保留期内（durable 模式最长为
  `terminal_retention_sec`，默认 7 天）都判重复；换一个 `message_id` 发同样的正文，只在
  `dedupe_ttl_sec`（默认 5 分钟）内判重复，过了这个窗口就是新消息（详见下文“去重分两层”）。
  5 分钟内确需再发同样的话，让正文有所不同（例如带上时间或编号）。它可能仍在处理中
  （此时 `runtime_accepted=false`）、已接受或已进入失败/未知 tombstone。
- `duplicate_content=true`（仅 system/notify，v0.79.1 起；其他情况不带）：`message_id` 不是那条投递入队时用的那个的
  `duplicate=true`，也就是同一来源在 `dedupe_ttl_sec` 内换了新 `message_id` 发同样的正文，这条没有再投递。之后重试这个
  `message_id` 也带它，过了窗口也一样，只要记录还保留着；重试那条投递自己的 `message_id`（发送方丢了回答后的重试）不带。
  投递失败的那一份不会让同样的正文被说成已收到：durable 模式下以 `failed` 或 `dead_letter` 结束的那一份不再挡住同样的正文，
  sync 模式下前一份的拒绝就是回答（见下文“去重分两层”）。发送方节点的 openafp-agent 对这样的发送回答
  `status: refused`、`code: duplicate_content`，不再重试（v0.79.1 之前回答的是 `sent`、已送达）；旧版节点不带这个字段，
  它的回答照旧解读。

未配置 `mode` 时默认 `durable`（sync 模式下
task/run 缺 correlation_id）；写 `mode: sync` 仍保留同步行为。durable 模式
下，认证、校验和 bbolt admission 在一次事务中完成，调用方快速收到以下附加字段，而
不等待 Agent 回合：

- `runtime_queued=true`
- `runtime_state=queued`（同 ID 重试可能返回当前的 `leased`、`retry_wait`、
  `provider_accepted` 或 `dead_letter`）
- `delivery_id=<稳定 UUID>`
- `runtime_accepted=false`

外层仍为 `status=completed`；它只表示 invoke RPC 已结束。durable 回执只证明安全
持久接收，不证明 Provider、Agent 或用户界面已经接受。相同认证来源重发同一 `message_id`
（记录保留期内），或在 `dedupe_ttl_sec` 内换 `message_id` 发相同内容，返回同一 `delivery_id`
及当前状态（见下文“去重分两层”）；同一 `message_id`
改正文会在 admission 事务内拒绝，不建立第二条记录，也不触发 Worker 或 Bridge。网关
日志为每条通知记 `[notify] admitted ... message_id=... delivery_id=...`，Provider 返回
成功时记 `[runtime-delivery] provider accepted delivery_id=... message_id=...`，可按 id
对账（`notify.log` 不带 id）。

Provider 失败、超时、输出越界或并发槽位饱和时，结果仍为 `status=completed`、
`delivered=true`，但 `runtime_accepted=false`，并附加 `runtime_state=refused` 和固定的
`runtime_error`：`runtime_unavailable`（运行时暂时没有接收，例如 sidecar 重启中；应稍后
重发）、`inbox_full`（持久队列里这个来源或全部来源的未结束投递已到上限，这条没有入队；
等接收方处理掉一些再重发）或 `message_id_conflict`（运行时已保存同一 `message_id` 的不同
内容；不要用同一 ID 重发）。响应里永远不带本机的错误原文。目标节点根本没有配置 Hook 时（包括 sidecar
模式下未启用 `runtime_hook` 的节点），附加 `runtime_state=not_configured`：消息只写入了
该节点的 `notify.log`，重发没有意义。这三个值都是附加字段，旧版调用方看到的其余字段不变；`openafp notify` 遇到 `refused` 以非零
退出码结束，只回显由 `[a-z_]` 组成、不超过 64 字符的错误码。这类本机最后一跳故障不会
记入远端 Agent 的共享熔断器，也不会清除该 Agent 由其他能力累积的失败；Provider 成功
接受仍会被 Router 视为成功。Hook 启用后，`notify.log` 只能用于审计；任何旧日志
watcher 必须停止，禁止 Hook 与 watcher 双重投递。

带签名的 HTTP 请求（`/afp` 及经 P2P 转发的签名）每个 nonce 在有效窗口内只能用一次。
任何密钥都能生成有效签名，所以重放缓存最多保存 100000 个未过期 nonce；满了以后拒绝
新的签名请求（`request replay cache is full`，首次拒绝时记一行日志），而不是遗忘仍在
窗口内的 nonce——遗忘会让对应请求可以被重放。过期条目每秒最多清扫一次。

## 从旧隐式广播迁移

旧调用若省略 `agent_id`，或把目标误写在信封 `to` 中，升级后会收到 JSON-RPC
`-32602`，不再触发隐式广播。调用方必须把明确目标写入
`invoke.params.agent_id`，例如 `p2p://<PeerID>`；信封 `to` 只是旧版元数据，
不能替代能力目标。超时或响应丢失后的安全重试必须复用原 `message_id`，不得为
同一次通知生成新 ID。

这项变化没有修改 v0.1 P2P 信封或线路编码，因此不升级 wire version；它是
`system/notify` 应用能力的一项有意安全破坏性变化。包含该功能的应用版本必须在
release notes 中提供上述迁移说明。

## 通用信封

exec 的 stdin 和 HTTP 的请求体使用同一个版本化 JSON：

```json
{
  "version": "1",
  "message_id": "opaque-id-up-to-128-bytes",
  "source_peer": "12D3KooW...",
  "target_agent_id": "p2p://12D3KooW...",
  "capability": "system/notify",
  "message": "review requested",
  "sender": "operator",
  "received_at": "2026-07-31T12:00:00Z",
  "trace_id": "trace-id"
}
```

`source_peer` 来自已认证请求上下文，`sender` 只是调用方提供的显示标签，不能
用于授权。CLI 默认为每条 notify 自动生成 `message_id`；需要人工安全重试时，
使用 `--message-id ID` 复用原 ID。相同认证来源复用 ID 但改变目标、正文或
`sender` 会作为冲突拒绝。正文最大 65,536 字节。

## exec Provider

```yaml
notifications:
  runtime_hook:
    enabled: true
    provider: exec
    max_envelope_version: 2
    timeout_sec: 10
    max_concurrency: 4
    max_output_bytes: 4096
    dedupe_ttl_sec: 300
    dedupe_capacity: 1024
    exec:
      command: /opt/openafp/bridges/runtime-bridge
      args: ["--config", "/etc/openafp/runtime-bridge.yaml"]
      dir: /opt/openafp/agent-workspace
      env_allowlist: [HOME, OPENAFP_BRIDGE_CONFIG]
```

Gateway 使用固定的 `command` 和 argv 调用 `exec.CommandContext`，不经过 shell；
消息正文只进入 stdin JSON。进程退出码 0 才算成功。stdout/stderr 只做有界读取，
不会写入成功响应；错误文本不会回传其中的内容。子进程默认不继承 Gateway 的
任何环境变量；`env_allowlist` 必须显式列出 Bridge 启动、配置定位、会话恢复和
认证实际需要的变量名。不同平台可能需要 `HOME`、`USERPROFILE` 或运行时专用
目录变量，但不得为了省事放行整个 Gateway 环境。秘密变量只应按最小需要放行，
且不能写入日志。可选 `dir` 必须是启动时已存在的绝对目录，只能由本机配置设置；
远程信封不能覆盖它。配置后子进程以该目录为工作目录。该目录及其父路径必须由
受信本机操作方控制，不得允许不可信用户替换、重命名或改写。

`max_envelope_version` 缺省为 `2`。版本 `3` 用来携带 `task/run` 的截止时间字段；v0.73.0 起任务不再交给
runtime hook（不带生命周期时限的 `task/run` 会被接收方拒收，带时限的任务进任务库），所以 hook 最多收到版本 2，
设为 `3` 不起任何作用。

Provider 契约只允许完成一次短时“接受”操作，例如把信封交给本机常驻 Bridge。
禁止直接把会持续数十秒或数分钟的 Agent CLI 回合作为 exec 命令；长时间 Agent
处理、输出捕获和结果回传不属于本接口。

## loopback HTTP Provider

```yaml
notifications:
  runtime_hook:
    enabled: true
    provider: http
    max_envelope_version: 2
    timeout_sec: 10
    max_concurrency: 4
    max_output_bytes: 4096
    dedupe_ttl_sec: 300
    dedupe_capacity: 1024
    http:
      url: https://127.0.0.1:51897/openafp/runtime-hook   # openafp-agent 的 listen 地址
      pinned_cert: /path/to/node/agent/openafp-agent.loopback.pem   # 适配器每次启动时发布的证书
      header_name: Authorization
      header_value_env: OPENAFP_RUNTIME_HOOK_TOKEN
      header_value_prefix: "Bearer "
```

只接受字面量 loopback IP（`127.0.0.0/8` 或 `::1`），不接受主机名、代理、重定向、
URL 凭证或非本机地址。`pinned_cert` 与 `allow_plaintext` 必须二选一：

- 节点的适配器 openafp-agent 用 TLS 1.3 监听，每次启动在自己的目录发布证书
  `openafp-agent.loopback.pem`。hook 配 `https://` 和 `pinned_cert`（该文件的绝对路径），
  每个连接先读取这个文件，要求对端证书与它逐字节相同，然后才发送令牌和信封。
  适配器停着时，同机其他 OS 用户抢占端口也拿不到任何东西。证书文件可以晚于 gateway
  出现，启动时只校验目录。
- 不能提供 TLS 的接收方（自己写的桥）配 `http://` 和
  `allow_plaintext: true`，显式接受这个风险。

两者都不配时配置解码失败，漏配 pin 不会悄悄退回明文。Header 的秘密值在每次投递时从
指定环境变量读取；配置只保存环境变量名和非敏感前缀。HTTP 2xx 才算成功。

## durable 模式

```yaml
notifications:
  runtime_hook:
    enabled: true
    mode: durable
    provider: http
    max_envelope_version: 2
    max_concurrency: 4
    max_output_bytes: 4096
    http:
      url: https://127.0.0.1:51897/openafp/runtime-hook   # openafp-agent 的 listen 地址
      pinned_cert: /path/to/node/agent/openafp-agent.loopback.pem   # 适配器每次启动时发布的证书
      header_name: Authorization
      header_value_env: OPENAFP_RUNTIME_HOOK_TOKEN
      header_value_prefix: "Bearer "
    durable:
      database_path: ""   # 默认 $HOME/.openafp/runtime-delivery.db；安装脚本会写入绝对路径
      admission_timeout_sec: 2
      lease_sec: 30
      heartbeat_sec: 10
      provider_acceptance_timeout_sec: 10
      execution_timeout_sec: 600
      queue_deadline_sec: 86400
      retry_initial_sec: 1
      retry_maximum_sec: 300
      retry_jitter_percent: 20
      max_attempts: 300   # 节点的适配器路径（contrib/agent）至少 300；不写时默认就是 300
      reconcile_interval_sec: 30
      terminal_retention_sec: 604800
      global_active_limit: 1024
      per_source_active_limit: 128
      global_dead_letter_limit: 1024
      per_source_dead_letter_limit: 128
```

Gateway 单进程独占数据库。Worker 使用带 generation 和随机 token 的 fenced lease，
按 10 秒 heartbeat 续租；旧 Worker、旧 generation 或旧 token 不能完成新租约。进程
退出时关闭 Worker 和 bbolt；重启后，未过期租约继续等待，过期租约才恢复为可领取
状态。sidecar 模式下 gateway 与 tasks-service 每秒互相探测私有合同与状态集：探测失败只暂停
领取新投递和新结果，已领取、正交给 Provider 的投递照常完成或失败（受保护任务的结果等就绪
恢复后再落盘），不会因此记成 `execution_uncertain`，也不会被再投一次；只有进程退出才中断在途工作。
领取后、交给 Provider 前发现就绪已失（含受保护任务的执行许可因就绪丢失被拒）时，投递立即放回队列，
不计入 `max_attempts`；许可已预留但启动未提交时，预留一并交还，下次领取可立即重新申请。启动一旦提交（即使许可检查随后因停机被取消、没交给 Provider），投递按 `execution_uncertain` 收口，绝不放回或重试。tasks-service 的投递队列按每个任务收下时记录的 `max_running`（即当时 `tasks.accept_from[].max_running` 的值，不写时为 1；之后调高或删除这条授权都不放宽已收下的任务，读不到任务的投递先扣住不领；每条任务都守自己的上限，同一 peer 在途任务里最严格的那个同样约束新任务，读不到的在途任务按 1 算）限制每个 peer 同时在途的入站 P2P（含 A2A）`task/run` 投递。发送节点的默认 Agent 和操作员 Agent 共用这个节点的一份，它托管的每个租户 Agent 的任务各算一份（按每个任务收下时记下的那一份；租户 Agent 有自己的限额之前收下的任务算在节点那一份里）；一个发送节点的所有租户 Agent 合起来最多还有 `tasks.tenant_max_running_per_node` 条在途投递（默认 4），这是每个租户 Agent 自己限额之外的兜底；它和 `max_running` 一样只在这个队列里起作用：用 watcher 执行方式时（延迟投递），以及给某个指定 Agent 的任务，由 watcher 或 handoff 一次运行一个。读不到任务的在途投递在节点那一份里按 1 算，信封指名了来源 Agent 时，也在那个 Agent 的一份里和租户上限里各按 1 算。队列每个发送节点 128 个活动投递的准入配额仍把这个节点的所有 Agent 合在一起算。已被领取，或
Provider 已回 accepted、结果未回且任务未过截止时间的都算在途；达到上限时只有这个 peer（或这个租户 Agent）的下一条
等待，其它 peer 和 Agent 的投递照常领取。该队列的 Worker 数不受 `runtime_hook.max_concurrency` 控制。Provider 失败使用 1 秒到 5 分钟、±20% 抖动的有界指数退避，最多 `max_attempts` 次
（不写时默认 300，按默认退避约一天，和 24 小时 queue deadline 相当）；超过 24 小时 queue deadline 或耗尽重试后进入 dead letter，不静默删除（超过一小时的 dead letter 消息可能为新消息让位，并记日志，见下面的配额）。
节点的适配器路径（`contrib/agent`）的 `max_attempts` 不能小于 300：2026-10-16 以前默认是 12，按默认退避约 19 分钟
就会耗尽，适配器停得更久时消息进死信（曾在 12 次时丢过消息）。`config-check --full` 对小于 300 的值告警，
省略该值时就是 300。tasks-service 自己的投递队列和结果回传队列用同一默认值：结果回传不受 queue deadline 约束，
发起方离线时按退避重试约一天才进死信（以前约 19 分钟）。

sidecar 模式下，完整任务状态集（含 gateway 队列）由 tasks-service 首次启动时准备、迁移和恢复；
gateway 只校验已提交的状态集，不打开其他成员，状态集尚未准备或迁移中断停在 `prepared` 时拒绝
启动，需先启动 tasks-service。

没开任务、用 durable 钩子运行过的节点，已经有 gateway 队列，没有状态集的其他存储。开启任务后，
tasks-service 首次启动时会创建任务存储，并把这个队列纳入新的状态集：先备份队列，再原样绑定，记录
不变，队列里等着的消息都保留。队列只有在从未属于任何状态集（不带状态集标识）、schema 是当前版本、
而且没有声称本地任务执行的投递时才能纳入；否则启动拒绝，什么也不创建。没有清单时，其他任何“有的
存储在、有的不在”的组合仍然拒绝；清单在而某个成员没了的状态集也仍然拒绝。首次启动如果在写出清单
之前失败，会删掉它自己创建的存储，下次启动看到的节点和第一次一样。
`openafp-maintenance state-set-check --config <配置的绝对路径> --new-set` 在服务停止时只读地说明首次
启动会创建什么、保留什么，或者为什么会拒绝；曾持有状态集的节点，在第一次启动前先做
这项检查。

任务状态集（`tasks.database_path` 旁的 `.state-set.json`）已经提交、但没有 gateway delivery
成员的节点，开 durable 模式前要先在停服时把网关队列登记进状态集：
`openafp-maintenance state-set-append-member --config <绝对配置路径> --operation-id <uuid> --reason <说明>`
（配置登记了 admission 时另需 `--admission-dir`、`--admission-generation`、`--guard-dir`、
`--guard-generation`，与 `state-set-relocate` 相同；同一 operation-id 重跑可续完中断的追加）。
要先停节点（`openafp stop`）；没有命令会替你执行这一步（A2A 库的由 `openafp a2a on` 执行）。由旧 schema 迁移来的状态集，
追加和启动一样会被拒绝；这样的状态集只来自 v0.84.0 之前的版本。
`state-set-retire-rollback` 在 0.83.x 之后已移除。

`provider_acceptance_timeout_sec` 是“Provider 尚未确认”的诊断阈值，不会在结果未知
时抢占并重复启动同一工作；`execution_timeout_sec` 才是 Worker 等待现有 Provider
合同的硬上限，默认 10 分钟且最大 1 小时。常驻 Bridge 应尽快返回接受结果；同步
等待整个 Agent 回合的旧 CLI Provider 仍会保持租约和 heartbeat，直到返回或达到
execution timeout。普通 durable 通知仍只要求 Provider 接受；只有调用方显式选择
`result_mode=terminal` 时才进入下述终态结果协议。

### terminal 结果协议

`openafp notify p2p://PEER_ID MESSAGE --result-mode terminal` 只允许在 durable 模式、
明确的 `p2p://` 目标、来源本机存在 durable 结果 Adapter，且目标发现信息声明
`system/runtime_result` 时发送。来源 Gateway 在远程发送前持久化 correlation；目标
收到的 Provider Envelope 是版本 `2`，带稳定的 `delivery_id`、`correlation_id` 和
`result_mode=terminal`；terminal 结果 Envelope 也是版本 2。（v0.73.0 以前，`task/run` 以带 `deadline_at`
和 `timeout_seconds` 的版本 3 信封交给 Provider；现在任务不再交给 runtime hook。）未选择 terminal 的 Envelope v1 行为不变，sync 模式不注册或
广告结果能力。目标还会在调用 Provider 前再次确认本机 Hook 同时是 durable
`ResultCoordinator`、支持 terminal，并校验 correlation 不超过 512 字节；不能只依赖
来源发现信息。

exec 与 HTTP Provider 的 terminal 响应使用同一 JSON 合同：成功为
`{"status":"completed","output":...}`，受控失败为
`{"status":"failed","error_code":"lowercase_code"}`。不解析 Codex、Claude 或 Hermes
私有输出格式。完整 Provider 响应受 `max_output_bytes` 限制且协议上限为 65,536
字节；超限转成 `result_too_large`，不能截断后标记成功。配置低于协议上限时以较低值
为准。

**deferred outcome（接受与执行分离；它的结果路由已在 v0.73.0 随不带时钟的任务删除，runtime hook
也不再运行任务，下面说的是以前的做法）：** Provider 还可返回
`{"status":"accepted"}`（纯确认，不允许同时携带 `output`/`error_code`——白名单
校验，防止 Provider bug 伪装 accepted）。accepted 表示 Gateway 对任务快速
`MarkProviderAccepted`（不 failLease、不建 result outbox），Provider 后台继续执行；
执行完毕后再通过 loopback `POST /v1/runtime-results`（独立 token
`OPENAFP_RUNTIME_RESULT_TOKEN`，仅 127.0.0.1/::1）回传 `CompleteDeferredResult`
（四字段校验：correlation_id/message_id/origin_peer/executor_peer）。任务存活只受
gateway 侧 deadline 约束，Provider 排队/忙等待不计入执行超时；同 message_id 重试
返回 duplicate 而非 delivery_ambiguous。要求接受方 Hook 同步识别 accepted
（返回集合必须含 `"accepted"`），否则 accepted 会被包成 `{"ok":true,...}` 遭白名单
拒绝。这样的投递现在已经没有办法完成，所以 Provider 若仍对终态投递回答
`{"status":"accepted"}`，投递以失败结束（`provider_deferred_unsupported`），并告诉请求方；
不会再问 Provider 一次（v0.76.6 之前投递一直停在 `provider_accepted`，直到保留期删除，请求方什么也收不到）。

去重分两层（sync 模式只在内存里保留 `dedupe_ttl_sec`，两层都只在这个时间内有效；下面说的是 durable 模式）：
- 同一来源的同一 message_id：只要记录还保留着（durable 模式最长为 `terminal_retention_sec`），就判为重试（duplicate），发送方 outbox 几小时后的晚到重试也不会重复投递；同一 message_id 改了内容则按冲突拒绝。
- 同一来源、语义内容相同（指纹包含 correlation_id 等字段）但换了 message_id：只在 `dedupe_ttl_sec`（默认 5 分钟）内判 duplicate，用来防止换 id 重发刷屏。超过这个窗口就算新消息，正常投递，比如同一节点隔天再发一句"收到"。2026-09-28 之前，durable 模式在整个保留期（7 天）内都按内容判重。这样判为重复的 message_id 会和它所重复的那条投递一起记下（每条投递最多 64 个，保留最新的）：之后再重试它，过了窗口也一样，只要那条投递还保留着，就算那条投递的重试，和它自己的 message_id 一样（v0.76.6 之前，过了窗口的这种重试会再投递一次）。发送方会知道：这样的消息及其 message_id 的每次重试都回答 `duplicate_content=true`，发送方 openafp-agent 的 `openafp_send` 以 `refused`、代码 `duplicate_content` 结束，而不是 `sent`（v0.79.1）；窗口和它的默认值不变。以 `failed` 或 `dead_letter` 结束的那一份不再挡住同样的正文：换了新 message_id 的同样正文作为新的投递入队（内容索引随后指向它），而重试那一份自己的 message_id，或已经并入它的 message_id，仍然回答那一份（v0.79.1；之前新 message_id 会并入失败的那一份，正文永远不会投递）。sync 模式下失败的那一份在失败后的 `dedupe_ttl_sec` 内，对同一来源的同样正文（不论 message_id）都回答它的拒绝（`runtime_state=refused`），发送方因此知道没有送达，会再发；过了这段时间就按新消息投递。

目标完成事务会同时建立 durable result outbox。独立的有界 Dispatcher Worker 直接
调用 `Node.Send`，同一来源 Peer 同时只发送一个结果，不同来源 Peer 可并行，避免一个
不可达 Peer 阻塞所有结果；该路径不经过 Router，也不读写共享 Agent breaker。来源只接受由预期执行 Peer
直接送达、未携带应用层 forwarded signature 的结果；libp2p circuit relay 是透明
数据面，不算应用层转发。来源把精确结果写入 inbox 并建立本机 Adapter delivery后，
返回绑定结果 SHA-256 fingerprint 的 ACK。ACK 丢失时目标重发相同结果，来源返回同一
ACK，不建立第二次 Adapter 投递；同 correlation 改正文、错 Peer 或未知 correlation
均 fail closed。

存储同时执行全局和按来源 active/dead-letter 配额，并为每条 active delivery 预留
可能的 dead-letter 容量。已收到结果的 correlation 保留用于 ACK 去重，但不再占 active
correlation 配额。容量不足时新 admission 明确拒绝，不伪造 queued 回执；若 Provider
已经成功而结果无法持久化，原 delivery 会进入 `result_persist_failed` dead letter，
不会重新执行 Provider。delivery、correlation/inbox 和 result outbox dead letter 的终态
均保留 7 天后清理。correlation 的 7 天从最后一件还可能与它有关的事算起：结果到达的时间，或任务没有结果就结束时的释放时间；
仍未结束的（任务的结果还可能来）先保留到限制允许的最长任务（最多等 7 天开始、再运行 7 天），再保留 7 天。以前 correlation
从准备时起 7 天就过期，比长任务的结果可能到达的时间还早。生命周期任务的结果走 `event/status`，从不作为 runtime result 到达，
所以接收方节点的结局一到（包括 completed），它的 correlation 就释放：以前 completed 的任务要占名额 7 天，一周内发出超过
`per_source_active_limit`（128）个这类任务的节点就再也发不出任务。接收方节点一绑定任务，它的 correlation 也就释放：已绑定的
任务不会再发 task/run，而接收方（本版本和更早的版本都一样）只把生命周期信封收进任务库，任务库不发 runtime result。以前接收方
手里的每个任务在等待和运行期间都占着名额，同时超过 128 个就会让本节点发不出新任务。correlation 仍然照常准备并随信封发送：
接收方拒收不带 correlation 的生命周期信封，并把它记在任务的输入里，所以尚未绑定的任务每次发送都带同一个 correlation。
没有接收方节点绑定的生命周期任务，过了 `start_by` 就释放 correlation，因为它不会再被发送（剩下的只有按身份核查原提交的
`task/status`，它不用 correlation）：以前，某次发送可能已送到接收方的任务要一直占着名额直到结束，最长是运行预算再加最晚结束
时间之后七天；持续给一个不说原因就拒收的接收方发任务，会把 128 个名额占满，本节点对任何对端都发不出任务。到 `start_by` 时还在
途中的发送仍找到同一个 correlation：查找按任务的 message id 进行，不管它是否已释放。
dead letter 在其来源和整个库的 dead-letter 配额里只保证占位一小时。之后若配额已满、新消息需要位置，就先删最早的 dead letter
消息（`system/notify`），并记一行日志 `[runtime-delivery] dead-letter quota full: dropped the N oldest dead-lettered messages ...`；
任务的 dead letter 和任务仍要用的记录从不删。2026-11-13 以前 dead letter 要占满 7 天，所以适配器拒收过一阵某来源的消息后
（重装后 token 或 pin 不一致），即使适配器修好了，该来源的每条消息也会在一周内都收到“inbox full”。
数据库总记录数也有派生硬上限（`global_active_limit + global_dead_letter_limit`，
默认 2048）。到这个上限时，新投递入库前先提前删掉最早结束的已结束投递（`provider_accepted`、
`completed`、`failed`，它们本为识别晚到重试保留 7 天），未结束的投递、dead letter 和任务仍要用的
记录从不因此删除，并记一行日志 `[runtime-delivery] store full: dropped the N oldest finished records ...`。
数据库只保存受控错误码，不保存
Provider 原始错误文本。

运行诊断位于认证端点 `GET /v1/inspect/runtime-delivery`，返回 delivery 状态计数以及
`result_queued/result_leased/result_retry_wait/result_dead_letter/result_outbox_total`、
最早排队时间和受控错误码，不返回正文、凭证或数据库路径。

### 存储和平台安全

`database_path` 必须是绝对路径；父目录不存在时由 store 按安全权限自动创建。Windows 会逐层检查 owner、
DACL、reparse point 和最终路径，并从创建时给数据库设置仅当前用户、SYSTEM 与
Administrators 可访问的受保护 DACL。Linux/macOS 会逐层拒绝符号链接、不可信 owner
和非 sticky 的 group/world writable 祖先，并要求数据库为当前用户所有的 `0600`
普通文件。任一检查无法证明安全时启动失败。

Windows 与 Linux 有本地/交叉验证；Darwin amd64/arm64 上，这些拒绝只做编译和 POSIX 合同设计
覆盖。节点在真 Mac 上手工跑过，但那里没有自动测试，因此不得写成已完成 macOS 真机测试。

### 模式迁移

`sync` 与 `durable` 是启动期互斥模式，不能热切换，也不能让两个 Gateway 同时打开
同一 durable 数据库。

- `sync → durable`：先暂停发送并 drain 同步调用，等待旧同步 dedupe TTL 结束，
  再停止 Gateway、配置私有数据库、切换模式并重启；迁移后的新通知使用新
  `message_id`。跳过 drain/TTL 窗口可能重复执行。
- `durable → sync`：先查询诊断并确认 `queued=0`、`leased=0`、`retry_wait=0`，同时
  完成人工处置或保留全部 dead letter。存在 active 或 dead-letter 证据时不支持
  就地降级；不得通过删库或换路径绕过。完成备份/处置后停止 Gateway，再切换模式
  并重启。

## 资源边界

sync 模式的 `timeout_sec` 最大 60 秒，`max_concurrency` 最大 64，
`max_output_bytes` 最大 65,536，通知正文最大 65,536 字节，去重 TTL 最大 1 小时，
去重容量最大 10,000。sync 去重仍是进程内、有界的；`timeout_sec` 是异常 Bridge
的硬上限，不是运行长 Agent 回合的许可。durable 模式改用上节的持久配额、租约、
重试和 dead letter；terminal 结果额外使用独立 outbox/inbox、租约与重试。

并发槽位饱和时立即拒绝，Provider 未启动，同一 `message_id` 可安全重试；执行
超时从取得槽位后计算。Provider 一旦开始后失败或超时，同一来源和 ID 会保留到
`dedupe_ttl_sec` 到期，期间重试不会再次调用 Provider。未过期的失败 tombstone
不会因容量压力提前淘汰；容量被运行中/失败记录占满时，新 ID 会快速失败。

## Agent 接入

核心不识别任何 Agent 产品。每个运行时只需要一个很薄的
Bridge，把上述信封转为它公开的本机 HTTP、CLI、IPC 或 A2A 入口：

| 运行时 | 边缘接入方式 |
|---|---|
| 任何带 MCP 的 Agent | openafp-agent 的收件箱，经 stdio MCP 服务（`openafp mcp-config` 打印定义）；敲会话的程序用主人的收件箱命令租取 |
| 厂商云端的 Agent | 远程入口（`brand: "remote"`），配 webhook 门铃或 MCP Events |
| 其他 Agent | openafp-agent `command` 门铃：元数据经 stdin 交给用户命令，退出码 0 记为已受理 |

完全没有外部入口的 Agent 无法被网关凭空唤醒，必须由该 Agent 的插件或上游
API 提供最后一跳。

接收方是节点的适配器 `contrib/agent`（openafp-agent），用法见
[contrib/agent/README.md](../contrib/agent/README.md)；
它不接受 `result_mode=terminal`（返回 422，不落盘）。通用性来自稳定的 Envelope/Provider 契约，而不是假定所有 Agent
都具有相同进程内 API。

启用能唤醒 Agent 的 Bridge 后，`system/notify` 会从单纯显示通知升级为向拥有工具
权限的 Agent 注入一轮输入。部署者必须重新审计所有获准调用该能力的 Peer，以及
Agent 可使用的工具和审批策略；“此前允许发通知”不能自动等同于“允许触发 Agent”。
