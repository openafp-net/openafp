# 从提交到取得任务结果

[English](TASK_LIFECYCLE.md)

发起方保存发件箱记录，接收方保存收件任务、开工决定和原执行上报的事实。因此，任务提交成功时，执行和结果交付都可能还没开始。

## 发起方可以查什么

以下命令使用**发起方本地的任务 ID**：

```sh
openafp task status TASK_ID --json
openafp task status TASK_ID --remote --json
openafp task cancel TASK_ID
```

第一条读取发起方记录，第二条向原接收方发起一次认证查询。如果首次回执丢失，会用原始委托身份找回接收方任务 ID。快照可包含任务阶段 `phase`、开工时间 `started_at`、运行截止 `run_end_at`、最近进展时间 `last_progress_at` 和公开说明、结局 `ending`、制品清单。任务若从未离开发起方（没有任何一次发送越过传输层），撤回会立即把它结束为 `cancelled_before_start`。否则撤回在接收方确认前保持待确认状态；任务的最晚结束时间（`start_by` 加运行预算）过去后仍没有接收方接受它时，撤回就此放弃；由于它的某次发送可能已经送到接收方并在那边开工，发起方按任务身份到接收方查询它（`awaiting_reconciliation`，见下文），从不按未开工结束。若撤回比任务先到，接收方会保留撤回记录到 `start_by` 加上时钟偏差余量，阻止晚到的任务开工。[远端状态和本机追踪](API_CN.md#显式远端查询与本机追踪)

A2A 将接收方本地待批准和已就绪都显示为 `SUBMITTED`。执行中、已请求取消和结果待核都显示为 `WORKING`。发起方可以据此了解任务进度，却不能从这些状态判断对方是否在电脑前、应用是否开着、队列里还有什么。MCP 的任务视图还提供时钟及适用的结局。

### 保存委托键

CLI 提交可能重试的任务前，先选定 `--operation-key KEY`。CLI 在联系网关前将原始请求保存到节点私有的 `cli-task-outbox`。相对时钟以首次提交时间为准。提交结果不确定时，CLI 会打印委托键。用 `openafp task intents [--agent AGENT] --json` 列出该发送方的委托键和目标，再用 `openafp task retry INTENT_KEY [--agent AGENT]` 重试原始请求。使用同一个节点和网关。用同一操作键提交不同参数会被拒绝。保存的请求在任务结束后删除（下一次 `task submit`、`task intents` 或 `task retry` 发现网关上它已不是未结束的任务），最晚在任务最晚结束时间之后的上报窗口（七天）过去时删除；带操作键时，任务的发送方 ID 和幂等键都由操作键推导，所以记录删除后重复提交，找到的是第一个任务，而不会再发出第二个。第一个任务清理掉（`openafp task purge-terminal`）并且收据过期之后，同一个键会发出新任务；第一个任务放弃过追踪（`abandon-tracking`）的除外，那个 ID 一直算用过。

直接提交或排队提交时，重试应沿用原发送方任务 ID、委托键和请求字段。第一次留空的时钟在重试时也留空，发送方会沿用第一次算出的时钟。同一个键下改动显式截止时间或运行预算会得到冲突。

如果原提交可能已经送到，后续重试却收到 `receiver_unsupported`，发送方会按原任务身份查询。只要还查不清，状态就保留为 `awaiting_reconciliation`。最晚开工时间过去后，此前是否已开工仍可能未知。在此期间发送方只查询状态。任务的最晚结束时间过去七天后核查仍未有结果（接收方的报告窗口已经关闭，不会再有消息），任务转入 `manual_review`，原因是 `submission_check_unresolved`；它不会被当作未开工结束。

还没有接收方接受的任务，到 `start_by` 时发起方就不再发送，因为之后任何接收方都不能再开工。在那之前，这样的任务不论失败多少次，都按封顶的间隔一直重发（接收方对重复发送是幂等的；v0.74.3 以前，可能已送到接收方的任务失败 300 次、约一天后就转入人工核查）。发起方的分发器每 15 秒一轮，每轮做到期的发送和核查，各个对端轮流，一轮最多 64 次尝试、最长 10 秒，没做完的留到下一轮；某个接收方的一次尝试失败后，这一轮不再给它机会，所以发给一个始终不接受任务的接收方的任务不会耽误发给其他对端的任务。从未离开发起方的任务这时以 `not_started_by_deadline` 过期：只有传输层证明一次发送什么都没离开本节点（拨不通对方或打不开到对方的流、连不上网关，或网关在发送前就拒绝了，比如出站授权已被收回；自 v0.74.3 起，发自或发给某节点默认 Agent 以外的 Agent 的任务也一样），这次发送才算没发出。其他失败，比如信封写出之后才出错或回答丢失，都算可能已经送到；之前的发送可能已经送到的任务，要等到最晚结束时间，好让已经接受它的接收方还能回报。到那时仍没有接收方绑定它，它就可能已在那边开工，因此从不按未开工结束：发起方按任务身份到接收方查询原提交（`awaiting_reconciliation`，同上），最晚结束时间过去七天后仍未查清就转入 `manual_review`（`submission_check_unresolved`）。它待发的取消在最晚结束时间放弃。对已绑定的任务，接收方一直不接受的取消在接收方对它的报告窗口结束后（任务最晚结束时间之后七天）放弃。

取消先于任务本身到达接收方时，接收方把它存为一个已取消的任务，这样任务本身晚到时也不会产生可执行的工作。接收方只为它能接收任务的发起方保存这种取消（发给默认 Agent 的取消，若 `tasks.accept_from` 没有列出该节点、节点上也没有团队条目，就拒绝），并且同一时间最多保存该发起方的 `max_pending` 条（没有授权条目时为 100），只在它们还能挡住任务的期间计数（到任务的 `start_by` 再加五分钟）；之后由清理（purge）移除。

## 接收方如何判断能否开工

| 任务记录中的时钟 | 含义 |
|---|---|
| `start_by` | 最晚开工时间。恰好到达这个时刻就不能再领。 |
| `run_budget_seconds` | 执行预算，从接收方持久记录开工授权的时刻算起。 |
| `final_deadline` | 可选的最终执行截止。填写时必须等于或晚于 `start_by`。 |
| `min_run_seconds` | 可选的最短执行时长。领取时剩余时间不足就拒绝开工。 |

不填时钟，发起端服务默认给 24 小时开工窗口和 24 小时执行预算，并受本端政策上限约束。接收端按自己的上限校验，超限可以拒绝。对其他节点发来的 `start_by`，接收端允许比自己的最长开工等待多出五分钟，以容纳时钟稍快的发起方（不填时钟的任务按发起方自己的最长等待、用发起方的时钟算出最晚开工时间；接收方时钟慢几秒时，以前要等差值过去才接受）。时钟被拒时，发起方投递错误里写的是 `reason=task_clocks_refused clocks=<哪一项>`（`start_by_beyond_receiver_wait`、`start_by_not_in_future`、`run_budget_out_of_range` 等），不再是 `upstream_error`。只填一个截止时间时，它**同时作为最晚开工和最终执行截止**。例如最终截止是 10:00，09:59 获准的任务最多只能再运行一分钟。默认允许申请的最长执行预算是七天，绝对时间统一使用 UTC。

部署任务必须显式指定最晚开工时间，前置条件中必须有非空目标和预期状态。可选的 `check` 说明如何核验。部署不能允许代做。标准化后的目标标识用于排除同目标的活跃部署；实际外部环境是否满足条件，仍由执行方核验。

`allow_stand_in` 允许接收节点的只读代做在任务到达一段时间后、收件 Agent 的会话仍未开工时代为开工；`needs_self` 则禁止代做。只有接收节点的主人开启了代做才会发生（默认关闭；见 [watcher 的只读代做](WATCHER_INSTALL_CN.md#只读代做)）：它以只读方式运行品牌的命令行，按主人的声明使用会话的账号，从不运行部署任务或托管租户 Agent 的任务。它申请的是和会话同一个开工许可，所以任务只开工一次，谁先申请谁开工。任务的 workspace 不在接收方 watcher 执行任务的范围（`allowed_workspaces`）里时，开工前就拒绝（`workspace_not_allowed`）。`task/accepts` 按节点的授权回答，不看 watcher，所以授权里写了 watcher 不运行的工作区，就会把节点随后拒绝的工作区告诉发送方：`openafp peer add --accept-task`、`openafp agent grant NAME accept-from` 和 Agent 自己的授权工具都不接受这种工作区，`openafp workspace remove` 也不会删掉仍被授权写着的工作区。

就绪的生命周期任务只能取得一次开工授权。任务库存下执行 ID、尝试 ID 和凭据摘要；在任务仍为 `running` 且尚未到运行截止时间时，同一执行方凭同一尝试和摘要可取回原授权。开工权限结束后，重放返回 HTTP 409 和 `start_permission_ended`。原执行仍可按上报规则提交结果。摘要中的十六进制字母可用大写或小写。已经开工的任务不能回到 `ready`。原执行可凭上报凭据提交结果、上报失败、登记待交付或确认停止。开工前，接收方可以拒绝任务并附可公开的理由；任务的事件带着这个结局和理由，发送方本机的 `task status` 就能看到（v0.75.1 之前只有 `task status --remote` 看得到）。

开工前可以撤回等待中的任务。对于已绑定的出站任务，发起方请求接收方取消；接收方若已授予执行权，执行中任务进入 `cancel_requested`。接收方以任务的状态作答；任务在那边已经结束的，答复是它的结局，不带结果，结果仍由执行方关于这个结局的状态事件带来（补上答复里没有的结果）。原执行提交的有效结果仍可被接受。取消请求本身不能证明工作已停，也不能撤销已发生的写入。到执行截止仍无结果或未能证实停下时，任务可以进入非终态 `outcome_pending`。原执行可以在执行截止后的七天内补交证据，这个窗口不会延长执行预算。已开工任务的状态事件在整个报告窗口内等候发起方：发起方连续几天联系不上，回来后仍会收到结果和结局，任务也不会因此转入人工核查。发起方的事件上限（`max_events`）只挡新任务和新的开工，不挡已开工任务的报告和结局，也不挡任何任务的结局和对它的取消：不论发起方有多少事件还在等候，尚未开工的任务到 `start_by` 照样结束，所有者也照样能取消它（v0.74.3 复审之前，上限满了会让这样的任务过了 `start_by` 仍一直停在 ready）。尚未开工的任务在还可能开工期间（直到开工，或到 `start_by` 结束为止）同样为发起方保留状态事件，不会因为发起方离开超过一天就转入人工核查。

当 watcher 重启后只能找到执行记录，无法核实原进程的结果时，会报告 `interrupted`。任务保留为 `outcome_pending`，工作结局待核实。处于 `outcome_pending` 的任务不再占用其 Agent 的会话名额（`max_active_per_agent`），也不再计入节点的 `max_active_tasks`：它的执行已报告工作完成（结果仍在交付），或它的会话已经结束（interrupted，或已过运行截止），所以该 Agent 可以开始下一个任务。工作结局未证实时，它仍保留部署目标的互斥。报告窗口结束时工作仍未知，人工核查记录的原因是 `report_window_ended`，而且它仍保留目标的互斥：报告窗口结束并不证明原来的工作已经停下。所有者核对目标后，处理掉这条人工核查（`openafp task review-dispose`，结案或丢弃）即解除互斥，清除该任务也一样。执行者在那之前就已经不在（它的 Agent 停了，或会话结束了却没有回报）时，所有者不必等最多七天：`openafp task review-open TASK_ID` 立即为 `running`、`cancel_requested` 或工作结局未证实的 `outcome_pending` 任务打开人工核查（原因 `executor_gone`）。不带 `--yes` 时只先问，不改任何东西。之后这个执行不能再开始工作或回报，即使它还在别处运行；该 Agent 的会话名额和它在 `max_active_tasks` 中的位置马上空出；发送方会得知这条核查；部署目标仍保持互斥，直到所有者核对目标并处理掉核查。节点从不自行判定执行者已不在。原执行仍可在报告窗口内提交可核实的结果。若后来确认工作已完成、结果待交付，公开结局和修订号会随之更新。内联成功回执需要可取的 JSON 结果，并须符合事件、存储和任务各自的上限。相同终报可以重放；结果、失败细节或副作用声明冲突时会收到冲突答复。

### 使用旧执行器的接收节点

生命周期任务需要能够领取开工授权的执行器。节点若配置为由旧 runtime hook 执行任务，会在新生命周期任务开工前以 `receiver_unsupported` 拒收。使用 watcher 的节点将任务留给获授权的执行方。旧投递回调无法终结生命周期任务。

v0.73.0 起所有任务都带时钟。不带时钟的 task/run（只有早于时钟的旧节点才会发）会被节点以最终拒收 `task_clocks_required` 拒绝；A2A 消息和管理面提交（`POST /v1/tasks`）只给截止时间，入库时按它得到时钟：可在截止时间前开工（不晚于节点允许的最长开工等待），并须在截止时间前结束。因此配置为旧 runtime hook 执行器的节点不再运行任何任务。此前存下的不带时钟的任务不再运行；任务服务启动时收尾：发出的任务改为接收方记录的终态（`state_reason` 为 `closed_out_from_receiver_state`，保留已存结果；对方已完成但结果没送到本节点的记为 `result_not_delivered`），已过截止时间、接收方没有记录结局的转人工复核（`closed_out_outcome_unknown`：旧版本接收方运行这种任务时一直显示 ready），收到的任务过了截止时间，已经开工或可能开工（已领取、已投递、存有结果）的转人工复核，否则由截止时间扫描结束，已在人工复核的保持不变。收尾从不自己断定任务没开工，写一行带各类计数的日志。

升级时，旧队列里的投递只有在持久记录能够排除此前启动过 provider 的情况下，才可以继续领取开工授权。缺失或含混的执行历史需要人工核对原目标和副作用，再决定是否重试。已授权的原执行仍可在报告窗口内交回结果。

## 主人批准

节点主人可以让某个发送方的任务先等他批准，再交给任务的目标 Agent：`tasks.accept_from` 的条目写 `approval: owner`（`openafp peer add NAME p2p://ID --accept-task WORKSPACE:MODE` 就会写上，除非加 `:approval=none`；`openafp team join` 写的条目也有），或者操作员 Agent 自己的授权（`openafp agent grant NAME accept-from SENDER --workspace W --approval owner`）。租户 Agent 的授权不能这样设：租户 Agent 是别人的。不写 `approval` 或写 `approval: none`，任务照旧立刻交给 Agent。

批准是按发送方算的：只要有一条适用于它的授权写了 `approval: owner`，或者它持有卡的某个团队的团队条目这样写了，这个发送方的所有任务都要等，不管在哪个工作区、由哪条授权准入（点名它的授权也一样），更宽、更早或更窄的授权都取消不了它。团队条目的批准对出示了该团队卡的成员有效（正常节点都会出示）；不出示卡的节点不会被认出是成员，所以要确保某个发送方一定要等，点名它的那条授权也要写 `approval: owner`。这样的任务存为 `awaiting_approval`，状态原因 `owner_approval`。批准之前没有执行方看得到它；它的时钟仍是发送方定的，没人回复的任务到 `start_by` 就按没开工过期（`not_started_by_deadline`），和任何没按时开工的任务一样。发送方看到 `remote_state` 为 `awaiting_approval`；`task/accepts` 的回答里，`owner_approval` 列出它的任务要等批准的工作区。

谁来回复：

- 本地操作员：`openafp task approvals` 列出等待中的任务和每个任务要做的事，`openafp task approve TASK_ID` 批准，`openafp task decline TASK_ID [--reason TEXT]` 拒绝。三个命令也管 A2A 消息变成的任务，那些只有本地操作员能回复。
- 批准人 Agent：`config.yaml` 的 `tasks.approvers`，用 `openafp approver add NAME` 设定（另有 `remove`、`list`、`clear`；`default` 是节点的默认 Agent），只能是默认 Agent 和操作员 Agent；默认为空。任务开始等待时会通知每一位：watcher 运行 adapter 的批准门铃（`watcher.yaml` 的 `approval_doorbell`，节点有 watcher 时由 `openafp approver add` 设置），Agent 的收件箱每个任务收到一条通知，像其他记录一样响门铃，各品牌都一样，品牌有自己的手机 App 的也会出现在 App 上。Agent 在它的 MCP 工具能连到网关时用 `openafp_query`（action `approvals`）和 `openafp_dispatch`（action `approve` 和 `decline`）回复，在节点的电脑上也可以用 CLI（那里没有网关 token 的品牌会话看不到这些工具；通知里两种都写了）。要在手机上回复：加一个操作员 Agent，把它注册到入口（`echo 'https://<入口>/join/<邀请码>' | openafp agent enroll NAME --entry -`，邀请码不会出现在进程列表里；见英文手册 "Agents on other nodes"），用 `openafp approver add NAME` 指定它，再把手机上的聊天 App 和它配对；入口会把它的调用转回本节点执行。

等待期间，任务的目标 Agent 看不到它要做什么（它的 `task_status` 不显示 prompt，MCP 控制面对操作员客户端以外的客户端也一样），这个 Agent 也不能自己去掉或放宽这条授权：`approval: owner` 的授权只有主人能改（`openafp agent grant|revoke`、`openafp peer add`）。没收到通知的批准人（门铃失败，或事件没到）会在 watcher 下一次对账时收到：对账一页一页读完所有等待中的任务（不带任务内容），不论前面有多少更新的任务在等。没有指定批准人的节点，watcher 用同样的办法通知节点的默认 Agent：每个在等的任务一条通知，叫它告诉使用者；它不因此成为批准人，不能用自己的工具读任务要做的事，也不能回复。`openafp workspace add` 写节点的 `watcher.yaml` 时一并写上批准门铃；`watcher.yaml` 里没有它的节点，升级时补上。

批准后任务变成 `ready`，立刻交给它的 Agent。拒绝后任务结束为 `rejected`，结束原因 `declined`，说明是 "the receiving node's owner declined the task" 加上给的理由，发送方看得到。批准人只能回复以 `owner_approval` 等待的任务，不能回复 A2A 消息或管理任务，也不能取消别的任务。每次回复任务服务都会记日志，Agent 回复的还会记在该 Agent 的 `audit.jsonl` 里。已删除的 Agent 的 ID 可能还留在 `tasks.approvers` 里；已经没有谁能以它的身份操作，`openafp approver clear` 清空这个列表。

**在手机上。** OpenAFP 把批准请求送进批准人 Agent 的会话；到手机上是品牌自己的 App。用 claude.ai 账号登录的 Claude Code（Claude 桌面版、终端或 VS Code 里）：打开 Remote Control（`/remote-control`），会话和其中的批准请求就在手机的 Claude App 里，在那里回答（Claude Code 的 channels 也能转到 Telegram、Discord 或 iMessage）。接在聊天平台（钉钉、Telegram……）上的 Hermes：Hermes 在那个平台上问你，平台自己通知手机，在那里回答。Mac 或 Windows 电脑上 ChatGPT 桌面版里的 Codex：手机 ChatGPT App 里的 Codex 连到那台电脑的会话（[远程连接](https://learn.chatgpt.com/docs/remote-connections)），请求就在那里，在那里回答（只装命令行版的 Codex 没有手机这条路）。WorkBuddy：它自己的手机 App 能把消息发进同一个会话，在那里回答。跑别家模型的 Claude Code（`ANTHROPIC_BASE_URL` 指向别处）或用 API key 登录：Remote Control 和 channels 用不了（Anthropic 的要求）；在电脑上回答，在会话里或用 `openafp task approve|decline`（Notification hook 接你选的推送服务可以通知手机，但不能回答）。

## 如何读结局

结局包含 `reason_code`、`started`（true、false 或 `"unknown"`）、`effects`、`retryable`、`result_available`，以及可选的经过过滤的公开说明 `detail`。部分代码表示仍在等待。结局表也会转换旧版本的原因代码，因此看到一个代码，并不表示所有适配器都已实现对应的状态转换。会话以只读范围完成任务（`openafp-handoff complete --scope read_only`）时，结果带 `effects` `none`（「它没有做任何改动」），这是会话自己的声明；其他结果不带 effects，显示为 `unknown`。

| 原因代码 | 含义及下一步 |
|---|---|
| `not_started_by_deadline` | 到期前未开工。接收方确认这项事实且结局允许重发时，可用新的截止时间另建任务。 |
| `declined`、`cancelled_before_start` | 未授予开工权。可查看拒绝理由，或保留撤回决定。两者都不要求自动重发。 |
| `refused`、`start_failed`、`receiver_unsupported` | 本次开工前被拒绝或失败。先修正输入、权限、执行器或版本问题。若此前投递回执丢失，仅凭后来一次拒绝仍无法断定整单未开工。 |
| `declined_after_start`、`precondition_failed`、`failed` | 已授予开工权。安排后续操作前，先核对上报的副作用和目标现状。 |
| `completed`、`completed_late` | 原执行已提交结果。服务把在运行截止时或之后收到的结果归为迟到；仅凭这个时间不能判定外部工作是什么时候做完的。 |
| `cancelled` | 已开工的生命周期执行上报了停止，先前的操作仍可能产生影响。 |
| `outcome_pending_work`、`outcome_pending_stop` | 尚未证实工作结局或是否停止。继续跟踪原执行，不重新开工。 |
| `outcome_pending_delivery`、`result_not_delivered` | 已知工作结局。前者仍可完成交付，后者记录完整结果无法取得。工作是否完成和结果是否送达应分别查。 |
| `awaiting_reconciliation`、`manual_review`、`unclassified` | 现有证据不足以确认重做安全。应与接收方对账，或由负责人核查原记录。 |

对于已记录原执行的生命周期任务，当前修订号的 `event/status` 可以携带结局。终态事件还可以内联不超过 32 KiB 的已存 JSON 结果。较大的结果、较早修订的事件不带内联正文；正文为空不能证明任务没做。发起方按修订号顺序应用生命周期任务的事件，但不等候缺失的修订号：每个事件都说明任务在该修订号时的状态。接收方的分发器每一轮发出到期的事件，各个对端轮流发送，一轮最多 64 个、最长 10 秒，没发完的留到下一轮。

## 执行方如何报告

使用任务认领凭据调用 `openafp_task_complete`，设置 `action: "progress"` 和 1–1024 个 UTF-8 字节的公开 `note`。报告进度后，任务继续运行，修订号不变；发起方用 `task status --remote` 读取进度。部署前先按任务中列出的目标和预期状态做检查。若前提不满足，提交 `action: "precondition"` 并跳过修改，可附公开的 `reason` 说明哪项检查不符；发起方看到 `precondition_failed` 和这个原因。watcher 运行的部署命令以 `precondition_failed` 本身，或同一行的 `precondition_failed: ` 加原因作为结果返回；它的模板必须从标准输入接收提示（`stdin_prompt`），否则任务以 `precondition_template_unsupported` 失败。收到取消请求后，等实际活动停止，再提交 `action: "stopped"`。handoff 命令行也提供 `progress`、`precondition`、`stopped` 三个子命令。
