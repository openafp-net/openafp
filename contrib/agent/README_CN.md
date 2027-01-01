# 节点收件箱适配器：任务结果与取消提醒

[完整英文手册](README.md) · [任务生命周期](../../docs/TASK_LIFECYCLE_CN.md)

## 任务执行中的取消提醒

发送方取消一个已经开始的任务时，适配器把一条 `reminder` 类记录（capability `openafp/task-cancel`，消息 ID `cancel-<邀请 ID>`）存入收件箱。主人用的收件箱命令（`openafp-agent inbox wait`，见英文手册）只把它租给**领取了这个任务的那个会话**：本地领取（stdio MCP 的 `openafp_task_claim`）只在不会认错时才记在某个会话名下，因为一次 MCP 调用本身不带会话名：该代数里唯一一个最近一次 `session-event` 是 `start` 或 `ready` 的会话；没有活动会话时，24 小时内唯一报告过的会话。同一产品的两个窗口共用一个绑定、同时活动时，领取不记在任何会话名下（`hook_claim_unresolved`），和 v0.76.6 一样。领取方不明（经远程入口领取、领取时没有会话报告过或有多个会话活动、读不到原邀请）、属于更旧的会话代数、或来问的是另一个会话时，这条提醒不会租给任何人：它留在收件箱里保持未读，由 Agent 经 MCP 读取，绝不会送到另一个正在工作的会话。 宿主会把工具结果交给工具钩子的程序，可以消除这个猜测：`openafp_task_claim` 成功后，向主人收件箱接口发 `claim-receipt`（`session_id`、`session_generation`、`record_ids` 填这个任务邀请，`receipt` 填这次工具回答结构化内容里的 `hook_receipt`），领取者就是这个会话，已在等的取消通知也改交给它（先报的算数；回答 `ok`、`refused`、`not_found`）。只有一个邀请第一次在本地领取成功时才有 `hook_receipt`，只有那个会话的工具钩子看得到；它不是任务的执行凭据。

租约（lease）只是预订：不会把记录标成已读，不会领取、运行或批准任务。每条被租出的记录用 `delivery` 说明它是什么：`message`（普通消息）、`task_offer`（等待决定的任务邀请）、`task_reminder`（同一邀请按提醒节奏再来：1、2、5、10、30、60 分钟，之后每小时，各带 ±20 % 抖动）、`task_reoffer`（同一会话报告了另一个 `host_instance` 或 `restarted` 后再提一次；另一台宿主上的另一个会话只是另一个窗口，不算重启）、`task_cancel`（上面的取消提醒）、`result`（本 Agent 发出的任务的结果）、`approval`（等节点主人批准的任务，发给批准人；租约不批准任何东西）、`reply_reminder`（本 Agent 发出的消息到期没有回复）、`restart_note`（重启留言）。`result`、`approval`、`reply_reminder` 像消息一样只租一次，没有再提醒。程序遇到不认识的 `delivery` 时，按消息显示（`kind`、`capability` 说明是什么）并签收。签收 `retry` 时，任务邀请按它的节奏，其余记录先等 1 分钟，再 2、4 分钟……最多 30 分钟，连续三次后 `status` 显示 `ring_retrying`；`paused`（会话现在没法显示）留到会话再报告 `start` 或 `ready` 时再提；`unconfirmed`、`degraded` 留给人查看，不会自动再提，`status` 用 `owner_review` 列出。Agent 仍用 MCP 任务工具领取、完成或失败，节点自己的批准设置（`tasks.accept_from` 的 `approval`、批准人）仍决定谁能执行什么。每条记录还带 `reply_to`（回复发件人该发到的地址：发件 Agent 不是它节点的默认 Agent 时是那个 Agent，否则是节点，一律 `p2p://<ID>`；本节点自己的记录没有）和 `owner_alias`（节点主人在 `config.json` 的 `peers` 里给这个地址取的名字；没有就不带，租户 Agent 看不到）。门铃只显示这两个，不显示发件方自己填的标签——那是节点外来的文字。

## 任务邀请的状态

对还开着的邀请，`openafp_task_show` 返回邀请正文并带 `offer_finished: false`；要按这个字段（或 `exit_code` 7）判断，不要按正文判断，正文里引用了"遇到 offer_finished 就停"这条规则。对已结束的邀请，`openafp_task_show` 返回 `offer_finished`，并给出交接工具记录的决定和结局，不含原提示词、结果正文和凭据。本地任务库的状态和版本要用节点的网关令牌查询，只有 adapter 自己的服务有令牌（入口上的工具），Agent 的 stdio MCP 服务没有，所以那里不带这一项，可用 `openafp task status <任务号>` 查看。每次重复提醒都在 adapter 审计日志里记一条 `ring_again`（用原记录 ID）。发起方取消了已开始的任务时，回答里还有 `cancel_requested: true` 和一段 `note`，说明要立即停止并用 `openafp_task_fail` 报告停止：会话一边做一边查邀请，就能在这里得知取消，也包括还没读到取消提醒的时候。拒绝或失败的原因到发起方是一行公开文字，最多 1024 字节，路径、地址和像密钥的内容会去掉；和会话写的不一样时，回答里的 `reason_shown` 就是发起方看到的（其余内容用 `openafp_send` 发）。发起方取消了已开始的任务之后，停止报告到发起方时不带原因，回答里的 `reason_note` 会说明。

## 会话不接门铃时

不管门铃是哪一种，本该送到会话的最早一条记录（已送出但未读、门铃一直按不成、送出后没有回应的待领取任务）等了两小时以上时，`openafp-agent status` 显示 `doorbell_unanswered`，`openafp status --check` 也从使用者这一侧显示同样的情况。设了 `notify_peer` 时，适配器服务每个这样的时段向那个节点发一条消息（同一绑定至少隔 6 小时）。

## 会话如何交付结果

已获开工授权的会话继续用 `openafp_task_complete` 交卷。结果能装入 32 KiB 的内联回执时直接返回。超过内联预算时，handoff 保留完整内容，先报告「工作已完成，结果待交付」，再经 watcher 分块上传；发布成功后，发起方收到预览、制品 ID、字节数和取件命令。旧版非生命周期任务仍使用原来的大小限制。大结果接口与取件权限见[任务 API](../../docs/API_CN.md)。

有本地文件的会话也可以单独上传；这项操作打印验证过的制品清单，任务仍由原执行明确交卷：

```text
openafp-handoff artifact --dir DIR --id OFFER_ID --credential C --file PATH [--media-type TYPE]
```

命令行模板只上传模板指定的结果文件或结果输出。诊断输出不作为附件交给发起方。接收方的制品上限默认是 16 MiB，实际以节点设置和可用配额为准。远程 MCP 单次 HTTP 请求另有 1 MiB 限制，包括 JSON 封装。

云端会话可在同一个 `openafp_task_complete` 工具内分块上传。每次都传入任务 `id` 和认领时取得的 `credential`。

1. 调用 `action=artifact_begin`，传文件总字节数 `total_size`、全文件的十六进制 `sha256` 和可选的 `media_type`，保存返回的 `upload_id`。
2. 逐块调用 `action=artifact_put`，传 `upload_id`、原始字节偏移 `offset`、该块的十六进制 `sha256` 和 base64 编码的 `data`。每块原始数据最多 256 KiB。调用中断后可以用相同参数重试。
3. 调用 `action=artifact_finalize` 并传入 `upload_id`，核对返回清单中的字节数和摘要。此时任务仍在进行。
4. 要交卷时，再调用同一工具，传 `scope`、清单的 `id` 作为 `artifact_id`，省略 `action`。可另附 `result` 预览，最多 1024 个 UTF-8 字节。

## 只读代做

只读代做默认关闭，只有节点主人在私有的 `watcher.yaml` 里写 `stand_in` 才会打开（见 [watcher 的只读代做](../../docs/WATCHER_INSTALL_CN.md#只读代做)）。会话在任务到达一段时间后仍未开工、发送方又允许代做时，watcher 以只读方式运行品牌命令行，和会话抢同一个开工许可，谁先申请谁开工。没有配置时自检显示"不适用"；开启后 `openafp status` 读取 watcher 自己的预检记录，预检失败时显示失败原因，`openafp status --check` 在失败期间判为失败。预检失败时代做关闭，任务照旧等会话，`openafp notify-peer p2p://ID` 指定的节点（写在 `watcher.yaml` 的 `notify_peer`）会收到一次通知。部署任务、需要本人的任务和托管租户 Agent 的任务不代做，node-only 的直接执行模板也不属于代做。

## 找回已提交的委托

如果可能重试，在调用 `openafp_dispatch` 的 `submit` 前保存 `operation_key`。适配器先保存发送账户、原始目标和路由提示、任务内容、绝对时钟，然后立即返回 `intent_key`。这是本机已接单的凭据。用它查询状态或取消。相同账户用相同操作键重试会取回原委托；参数冲突会被拒绝。丢失第一次回复且没有操作键时，用 `openafp_query` 的 `tasks_list` 查看自己的发件箱。两个账户可以各自提交相同内容。

暂时无法解析目标时，委托等待至最晚开始时间。权限拒绝会结束尝试。部署委托需要明确的 `start_by` 和 `precondition {target, expected, check?}`。结果送回发送账户的收件箱。

已结束的委托（已存好、已了结、被拒、过期、已取消）在最后一次变化后保留 7 天，操作键也记 7 天；之后用任务号（`sender_task_id`）找到任务。提交没写 `sender_task_id` 或 `idempotency_key` 时，两者都由操作键算出，所以委托删掉以后再用同一个操作键提交，发出的仍是同样的编号：节点按它们找到第一个任务，不会再建第二个（在它还保留那个任务或其回执期间回答 `idempotency_conflict`）。一个 Agent 等待交给本节点的委托最多 100 个（超过时提交被拒，代码 `too_many_task_intents`），总共最多保留 1000 个，到上限时先删最早结束的。提交没有得到可用回答、本节点任务服务里又没有这个任务的委托，在最后一次提交开始 5 分钟后结束：撤回的为已取消，过了最晚开始时间的为过期。只有任务状态路由回答 `404` 且内容是 `task not found` 才算没有这个任务；别的回答都让委托继续等。发件箱请求或委托文件内容损坏时（不是有效 JSON、编号不符、内容与摘要不符），文件改名为 `<名称>.unreadable` 放到一边，写入审计并在 `status` 中显示（`file_set_aside`），其他发送和其他 Agent 照常进行；损坏的发送请求记为失败（代码 `request_unreadable`）。

等待提醒默认关闭。提交时设 `remind: true`，四小时后若仍未开工，会提醒一次；可用 `remind_at` 指定时间。最晚开始时间在四小时以内的任务只报告结局。其他往来消息不会推迟提醒。

## 执行方报告

在现有 `openafp_task_complete` 中提供任务 `id` 与认领凭据 `credential`。用 `action=progress` 和 `note` 上报 1–1024 个 UTF-8 字节的公开进度。部署前检查任务列出的目标、预期状态和可选检查；不满足时选 `action=precondition`，并跳过写入；可以同时给一个公开的 `reason`，写明哪项检查没通过，发起方看到任务以 `precondition_failed` 结束并带这个原因，过滤方式和失败原因一样（一行，最多 1024 字节，去掉路径、地址和像密钥的内容；和写的不一样时，回答里的 `reason_shown` 就是发起方看到的，并附 `reason_note`）。收到取消请求且实际停止后选 `action=stopped`。这些操作也能通过同名 handoff 子命令执行。

## 主人批准

节点主人可以让某个发送方的任务先等他批准：`openafp peer add NAME p2p://ID --accept-task WORKSPACE:MODE:approval=owner`，或操作员 Agent 的 `openafp agent grant NAME accept-from SENDER --workspace W --approval owner`。`openafp approver add NAME` 指定谁能回复（`default` 是默认 Agent，只能是默认 Agent 和操作员 Agent，`openafp approver clear` 清空）。任务开始等待时，watcher 运行 `openafp-agent approval` 把一条通知放进每位批准人的收件箱，像提醒一样响门铃；批准人用 `openafp_query`（action `approvals`）看任务要做什么，用 `openafp_dispatch`（action `approve` 或 `decline`）回复。经远端入口连上的聊天 App 用的是同样的工具，所以可以在手机上回复。租户 Agent 不能批准。详见 [任务生命周期：主人批准](../../docs/TASK_LIFECYCLE_CN.md#主人批准)。

## 确认 Agent 已连上

`openafp status --check [--timeout 时长]` 在节点自己的状态之后，回答最要紧的一个问题：节点的 Agent 真的在读它的收件箱吗？它经网关给节点自己的 Peer ID 发一条带标记 `check-session <nonce>` 的测试消息，走每条消息都走的路（网关的运行时钩子到本适配器的接收端），再运行 `openafp-agent check --nonce`：最多等 30 秒让消息到达默认 Agent 的收件箱（没到就是「未送达」，说明这条路不通），然后最多等 2 分钟（`--timeout` 可改），等 Agent 用 `openafp_message_read` 读取**并**用 `openafp_message_ack` 确认。单独运行、不带 `--nonce` 的 `openafp-agent check` 才把测试消息直接放进收件箱，不经过网关。然后打印「已连通」（退出码 0）或「还没读到」（退出码 1），并说明消息停在哪里：仍未读、已读取但未确认，或已确认但没读过正文（只确认不算）。门铃或租约只是“送出”并不能说明 Agent 在读，所以不算数。


本机会话可以用 `openafp_wake_after_restart` 登记一份留言（最多 1,000 字节），记在它所属的会话名下：正在跑回合的那一个会话，没有就是最后开始回合的会话。新的留言取代旧的；登记后 24 小时内没有重启就作废（同 v0.76.6）。登记时的宿主重启后（发现那个宿主已不在，或会话自己报告了另一个宿主或 `restarted`；见 Host instances），留言存成一条 `resume` 类的消息：`openafp_inbox` 会列出，用 `openafp_message_read` 读（「重启前（…）你要求用这句话叫醒：… 请接着做，照常回报。」），在 `openafp_message_ack` 之前一直保留，以 `restart_note` 租出。被重启切断的回合另有 v0.76.6 自己的通知，也是这样一条消息：看看当时在做什么，接着做，照常回报；如果是人停掉了那件事，就什么都不做。两者互不取代。投递或签收通知都不会启动任何工作。没有程序报告会话（只经 MCP 连上的 Agent），或有多个会话在跑回合时，工具回答 `registered: false` 和原因；否则回答 `registered: true` 和 `expires_at`。重启通知不会送到远端入口。宿主重启时同一个 Agent 有两个会话在跑，留言和通知交给先来收取的那个会话，不一定是重启后新开的那个（同 v0.76.6）。

已投递但还没读的消息，会再投递一次（`delivery: "message_reminder"`）：拿到它的会话的宿主重启后一次；此外另有一次，给别的会话（第一个会话在投递之后开始的一个回合结束后，或 30 分钟后），或在回合失败之后给同一会话。与此分开计数，拿到它的会话在投递之后的回合结束时会再拿到它，最多 3 次、每个回合结束一次（v0.76.6 的回合结束再提），而且只在 `wait_ms` 为 0 的 `wait` 里，即会话自己在回合里的钩子（例如 Stop）：只在会话空闲时等待的程序拿不到，所以这个提醒不会自己叫醒会话。主人仍可在本机用 `openafp-agent inbox read-restart-note` 看原文。

节点主人可以手动重新提供（`openafp-agent inbox reoffer`，相当于 v0.76.6 的 `ring --force`）：此前因 `degraded`、`unconfirmed` 或 `paused` 而被扣下的投递，对指定会话重新变为可租。命令行用 `--dir DIR [--agent NAME] --session-id ID --session-generation N [--ids ID,...]`（不读标准输入），程序也可以在标准输入给出 JSON 请求（`session_id`、`session_generation`、可选的 `record_ids`，最多 100 个，不给则为该绑定的全部记录）。只处理仍值得投递的未读记录：24 小时内的消息、结果、批准通知和回复提醒，截止时间前且未决定的任务邀请，只给认领了该任务的会话的取消通知，以及该会话 24 小时内的重启留言。已读或已确认的、已过期的、以及当前正被租约占着的记录（绝不重复租出）都不会重新提供；记录本身的时间表（`hold`、被拒后的退避、任务邀请的提醒时间）照旧，到期时由下一次 `wait` 租出。回答 `ok` 时，`record_ids` 是重新变为可租的记录，点名但未改动的记录各有一条 `skipped`（`record_id` 和 `reason`：`read`、`expired`、`decided`、`leased`、`not_claimant`、`not_this_session`、`not_held` 即没有被扣下、`not_deliverable` 即收件箱不租它、`not_found`）。`session_mismatch` 表示该代次的当前会话是另一个，`superseded` 表示代次已前进。重新提供不标记已读，也不认领、执行或批准任何东西；适配器的审计日志会记下（`inbox_reoffer`）。

`session-event` 的 `start` 表示一个回合开始（产品有回合 ID 时带上 `turn_id`），`ready` 表示会话空闲、可以接活（会话刚启动、回合结束后）。两者都让会话来取内容。最近一次事件是 `start` 时宿主重启，该会话会收到一条固定的“上一回合被中断”通知。

## 门铃与入口的设置命令

不必手改 `agent/config.json`：`openafp doorbell command PATH [--arg ARG]... [--timeout SEC]` 写命令门铃；`openafp doorbell webhook URL [--auth none|bearer|standard-webhooks] [--secret-file FILE] [--header NAME:VALUE]` 写 webhook 门铃，并把密钥随引用它的配置一起复制到节点私有的 `agent/webhook-<id>.secret`（每个 webhook 地址一个文件；不再被任何 webhook 引用的密钥会被删除）；命令门铃每次最多运行 600 秒；两者都按本适配器自己的规则检查写入的内容，所以重启后适配器能启动；`openafp doorbell off` 回到纯 MCP 收件箱。入口放在你自己的 TLS 前端之后时，用 `openafp entry off --url https://NAME`（v0.76.6 setup 的 `--remote-url`）。`openafp notify-peer p2p://ID` 设置门铃无人回应时要告知的节点（同时写入 watcher 的 `notify_peer`）。`openafp status --check` 经网关发测试消息（`openafp-agent check --nonce`），`--peer` 做往返检查（`openafp-agent check --expect-roundtrip`、`--wait-roundtrip`）。
