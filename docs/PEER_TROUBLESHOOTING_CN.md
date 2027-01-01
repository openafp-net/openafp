# 对端连不上时怎么排查：先分清是哪一层拒绝
> English: [PEER_TROUBLESHOOTING.md](PEER_TROUBLESHOOTING.md)

- 状态：现行（根据排障经验汇编；报错原文已对照代码核对）。
- 适用：任意平台的 OpenAFP 节点。配置字段的完整说明见 [双向权限](WATCHER_INSTALL_CN.md#双向权限提交方与执行方分别配置)和[入口身份、凭据与权限边界](INGRESS_AUTHORITY_MATRIX_CN.md)；网络层本身的问题见[OpenAFP 网络踩坑记录](NETWORKING_PITFALLS_CN.md)。

"连不上"至少有三层，判错层会改错配置：

1. **网络层**：请求能不能送到、回包能不能回来。只要拿到对端的任何回包（哪怕是拒绝），网络层就是通的。
2. **本机出站授权**：本机 `outbound_delegation.allow` 有没有给这个目标放行这个能力。
3. **对端准入**：对端 `trust.peers`（能力级）和 `tasks.accept_from`（任务级，还要对上工作区别名和模式）。

## 1. 看报错判断是哪一层

| 现象 | 哪一层 | 怎么办 |
|---|---|---|
| `outbound delegation denied for <目标> <能力>` | 本机出站授权，请求根本没发出去 | 本机 `outbound_delegation` 给该目标加这个能力 |
| `Permission denied: peer <你> is not authorized for capability "<能力>". Ask the node owner to add your PeerID to config.yaml trust.peers.` | **网络已通**，对端 trust 没收你 | 请对端把你的裸 Peer ID 和这个能力加进它的 `trust.peers` |
| 任务以 `rejected` 结束，原因 `peer_not_authorized` | **网络已通**；对端的访问规则不让你给它发任务（`-32099`：它的 `trust.peers` 或接收方 Agent 的授权里没有你，或者那个 Agent 已停用） | 请对端给你授权 `task/run`（`trust.peers`，或那个 Agent 的 `accept-from`），或者启用那个 Agent；然后发新任务。任务不会自己再发送 |
| 任务提交返回失败，日志里是 `task policy denied` | 字面像本机拒绝，**多数是对端的任务服务拒绝**后原路返回 | 任务会立即以 `rejected` 结束（原因 `peer_policy_denied`），`openafp task status` 列出对端接受你的工作区和模式（如果有；旧版本的对端不会说明）；发送前可用 `openafp task accepts --to p2p://<对端>` 询问。换成其中一个再发，或请对端把你加进 `tasks.accept_from`，工作区别名和模式要对上；只加 `trust.peers` 不够 |
| 502、`upstream_timeout`、超时 | 单看状态判断不了：`/v1/mcp/call` 的 502 包着这次调用返回的任何错误（`MCP call failed: <错误>`），包括对端发回的拒绝；超时只说明没有及时等到回答 | 先看状态后面的错误原文。再逐层查：本机 `outbound_delegation` 对这个目标和能力的授权、传输（对端进程是否在跑、`openafp peers` 里有没有它）、对端的入站证据（它的日志里有没有你的请求） |
| 拨号错误里有 `error opening relay circuit: NO_RESERVATION (204)` | 网络层：对端停着，或者刚启动不到一分钟左右，还没在中继上占到位置 | 等一分钟再试；Agent 的 `openafp_send` 和任务会自己重试。一直这样，就请对端运行 `openafp status --check` |
| 拨号错误里有 `certificate has expired or is not yet valid` | 网络层：两台机器的时钟相差超过一小时 | 把错的那台时钟校准（打开自动对时），再重启那个节点。时区不同没有关系 |
| 返回真实结果 | 全链路通 | — |

判断"任务被拒是哪一端"的三条证据：本机网关日志里请求确实发出去了；本机没有走 `task/run` 的本地处理；本机任务服务日志里没有拒绝入站的记录。三条都成立，拒绝就来自对端。

## 2. 对端说"发不过来"时，先查自己的日志

在本机网关日志里找 `[trust] PERMISSION DENIED` 加对端的 Peer ID。这一行是下面几种形式之一：

- `[trust] PERMISSION DENIED peer=<对端> agent=<Agent> capability=<能力> asked=<请求的能力>`：调用本节点。`agent` 是调用方（对端的默认 Agent 就是对端自己）；`capability` 是要加的授权（请求 `task/accepts` 时是 `task/run`）。
- 同样的行，`asked=` 换成 `reason=needs an exact grant naming the caller`：`system/exec`、`system/shell` 或 `pull.file` 没有精确授权。
- `[trust] PERMISSION DENIED caller=<Agent> node=<节点> ...`：调用本节点承载的默认 Agent 以外的某个 Agent（`target_agent=` 写明是哪个），或本节点自己的 Agent 调用本节点的默认 Agent。按 Agent 的 ID 或节点的 Peer ID 搜索。

然后：

- **有**：链路是通的（拒绝能原路返回，本身就证明请求到了），是本机 `trust.peers`（托管的 Agent 则是它自己的授权）少了这个能力，加上即可，不用查网络。
- **一条该对端的记录都没有**：说明请求没走到这道检查，但单凭这一点不能断定网络不通。先请对端查它自己的 `outbound_delegation` 对本机和这个能力的授权：发送方自己的拒绝（`outbound delegation denied`）根本不会离开对端。再在本机日志里找与这个请求有关的其他记录：任务被拒由任务服务记录（`task policy denied`）。两边都查不到任何记录时，才回到网络层查。

对端常把自己的出站拒绝描述成"网络不通"，以本机日志为准。

## 3. 出站和入站要分别验

- 我能调对端，不等于对端能调我：两个方向各自受对方的 `trust.peers` 和自己的 `outbound_delegation` 约束。
- 消息（`system/notify`）同样如此：我 → 对端看我的 `outbound_delegation`，对端 → 我看我的 `trust.peers`。只授权了 `task/run` 时，发消息会报 `outbound delegation denied ... system/notify`。
- 任务两边各要什么，按[双向权限](WATCHER_INSTALL_CN.md#双向权限提交方与执行方分别配置)一节：执行方给提交方 `task/run` 和 `accept_from`；提交方给执行方 `event/status`，否则执行状态回传会被拒（症状：结果其实已收到，对端却一直报 `event/status` 发送失败）。
- 验入站：`openafp task list --direction inbox` 里出现 peer 为对端的条目，才说明入站真的通了；peer 是自己的条目是本机自测留下的，证明不了授权链。

## 4. 几个容易误会的地方

- **node-only 节点收到消息但"没人接"**：日志里 `notification not delivered to a local runtime: runtime_hook is disabled` 只表示这个节点没有会话来接，正文已经完整记在日志里，不是投递失败。
- **请对端（Agent 执行器）回派任务**：不带 `--task-type`（或写 `default`）的任务，交给会话的授权范围是只读，对端会按约拒绝"派发新任务"。确实需要它回派时用 `--task-type deploy`，并在任务正文里写清这次只授权派发这一个动作。
- **对端修好之后**：看当初怎么结束的。没送到的（对端离线、连不上，或它回答稍后再试）会自动重试到任务的 `start_by`，等着就行。拒绝就是结束：以 `rejected` 结束的任务（`peer_not_authorized`、`peer_policy_denied`、`peer_task_too_large`）和被回答"没有权限"的消息不会再发；对端补上授权后要重新发送。`openafp notify` 没送到就不保存；Agent 的 `openafp_send` 会保存。

## 5. Windows 节点上的几个坑

- 在 Git Bash 里调用原生程序时，`/Query` 这类开关会被当成路径改写：设 `MSYS_NO_PATHCONV=1`，或把开关写成 `//Query`。
- 节点目录（含 libp2p 私钥这类要收紧权限的文件）放在支持 NTFS 权限的盘上：在不支持的盘上（例如 FAT32 或 exFAT 格式的数据盘）收紧权限会失败，把节点目录挪到 NTFS 盘即可。
- 节点目录放在直接建在某个盘下的新文件夹里（例如 `D:\openafp\node`）时会被拒绝，报 `directory grants write access to an untrusted trustee S-1-5-11 (NT AUTHORITY\Authenticated Users)`：这个文件夹从盘继承了该组的修改权限。报错会说出是哪个文件夹，以及去掉这项权限的两条命令（先 `icacls "<文件夹>" /inheritance:d`，再 `icacls "<文件夹>" /remove:g *S-1-5-11`）；运行后重试，或者把节点放在你用户配置文件里的文件夹中。
- 有的 Agent 工具（例如 WorkBuddy 的 Bash 工具）会把参数里的 `\` 改写成 `/`，而 `openafp-launch` 要求规范的 Windows 路径；遇到这种情况改用 PowerShell 启动。
