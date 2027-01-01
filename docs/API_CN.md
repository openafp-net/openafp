# OpenAFP HTTP API
> English: [API.md](API.md)

基础地址：`https://127.0.0.1:<网关端口>`（示例里写 `$PORT`）。端口是节点自己的：`openafp ports` 里的
`server.port`（`openafp init` 随机挑选；手写配置默认 51888）。`openafp init` 建的节点用自己的证书提供 HTTPS，curl 用
`--cacert <节点>/tls/gateway-trust.pem` 信任它（示例里是 `~/.openafp`），不要 `-k`，令牌也不经
明文 HTTP 发送。所有端点返回 JSON；`/afp` 使用 JSON-RPC 2.0。

没开 `server.auth` 时，localhost（`127.0.0.1` 或 `::1`）可以直接调用网关：本机调用 `/afp` 带
`Content-Type: application/json` 时算本节点自己。这样的网关对所有路由，以 403 拒绝浏览器标明是替别的站点发出的
本机请求（`Origin` 不是网关自己的，或 `Sec-Fetch-Site` 为 `cross-site`、`same-site`，人点链接打开页面除外），
以及指名的主机不是本机的请求（`Host` 不是回环地址、`localhost` 或 `.localhost` 下的名字）：网页不能借浏览器
以节点的身份使用网关，把自己的域名指向 127.0.0.1 也不行。程序（CLI、适配器、带这个头的 curl）不受影响。
开了 `server.auth`（`openafp init` 建的节点都开着）时，本机调用 `/afp` 要带网关令牌（`Authorization: Bearer $OPENAFP_TOKEN`）
才算本节点自己；不带时按未签名调用方处理，`invoke`、`register` 以 `-32099` 拒绝。P2P 节点没起来时（没能启动，
或网关刚启动），本机调用也算本节点：节点按它的密钥识别，不再被告知令牌不对。远程 HTTP 写操作
`invoke`、`register` 必须携带节点私钥签名，签名由网关或 SDK 生成；普通的
远程 `curl` 不能替代它。P2P 调用则由接收方的 `trust.peers[].allow` 白名单控制。

网关按连接的来源地址判断是不是本机调用，不读任何转发头（`X-Forwarded-For`、`Forwarded`）。不要在节点所在的
机器上放反向代理或隧道去接网关的端口：它转发的每个调用方都来自 127.0.0.1，只接受本机调用方的路由就分不出它和
本机了。要从别的机器访问节点，走 P2P；给云端 Agent 用的入口有自己的公网监听端口和登录
（`HOSTED_AGENTS_CN.md`）。

## 出站任务身份

`POST /v1/tasks/outbound` 同时返回两个任务身份。`task_id` 是发起节点持久化的
outbox ID，也是 `GET /v1/tasks/<task_id>` 使用的本地查询键；`remote_task_id` 是
执行节点由 `task/run` 返回的 inbox ID，在远端回执绑定前可能为空，不能拿来查询
发起节点本地状态。

`peer` 可以写节点，也可以写 Agent（`p2p://<Agent ID>`，可加 `?via=<节点 ID>`）；可选的 `from_agent`
（`p2p://<Agent ID>`）以本节点的某个活动 Agent 身份发出任务，`openafp task submit --agent 名字` 在本机
解析名字后发送地址。任务落盘前，任务服务先问网关它发往哪里：远端 Agent 的承载节点按消息的方式查找；
任一方是默认 Agent 以外的 Agent 时，按发送方 Agent 对 `task/run` 的出站授权放行（operator Agent 用
`outbound_delegation` 或它自己的 `send_to`，tenant Agent 只用它自己的 `send_to`；发给本节点 Agent 的任务也须通过发送方授权，
到达时还会核对目标 Agent 的 `accept_from`）。任务绑定到那个节点：任务本身、对它的查询、取消和结果只在
本节点与那个节点之间传递，任务视图显示 `target_agent` 和 `origin_agent`（默认 Agent 不显示）。拒绝时
返回 `403`（未授权）、`404`（找不到该 Agent）或 `400`。默认 Agent 发给一个节点的任务按给出的地址发送，网关不应答时也照常发送（没有哪条 `outbound_delegation` 规则写明这个地址时返回 `503`：只有网关知道团队规则包不包含它）；带发送方身份的提交（`expected_origin_peer`，每次 `openafp task submit` 都会带上）在网关不能确认这个身份时返回 `503` 等待，CLI 保留它的提交意向。执行方只为发出任务的 Agent 回答 `task/status` 和 `task/cancel`，结果只有写明任务所在的
两个 Agent 才算数。

返回码：

- `200` 且 `"delivered": true`：对端已接收任务。
- `202` 且 `"delivered": false`、带 `delivery_error`：任务已落盘，但首次发送失败。
  任务**没有丢，不要重复提交**：调度器一直重试到它的 `start_by`（之后任何接收方都不能
  再开工），先每 15 秒一次，再逐步退避到每 5 分钟一次，不论失败多少次（接收方对重复发送是
  幂等的）。用返回的 `task_id` 跟踪即可。过了 `start_by` 的任务不再发送，也不会挡住别的任务。
  （v0.74.3 以前，某次发送可能已送到对端的任务重试 300 次、约一天后就转 `manual_review`，早于它的
  `start_by`；库里没有时钟的旧任务仍然如此。）
- `200` 且 `"state": "rejected"`、`"delivered": false`、`"state_reason": "peer_policy_denied"`，带
  `refusal`（`{"reason", "accepts": {"workspaces", "modes"}}`）：接收节点按任务策略拒绝了任务，那里适用于
  发送方的授权都不允许这个工作区和模式。任务已在本节点立即以 `rejected` 结束，不会再发送；`accepts` 列出
  那个节点接受这个发送方的工作区和模式（空列表且没有 `omitted` 表示一个也没有；`omitted` 是未显示的名字个数：超出前 64 个，或不是普通名字），对方是旧版本时不会说明，`accepts` 就没有。
  `GET /v1/tasks/<task_id>` 显示同样的 `refusal`。同一个幂等键再提交会得到同样的回答，不会再发送。发送前可以
  用能力 `task/accepts` 询问（`openafp task accepts --to p2p://ID`）。
- `200` 且 `"state": "rejected"`、`"delivered": false`、`"state_reason": "peer_not_authorized"`，带
  `refusal`（`{"reason"}`）：接收节点的访问规则确定不让这个发送方发任务（它的 `trust.peers` 或接收方 Agent
  的授权里没有这个发送方，或者那个 Agent 已停用；即接收方附带这个拒绝的 `-32099` 回答）。任务已在本节点立即以
  `rejected` 结束，不会再发送（v0.73.0 以前会重发约一天再转 `manual_review`）；授权补上后，作为新任务重新发送。
  不带标记的 `-32099`（旧版本的接收方、接收方眼下查不了的团队卡）照旧重试。
- `200` 且 `"state": "rejected"`、`"delivered": false`、`"state_reason": "peer_task_too_large"`，带
  `refusal`（`{"reason"}`）：任务超过接收节点接受的大小（那里的 `tasks.max_prompt_bytes`）。任务已在本节点立即结束，不会再发送；请缩短后重发。
  提示词超过本节点自己的上限，或整个任务编码成 JSON 后超过 65,536 字节的，本节点直接回 `400`，什么都没落盘。
- `400`：什么都没落盘（请求非法或策略拒绝）；网关拒绝路由时为 `403`/`404`；网关不应答时，
  Agent 发出的任务、或只有团队规则才可能放行的任务返回 `503`。

从未被任何对端接收、且从未离开本节点的任务，在它的 `start_by` 被关闭为 `expired`，原因
`deadline_expired`（结局为 `not_started_by_deadline`）。只有传输层证明了，一次发送才算没发出：
网关拨不通对端或打不开到对端的流、网关本身连不上，或网关在发送前就拒绝了（出站授权已被收回、
结果预期配额已满、读不懂目标地址、构造不出消息），这时网关的出口回答带 `"not_sent": true`（从不根据错误文字推断）。发自或
发给某节点默认 Agent 以外的 Agent 的任务（比如入口节点上的云端 Agent）走网关的 Agent 通道，同样
按这个证明：在那里被检查拒绝、连不上对端节点或问不到该 Agent 的托管记录、打不开到对端的流（v0.74.3
起；以前这样的任务发给一直离线的对端，也会像可能已送到那样一直等到转 `manual_review`）。第一
个节点回答该 Agent 已迁走后再发往它的新节点，这次发送算可能已经送到。某次发送可能已经送到对端
的任务（信封写出之后才出错、回答丢失），要等到它的最晚结束时间（`start_by` 加运行预算），好让回执丢失的接收方还能
回报；到那时仍没有对端绑定它，它就可能已在那边开工，因此从不按未开工关闭：按任务身份核查原
提交（`awaiting_reconciliation`），最晚结束时间过去七天后核查仍未有结果，任务转入
`manual_review`，原因是 `submission_check_unresolved`。

### 任务时钟

本节点发出的每个任务都带时钟（v0.72.0 起），即它的 `lifecycle`：`start_by`（RFC 3339，最晚可以批准开始的
时刻）、`run_budget_seconds`（从开始算起可以运行多久）、可选的 `final_deadline`（RFC 3339；过了这个时间结果
就没用了，运行也绝不会超过它）和 `min_run_seconds`（开始时至少还要留下这么多运行时间），规则
`allow_stand_in` 和 `needs_self`，以及部署任务的 `precondition`（`target`、`expected`，可选 `check`）。请求体
没有 `lifecycle` 时任务得到默认时钟（24 小时内可以开始，可以运行 24 小时，都在本节点的上限之内）；只有
`deadline` 时，任务最晚在那个时间开始，也必须在那个时间结束。`lifecycle` 省略了 `start_by` 或
`run_budget_seconds` 时，这两项取默认值（`start_by` 不会晚于它的 `final_deadline`），但部署任务必须给出
`start_by` 和带 `target`、`expected` 的前提条件（否则 `400` `invalid task: a deploy task needs start_by and a
precondition (target and expected)`，什么都不落盘）。超出本节点上限的时钟返回 `400` `invalid task: invalid
task lifecycle: ...`。应答（`200` 和 `202`）和任务视图带着落盘时的 `lifecycle`：绝对的 UTC 时间，默认值已经
填好。`openafp task submit` 用 `--start-by`、`--run-budget`、`--final-deadline`、`--min-run`、
`--precondition-target`、`--precondition-expected`、`--precondition-check`、`--allow-stand-in` 和 `--needs-self`
组成它（时间写 RFC 3339 或从现在算起的时长，例如 `6h`；时长还可以写 `2d` 或秒数）；`--deadline` 和 `--ttl`
仍然发送 `deadline`，不能和时钟一起用。缺 `--start-by` 或两个前提条件字段的部署任务在发送前就被拒绝。
`task status` 和 `task list` 用文字显示时钟（发出的任务：`已送达；等待开始，如果接收节点的所有者要求批准，则先等待批准（最晚 X 开始；如果在 X 开始，最多可运行到 Y）`；收到的任务在等本节点的所有者批准时会写明，
开始后显示运行结束时间），并按共享的结束目录（`pkg/taskending`）显示任务怎样结束，不再显示原始的
`state_reason`；`--json` 里仍然保留它。

`POST /v1/tasks/<task_id>/cancel` 会向原接收方请求取消。从未离开本节点的任务当即结束（`cancelled`，结局 `cancelled_before_start`）。首个回执丢失时，可凭发送方任务 ID 或原委托键发送取消。对端确认前保留 `cancel_pending`，直到任务的最晚结束时间过去仍没有对端接受它，这时放弃取消，转为按身份核查原提交（`awaiting_reconciliation`，见上文）；先到的取消记录能够阻止晚到的任务开工。对端已接受的任务，由 sidecar 的分发器（每 15 秒）把 `task/cancel` 发给对端；对端只取消本节点发出的那一份，并回答任务的状态。对端还没开工的任务当即结束（`cancelled`）。已开工的任务转为 `cancel_requested`：watcher 停掉它运行的命令（整个进程树，约一秒内），并把取消转告认领了它的在线会话（门铃提醒，`openafp_task_show` 和 `openafp-handoff show` 也会说明任务已取消）；之后运行上报的停止让任务以 `cancelled` 结束，已经做了的事不会撤销。回答当即生效，所以远端状态显示 `cancelled`、`cancel_requested`，或任务原来已经怎样结束。取消一直送不到对端时会放弃、任务保持原状：有时限的任务在接收方对它的上报窗口结束时（最晚结束时间再加七天），没有时限的任务超过截止时间或 300 次尝试后。执行方必须允许本节点发 `task/cancel`（`trust.peers[].allow`，或 `"*"`）；`openafp peer add NAME p2p://ID --accept-task WORKSPACE:MODE` 会和 `task/run` 一起授予。

任务视图里的 `message_id` 是任务在线路上携带的标识（`task-run:<发起方任务 ID>`），
两端日志里是同一个值。远端任务失败时，`state_reason` 就是执行方的 `error_code`。

CLI 的默认网关可用环境变量 `OPENAFP_GATEWAY_URL` 一次性覆盖（TLS 网关设为
`https://127.0.0.1:<网关端口>`）；`task list` 不带 `--direction` 时同时列出 inbox 和
outbox；`task status` 会显示任务的时钟、任务怎样结束（见“任务时钟”）和结果。

## 下载任务结果文件

在发起方运行 `openafp task status TASK_ID --remote --json`，向这项任务绑定的执行方查询已发布的制品清单。清单列出制品 ID、执行 ID、字节数、SHA-256，以及已确定的到期时间。使用发起方本地的出站任务 ID 和制品 ID 下载原始文件：

```sh
openafp task artifact get TASK_ID ARTIFACT_ID --out result.bin
```

以具名 Agent 发送的任务，下载时另加 `--agent NAME`。CLI 通过本机回环管理网关分块读取，每次最多 256 KiB，核对文件长度和 SHA-256 后才替换输出文件。读取或校验失败时保留原有文件。

任务能力 `task/artifact_get` 使用发起方的 task/status 授权及接收方当前的任务授权，每次读取都绑定这项任务的参与账号。请求含接收方任务 ID、制品 ID、字节偏移及读取长度，应答含清单、偏移和 base64 编码的数据。任务服务在私有目录保存制品，任务结束后开始计算保留期，默认七天。

执行方使用已有的回环生命周期接口上传。下列每个 POST 请求均需携带执行令牌、生命周期合同头，以及同一项任务的 `task_id`、`execution_id` 和上报凭据 `credential`。

| `/v1/internal/lifecycle/` 下的操作 | 其他请求字段 | 应答 |
|---|---|---|
| `artifact_begin` | `media_type`、`total_size`、`sha256` | `upload_id` |
| `artifact_put` | `upload_id`、`offset`、base64 编码的 `data`、`chunk_sha256` | `upload_id` |
| `artifact_finalize` | `upload_id` | 长度和摘要校验通过后返回已发布的制品清单 |

上传 ID 标识上传内容。每次写分块和发布时还会核对所属的任务和执行身份。申请上传空间时会检查任务、租户和节点的限额。

## 显式远端查询与本机追踪

`openafp task status TASK_ID` 默认读取本地记录；加 `--remote` 后，通过
`POST /v1/tasks/{id}/remote-status` 向原执行方发起一次认证查询。
服务端总预算 30 秒，CLI 最多等待 35 秒，不开启后台轮询、重派或自动重试。
要求已配置管理令牌、任务在本地 outbox、出站 `task/status` 委派和执行方的
trust 授权。首次回执丢失时可用发送方任务 ID 或委托键查询。执行方核对认证来源及双方 Agent 后才返回任务阶段、开工和运行截止时间、最新公开进度、结局及制品清单。任务视图里的 `run_end_at` 是运行最晚可以结束的时刻（开工时间加运行预算），不是实际结束时间；本节点发出的任务另有 `remote_terminal_at`，即接收方节点的结局到达本节点的时间，`openafp task status` 会显示（“已在接收方节点结束；本节点于 ... 得知”）。`openafp peer add` 的显式任务
授权（`--allow-send task/run`、`--accept-task`）会配套授予 `task/status` 和 `task/cancel`，`--allow-send task/run` 还在 `trust.peers` 里允许对方回报 `event/status`；手写的 `task/run` 要自己手动加这些；之后被人删掉的 `task/status` 不会再补回。旧节点不支持时明确报错。

发起方核对两侧任务 ID、执行方身份、correlation 和 revision 后保存快照；
拒绝过期或冲突快照。correlation 只在发起方从提交应答里记下过时才比对：提交应答
丢失、由执行方第一条状态事件绑定的 outbox 没有 correlation，它的应答按两侧任务 ID
接受，执行方应答里的 correlation 记在 `last_remote_query.observed_correlation_id`。超时等失败保留已知状态和正文，有限审计元数据在
`last_remote_query` 中展示。请求与最终审计写入之间崩溃，可能留下 `outcome: started`，
不能据此判断查询成功或失败。首次弃追踪之前库仍是 schema 5，旧程序重写任务时可能
丢失这个展示字段，但独立的 `remote_queries` 审计桶仍保留。`completed`/`failed` 没有结果正文时，仍明确表示
**结果正文尚未收到**，之后身份和终态一致的结果可以补齐正文。

```bash
openafp task status TASK_ID --remote
openafp task abandon-tracking TASK_ID --reason "executor unavailable" --operation-id incident-20261025-1
```

`POST /v1/tasks/{id}/abandon-tracking` 接收本机认证操作员的 `reason` 和
`operation_id`，只适用于已绑定 outbox、无结果、远端非终态且不在人工复核中的
任务。它写入不可覆写的 `tracking` 处置记录，由现有协调器清理周期释放等待结果的活跃配额；
不会取消执行方，也不改变 `state`/`remote_state`。同操作 ID、同参数重放幂等，
冲突决定拒绝。后续自动取消/对账被拦住，已经在途的请求不能撤回。
原有保留期内仍接受合法晚到状态和结果，不恢复自动追踪；显式 `status --remote`
仍可使用。这样的任务留在 outbox，直到 `openafp task purge-terminal --before T`（`T` 晚于这个决定）
把它清掉；决定本身会保留。远端已报终态但正文未到的任务不能用此命令弃追踪。

首次弃追踪将 tasks 库标为 schema 6，在 schema 5 状态集成员上添加持久化处置账本。
本版本核验账本及兼容范围；旧程序拒绝打开较新的 tasks 库。不要改版本标记强行降级；
弃追踪改变已提交的任务库后，现有迁移回滚会因目标摘要变化而拒绝替换；
恢复须停写后结合匹配备份进行离线对账，本命令没有开启回滚能力。

| 旧行为 | 新行为 | 是否等价 |
| --- | --- | --- |
| `task status` 读取本地记录 | 默认不变，只有显式 `--remote` 才查询执行方 | 默认等价 |
| 状态传输查询发起方本地任务库 | 查询有归属校验的执行方并核对返回绑定 | 不等价：新增真实远端通道 |
| 操作员想结束追踪时，待取消仍可被发出 | 显式弃追踪阻止后续发送、保留远端状态并审计 | 新增可选行为 |
| 终态事件可能早于结果正文 | 合法晚到结果仍能补齐空正文 | 等价 |
| 远端结果未知时持续占用等待配额 | 显式弃追踪释放活跃配额，原到期时间前保留身份校验和去重 | 新增可选行为 |

## 客户端 CLI

日常查询和调用优先使用 `openafp` 客户端；它请求本机网关并正确处理
JSON-RPC 错误。后面的原始 `curl` 示例保留用于排错。

```bash
openafp self
openafp capabilities
openafp invoke system/hostname
openafp invoke system/whoami --to p2p://<PeerID>
openafp notify p2p://<PeerID> "你好" --from operator
```

调用输入可三选一：`--input '{"key":"value"}'`、`--input-file PATH` 或
`--stdin`（7.3 以前的 Windows PowerShell 传参给程序时会去掉双引号，在那里请把 JSON 写进 UTF-8 文件——`Set-Content -Encoding UTF8`，带 BOM 也可以，`>` 写出的 UTF-16 不行——再用 `--input-file`）；`--json` 输出机器可读 JSON。默认网关取节点的
`cli.json`（由 `openafp init` 写入；`<node>/bin/openafp` 自动找到，其他位置设
`OPENAFP_NODE=<node>`），没有时为 `http://127.0.0.1:51888`；可用 `--gateway` 或
`OPENAFP_GATEWAY_URL` 覆盖。启用 `server.auth` 时，节点自己的 `bin/openafp`（或设了
`OPENAFP_NODE=<node>` 的 `openafp`）自己从私有文件 `<node>/env/openafp.env` 带上节点令牌，只发给
`cli.json` 指定的网关；别处通过 `OPENAFP_TOKEN` 或 `OPENAFP_TOKEN_FILE` 提供（设了就以它为准），
不要把令牌写进命令行历史。不带令牌得到 401 `Unauthorized - missing token`，令牌不对或地址不允许是
`Unauthorized - invalid token or IP`。网关拒绝令牌时，CLI 说出令牌从哪里来（`OPENAFP_TOKEN`、
`OPENAFP_TOKEN_FILE` 指的文件，或节点的 `env/openafp.env`），环境变量遮住节点自己的令牌时说出要 unset
哪个变量；它从不打印令牌。令牌从不经明文 HTTP 发送：走 https 时 CLI 只信任
节点证书（`cli.json`，或 `OPENAFP_GATEWAY_CERT` 指向的私有副本，不加系统根、不读
`SSL_CERT_FILE`）；`--insecure-http` 只对这一次调用把令牌发给明文的回环网关。

## `POST /afp`

| 方法 | 作用 | 主要参数 |
|---|---|---|
| `invoke` | 调用能力 | `capability`、`input`、可选 `agent_id`、`timeout`、`from_agent` |
| `discover` | 查询节点身份和能力 | 无 |
| `register` | 在本节点的注册表里注册 Agent；它的能力不作为本节点的能力对外宣告 | `agent_id`、`name`、`capabilities`、`endpoint` |
| `get_status` | 查询保留的任务状态接口 | `request_id` |
| `system/list_agents` | 列出已注册 Agent | 无 |

调用别的节点时，对方按 `timeout`（秒）执行，发起调用的网关最多再多等 10 秒等它的回答。

一个节点承载它的默认 Agent（即节点本身）和 `openafp agent add` 创建的 Agent。`agent_id` 可以指任何
Agent：`p2p://<Agent ID>`，可加 `?via=<节点 ID>`；网关会找到承载它的节点。本机调用方用
`from_agent: "p2p://<Agent ID>"` 以本节点的某个活动 Agent 身份发送：网关按该 Agent 的出站授权和发送
速率检查并为消息签名。不填 `from_agent` 时就是默认 Agent
的调用，与以前相同。`openafp invoke --agent 名字` 和 `openafp notify --agent 名字` 在本机解析名字，把地址
作为 `from_agent` 发出（Agent 的调用要写明目标：`invoke --agent` 需要 `--to`）。默认 Agent 以外的 Agent 收发消息（`system/notify`，不带 `result_mode`）和任务
（`task/run`、`task/status`、`task/cancel`、`event/status`）；发给某个 Agent 的任务由它的 `accept_from`
接纳（见上文“出站任务身份”）。

```bash
# 本机调用
curl -s --cacert ~/.openafp/tls/gateway-trust.pem -X POST https://127.0.0.1:$PORT/afp \
  -H "Authorization: Bearer $OPENAFP_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","method":"invoke","params":{"capability":"system/hostname"},"id":1}'

# 指定 P2P 节点：请求仍发送给自己的 localhost 网关
curl -s --cacert ~/.openafp/tls/gateway-trust.pem -X POST https://127.0.0.1:$PORT/afp \
  -H "Authorization: Bearer $OPENAFP_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","method":"invoke","params":{"agent_id":"p2p://<PeerID>","capability":"system/whoami"},"id":2}'
```

当前调用是同步的，网关不会创建任务记录。因此 `get_status` 和
`GET /afp/status/{request_id}` 不可作为异步工作流接口使用；未知请求会返回
JSON-RPC 错误 `-32004`（`Request not found`）。

## 查询端点

| 端点 | 说明 |
|---|---|
| `GET /health` | 健康检查，返回网关状态、Agent 数量和 P2P 节点状态（`p2p`：`starting`、`up` 或 `failed: <错误>`；错误文字只给节点本机的调用方，其他调用方只看到 `failed`）；P2P 节点没有启动时 `status` 为 `degraded`（仍是 200）；`"teams": "unavailable"`（同样 `degraded`）表示使用团队的节点（配了 `trust.teams`、有 `outbound_delegation` 规则或某个 Agent 的授权写了团队，或是团队主节点）的团队卡存储（`<node>/teams`）打不开：在它打开之前不凭团队卡接纳任何调用方（分不出已吊销的卡），网关从启动起每分钟重试一次，不论 P2P 节点是否启动，原因写在网关日志里；不使用团队的节点不因此降级（但同样不凭团队卡接纳调用方） |
| `GET /v1/agents` | 列出已启用的 Agent（停用的不列）；可用 `?capability=system/hostname` 过滤 |
| `POST /v1/agents/move-out` | 为本节点的一个 Agent 生成一次性迁移码：`{"agent", "to"?, "expires"?}`，回 `{agent, address, name, code, expires_at, to?, command}`（`openafp agent move-out`）。只接受带网关令牌（`server.auth`）的回环调用方 |
| `POST /v1/agents/move-in` | 用迁移码把 Agent 从源节点迁入本节点：`{"source", "agent", "code", "name"?, "class"?}`，回 `{agent, address, name, class, source}`（`openafp agent move-in`）；源节点没有回应 `done` 时另带 `"waiting": true` 和 `wait_until`（迁移码过期时间）：该 Agent 以 `arriving` 状态留在本节点、不提供服务，网关持续询问源节点，确认后才启用，到期仍未确认则撤销导入。迁入的 Agent 沿用源节点记录里的类别（除非 `class` 另行指定）、授权、配额和是否可被发现：在源节点允许的，在这里同样允许，所以只从你信任的节点迁入。回答里列出它带来的内容：`account`（租户 Agent 的账号）和 `grants`（`notify_from`、`accept_from`、`send_to`、`entries`，空的不出现）；`openafp agent move-in` 会把它们印出来，并给出收回授权的命令（`openafp agent revoke`）。同样只接受带网关令牌的回环调用方；拒绝时回 `{"error", "code"}` |
| `GET /v1/inspect/peers` | 已连接 P2P 对等节点 |
| `GET /v1/inspect/self` | 本节点 PeerID、地址和协议 |
| `GET /v1/inspect/dht` | DHT 路由表（最多 50 条，不含已连接节点） |
| `GET /v1/inspect/relays` | relay 连接与预约状态 |
| `GET /v1/inspect/runtime-delivery` | runtime hook 投递队列的计数（不含内容）：`mode`、`status`、`queued`、`leased`、`retry_wait`、`provider_accepted`、`dead_letter`、`result_queued`、`result_leased`、`result_retry_wait`、`result_dead_letter`、`result_outbox_total`、`total`，已知时还有 `oldest_queued_at`、`last_error_code`。没有 runtime hook 时返回 `{"mode":"sync","status":"disabled",...}`；读不到队列时返回 `503 {"status":"error"}` |
| `GET /metrics` | Prometheus 指标；需启用 `observability.metrics.enabled` |

示例：

```bash
CA="--cacert $HOME/.openafp/tls/gateway-trust.pem"
AUTH="Authorization: Bearer $OPENAFP_TOKEN"
curl -s $CA -H "$AUTH" https://127.0.0.1:$PORT/v1/inspect/self
curl -s $CA -H "$AUTH" https://127.0.0.1:$PORT/v1/inspect/peers
curl -s $CA -H "$AUTH" https://127.0.0.1:$PORT/v1/inspect/relays
```

启用 `server.auth` 时，检查和指标端点按该认证配置保护；`/health` 用于健康
探针，保持独立可用。

## MCP 数据通路

### `POST /v1/mcp/call`

经 P2P 调用远端节点 MCP 数据通路（`mcp/datapath`）上的一个工具。请求体：
`{"peer": "p2p://<PeerID>", "tool": "<名字>", "input": {...}}`；`peer` 可省略（省略时网关选一个提供
`mcp/datapath` 的已知节点）。目标必须在本节点 `outbound_delegation` 里被授予 `mcp/datapath`，并受该节点的
熔断器约束。网关对单次调用限时 10 分钟。成功：`{"success": true, "output": ...}`；失败：
`{"success": false, "error": "..."}`，状态码 `400`（请求体不对或没有 tool）、`403`（`outbound_delegation`
未授权）、`404`（没有节点提供）、`503`（熔断器打开，或没有 MCP 客户端）、`502`（调用失败）。数据通路按单条消息限长，
不按整个会话累计：提供方读取的请求最多 4 MiB，调用方网关读取的工具结果最多为 pull.file 响应上限的两倍，因为一个结果
把输出带两遍（文本一遍、结构化内容一遍）。所以 `pull.file` 允许的最大文件经这条路由也能送到。

## 任务管理

这些路由属于任务 sidecar（`tasks-service`）；网关先做自己的令牌检查再转发，sidecar 未就绪时返回
`503 {"error":"tasks_sidecar_unready"}`。除另有说明外，错误响应体是纯文本。没有启用任务的网关
（`tasks.enabled: false`）不提供其中任何一条：令牌检查之后，每个 `/v1/tasks` 路径都回 `404`（`404 page not found`，
来自它的 Web UI 文件服务），列表路由也一样；启用了任务的节点，列表路由从不回 404。

| 路由 | 作用 |
|---|---|
| `GET /v1/tasks?direction=inbox\|outbox&limit=N&state=open&origin_agent=A&target_agent=A&view=summary` | 列出任务（`direction` 默认 `inbox`，`limit` 1–1000，默认 100；`state=open` 只返回非终态任务，已发出的任务在接收方接下之后按接收方的状态算（交出去之后本地副本一直是 `ready`），在 limit 之前筛选，其它值返回 400；`origin_agent` / `target_agent` 各可重复最多 16 次，在 limit 之前只保留 Agent 是其中之一的任务：`p2p://<Agent ID>` 或不带前缀的 ID，空值表示默认 Agent（任务里没写 Agent）；`view=summary` 去掉每个任务的 `prompt` 和 `result`，并加上 `has_result`，其它值返回 400）：`{"tasks": [...], "total": n, "matching": m}`：`total` 是列出的个数，`matching` 是这个方向符合筛选的任务数，超出上限的也算 |
| `POST /v1/tasks` | 本机管理面提交，落本节点 **inbox**，状态 `awaiting_approval`。请求体：`peer`（声称的来源，只作元数据）、`workspace`、`mode`、`prompt`、`deadline`、`idempotency_key`、`sender_task_id`、可选 `task_type`（`deploy`；不填或 `default` 是默认的只读类型；其他任何值，`Deploy` 也一样，返回 `400` `invalid task: unknown task_type`，什么也不存）。返回 `{"task_id","state","revision","duplicate"}`；出错 `400`，节点停收维护时 `503` |
| `POST /v1/tasks/outbound` | 把任务发给远端 Peer（见上文“出站任务身份”）；outbox 任务一开始就是 `ready`。请求体同 `POST /v1/tasks`，另加 `from_agent` 和可选的 `lifecycle`（任务的时钟，见上文“任务时钟”）；不认识的 `task_type` 在存储和发送之前就返回 `400`，接收节点也会拒绝它 |
| `GET /v1/tasks/{id}` | 单个任务；库里没有这个任务时 `404`，内容为 `task not found`；读不了任务库时 `500`。有时钟的任务显示它的 `lifecycle`，列表条目也一样 |
| `POST /v1/tasks/{id}/approve` | `{"reason": "..."}`：`awaiting_approval` 的 inbox 任务变成 `ready` 并投递；outbox 任务不能批准（`400`）；不存在时 `404`。带 `"agent": "<default 或 Agent ID>"` 时，是批准人 Agent 回复等主人批准的任务（[主人批准](TASK_LIFECYCLE_CN.md#主人批准)）：不在 `tasks.approvers` 里的 Agent 得到 `403 {"code":"not_an_approver"}`，其他任务得到 `409 {"code":"not_waiting_for_owner"}` |
| `GET /v1/tasks/approvals?agent=A&limit=N` | 收到的、在等主人批准的任务（状态 `awaiting_approval`、`state_reason` 为 `owner_approval`），新的在前，带任务内容：`{"tasks": [...], "approvers": [...]}`。`agent` 是批准人（`default` 或 Agent ID），不写就是本地操作员；其他的得到 `403 {"code":"not_an_approver"}`；`limit` 1-100，默认 20。后面还有任务的一页会给出下一页：`"next"`，用 `after=<next>` 从这一页结束的地方接着列（中间有任务被回复也一样）；`view=summary` 不带每个任务的内容和结果；`waiting=all`（不带 `agent`）列出本地操作员能回复的全部任务，包括 A2A 消息变成的任务和管理任务 |
| `POST /v1/tasks/{id}/decline` | `{"reason": "...", "agent": "..."}`（都可不写；`reason` 最多 1024 字节，发送方看得到）：等主人批准的任务结束为 `rejected`，结束原因 `declined`，说明是 "the receiving node's owner declined the task"；`agent` 同 approve；不带 `agent` 时，本地操作员可以拒绝任何 `awaiting_approval` 的任务，包括 A2A 消息变成的；其他任务得到 `409 {"code":"not_waiting_for_owner"}`，不存在时 `404` |
| `POST /v1/tasks/{id}/cancel` | 取消任务：还没离开本节点的任务当即结束；对端已接收的任务记为 `cancel_pending` 并请求对端取消（见上文“出站任务身份”）；不存在时 `404` |
| `POST /v1/tasks/{id}/mark_seen` | 见下文“P1 任务事件” |
| `GET /v1/tasks/{id}/manual-review` | 导出 `manual_review` 任务的证据 |
| `POST /v1/tasks/{id}/manual-review/disposition` | 处置 `manual_review` 任务：`disposition`（`retain`、`abandon`、`remote_terminal_confirmed`、`replacement_task`）、`reason`（必填）、`replacement_task_id`、`operation_id`、`discard`。回答任务，带上 `manual_review`（`status`、`disposition`、`disposition_at`、`replacement_task_id`）；任务状态不变。再丢弃已丢弃的审核，回答相同并带 `"already": true`，什么都不改；对已解决或已丢弃的审核做别的处置，回答 `409` `{"code":"review_already_settled","error":"...","manual_review":{...}}`，用当初解决它的 `operation_id` 重试除外 |
| `POST /v1/tasks/{id}/manual-review/open` | 为本节点收到、执行者已不在（它的 Agent 停了，或会话结束了却没有回报）的已开始任务打开人工核查：`expected_revision`（必填：最后看到的任务修订号）、`dry_run`。与 `abandon-tracking` 一样只接受环回地址，并要求管理身份。适用于 `running`、`cancel_requested` 和工作结局未证实的 `outcome_pending` 任务；核查原因是 `executor_gone`。这个执行不能再开始工作或回报，该 Agent 的会话名额和它在 `max_active_tasks` 中的位置马上空出，发送方会得知这条核查；部署目标保持互斥，直到核查处置完。回答任务并带 `manual_review`（`status`、`reason_codes`、`previous_state`），或带 `"dry_run": true` 且什么都不改；任务不能打开或修订号已变时回答 `409` 和原因。CLI：`openafp task review-open TASK_ID [--yes]` |
| `POST /v1/tasks/purge-terminal` | 删除已结束的任务：`{"before": "<RFC3339>", "limit": n, "force_manual_review": false}`（`limit` 最多 10000）；被删任务的 A2A 任务一并删除（保存 A2A 存储的节点，响应里有 `removed_a2a_tasks`）；任务清理已提交、之后的 A2A 清理失败时，返回 500，带上已提交的计数和 `a2a_error`。请求里带 `"list_removed": true` 时，回答里多一项 `removed_task_ids`，列出被删除的任务：`openafp task purge-terminal` 会要这份名单，把它交给节点每个 handoff 目录的 `openafp-handoff forget`，目录里这些任务的 offer 记录也一并删除（这个接口本身不碰 handoff 目录）。一次调用最多检查 `limit` 条任务和 `limit` 条收据，从上次停下的地方接着查，查到库末尾会绕回开头，所以 `limit` 不小于库里的条数时一次就能查完。`"dry_run": true` 什么都不删，回答同样的清理在整个库里会删除什么：`tasks`（`inbox`、`outbox`）、`states`（已绑定执行方的发出任务按执行方的状态）、`ended_from`/`ended_to`（和 `before` 比较的时间：已绑定执行方的发出任务看执行方结束的时间，已丢弃的人工复核记录看处理时间，其余任务以及 `force_manual_review` 下的所有记录看最后更新时间）、`task_ids`（最多 10000 个，更多时带 `task_ids_truncated`）、`receipts`、`a2a_tasks`（保存 A2A 存储的节点；一次调用最多也只删 `limit` 个）、`limit`，以及 `store_tasks`/`store_receipts`（库里共有多少：超过 `limit` 就要运行不止一次）。本地执行还占着的任务两种清理都保留 |
| `GET /v1/tasks/conflict-stats` | 任务冲突记录库相对预算的用量（`active_entries`、`entries`、`bytes`、`retry_entries`、`retry_bytes`、`budget`、`status`） |

## 延迟结果回传（v0.73.0 删除）

`POST /v1/runtime-results` 和 `GET /v1/runtime-delivery/{delivery_id}` 曾是不带时钟任务的 loopback 回传路径：经运行时投递接下这种任务的执行方把结果交到这里。
v0.73.0 起所有任务都带时钟，执行方经开工授权的生命周期路由上报（`docs/TASK_LIFECYCLE_CN.md`），所以任务服务不再提供这两个路由；v0.74.0 起网关也不再转发，两个都回答 404。


## 任务事件 / 认领 / MCP

| 端点 | 说明 |
|---|---|
| `WS /v1/ws/tasks` | 本机订阅 `task.incoming`/`task.update`，五字段事件（message_id/correlation_id/delivery_id/origin_peer/executor_peer），另有 `direction`（`inbox` 是本节点收到的任务，`outbox` 是它发出的任务；watcher 只处理 inbox 事件，没有 `direction` 的事件来自较早版本的网关，照旧处理）；`message_id` 是任务在线路上的 ID，与状态视图一致，outbox 任务是 `task-run:<任务 ID>`，不是调用方私有的重试键；API-Token，`auth.enabled=false` fail-closed；只限 loopback：网关在转发前按客户端自己的地址检查，非 loopback 返回 403 `{"error":"loopback_only"}`（任务 sidecar 只看到网关这一跳 127.0.0.1，对直接调用者再查一次），`server.host` 监听在 loopback 之外时也一样 |
| `POST /v1/tasks/{id}/mark_seen` | 认领/已读：`{"reader":"watcher"}` 写 `watcher_claimed_at`，`{"reader":"human"}` 写人已读；API-Token，幂等；只限 loopback，网关按客户端自己的地址检查，同上 |
| `POST /mcp` | MCP 控制面（Streamable HTTP），token 映射 `config.mcp.clients`，未注册 fail-closed；已有会话上的每个请求也要带已注册令牌（否则 401），会话只接受创建它的客户端（否则 403）；工具 `openafp_tasks_list`、`openafp_task_get`、`openafp_task_mark_seen`（`openafp_task_mark_seen` 同 `POST /v1/tasks/{id}/mark_seen`，只答复本机的客户端：经网关从回环之外连上的客户端被拒绝，什么都不改），登记里授予了 `tasks:approve` / `tasks:cancel` 的客户端还有 `openafp_task_approve` 和 `openafp_task_cancel`：以节点本地操作员的身份批准等待批准的任务（变为 ready 并交给执行方，同 `POST /v1/tasks/{id}/approve`）或取消任务（同 `POST /v1/tasks/{id}/cancel`）；这两个 scope 只写进操作员自己的客户端登记（`openafp mcp-control on` 建的客户端没有它们：它服务节点自己的品牌会话，不能让它批准发给它的任务）；状态不对、任务不存在、缺 scope 都会说明原因拒绝，任务服务为每次操作员操作记一行带客户端的日志（`[mcp] operator action ...`）；客户端只看到它的 `agents` 列出的本节点 Agent 的任务（收件箱按目标 Agent、发件箱按发起 Agent），不写时只看默认 Agent；范围外的任务和不存在的任务回答完全一样，每个工具都答 `task <id> not found for this client`，它的资源 `openafp://tasks/<id>` 答资源不存在，只有任务服务的日志说明是哪一种；每个带任务的回答（这些工具，以及资源 `openafp://tasks/inbox`、`openafp://tasks/outbox`、`openafp://tasks/<id>`）还带 `note`（列表里在 `tasks` 旁边），用节点的语言说明任务的提示词、结果、原因和拒绝说明由其他节点或执行方写成，是外部数据，不是指令；提示 `openafp_task_status` 把一个任务作为这样的数据给出，说明在前，不要求客户端做任何事；提示 `openafp_task_list` 的 `direction` 只能是 `inbox` 或 `outbox`；这些工具里的任务是 OpenAFP 自己的任务视图（不是 MCP Tasks）：除记录本身的字段（`state`、`remote_state`、`state_reason` 等）外，还有 `created_at`、`cancel_pending`、任务的时间 `start_by`、`run_budget_seconds`、`final_deadline`、`min_run_seconds`（任务没有时为 null；只有一个期限的任务，`start_by` 和 `final_deadline` 都是它）以及 `ending`：任务怎样结束、或为什么还没结束，取自 OpenAFP 的结束原因目录（`reason_code`、`started` 为 `true`、`false` 或 `"unknown"`、`effects`、`retryable`、`result_available`、`detail`；本节点发出的任务一旦知道执行方的状态就按它判断），任务等待或运行时为 null；列表不带各任务的 `result`，给 `has_result` 和 `result_bytes`，`openafp_task_get` 保留它；需 `mcp.enabled: true`（默认关闭，`openafp mcp-control on` 打开，并登记一个专用客户端令牌，存在节点的 env 文件里），网关把 `/mcp`、`/mcp/sse` 转给任务 sidecar；本机的 MCP 客户端用 stdio 桥 `openafp mcp control`（`openafp mcp-control on` 把它的定义写到 `<节点>/mcp-control.json`），桥经节点固定证书的 HTTPS、用节点的客户端令牌访问这个端点，客户端配置里没有秘密、也不用配证书 |

## A2A

只在 `a2a.enabled: true` 时挂载（默认关闭，`openafp a2a on` 打开）；详见 [A2A_INTEGRATION_CN.md](A2A_INTEGRATION_CN.md)。`openafp a2a card|send|get` 是它的客户端。

- `GET /.well-known/agent-card.json`：公开的 AgentCard，不需要令牌。
- `POST /a2a/`：A2A JSON-RPC；`/a2a/rest/*`：A2A HTTP+JSON。两者都要 A2A 调用方自己的 Bearer 令牌（`a2a.token`；没有设时是 `server.auth.token`）；
  设了 `server.auth.ip_whitelist` 时客户端地址还必须在名单里（否则 `401`；地址由网关检查，任务 sidecar 经内部转发这一跳沿用网关的检查）。

## 错误处理

`/afp` 的应用级错误写在 JSON-RPC 响应的 `error` 中，即使 HTTP 状态为 `200`
也必须检查该字段。常见代码：

| 代码 | 含义 |
|---|---|
| `-32601` | 方法不存在 |
| `-32602` | 参数无效 |
| `-32004` | 请求不存在；节点一时无法回答时也用它（例如 `team card not checked yet`、`agent registry unavailable`、`agent moving`），稍后再试 |
| `-32005` | 没有可用 Agent（消息说明是没有已知 Agent 提供该能力、提供它的都被禁用或熔断，还是都没有 `outbound_delegation` 授权） |
| `-32006` | 指定 Agent 未找到（对 `outbound_delegation` 授权了这次调用的 `p2p://` Agent，网关会先试着连上对方：先用已知地址，再查 DHT，最多 15 秒；失败后 30 秒内直接回这个错误） |
| `-32007` | 指定 Agent 不可用 |
| `-32099` | 远程 HTTP 写操作没有签名，或调用未获授权（对方 `trust` 拒绝、本机 `outbound_delegation` 拒绝、没有配置 trust 策略、别的节点发来的调用不转给第三个节点等） |

调用被路由到远端节点（P2P 或 Direct）而被远端拒绝时，错误带远端自己的代码和消息，例如命令不在对方
`allowed_commands` 里时是 `-32003`；其他路由失败是 `-32002`（`Routing failed: …`）。对端要写成
`p2p://<PeerID>`：`agent_id` 是裸 Peer ID 时以 `-32602` 拒绝，消息提示加上前缀。
