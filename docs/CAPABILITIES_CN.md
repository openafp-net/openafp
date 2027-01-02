# OpenAFP 能力清单
> English: [CAPABILITIES.md](CAPABILITIES.md)

本文记录当前网关实际注册和广告的能力。调用入口是 HTTP `POST /afp`
JSON-RPC 2.0；指定远程节点时，请仍请求自己的 localhost 网关，并将对方
PeerID 写入 `agent_id: "p2p://<PeerID>"`。

## 授权模型

`agent.local.enabled` 已移除。低风险内置能力默认注册；`system/exec`、
`system/shell` 和 `pull.file` 必须先有本机 `builtin_capabilities` 边界才注册。
是否允许某个远程 P2P 节点调用已注册能力，再由**接收方**的
`trust.peers[].allow` 决定：

```yaml
trust:
  default: deny
  peers:
    - peer: "12D3KooW..."
      allow: ["system/hostname", "system/notify"]
```

`allow: ["*"]` 会允许该 Peer 调用本节点除 `system/exec`、`system/shell`、`pull.file` 以外的所有已注册能力，
只应给完全可信的节点；这三项必须在 `allow` 里逐项写出（精确授权），通配符不含它们（`pull.file` 自 2026-10-16 起）。localhost 调用无需节点签名（开了 `server.auth` 的节点上要带网关令牌，`openafp init` 建的节点都开）；远程 HTTP 的写操作（`invoke`、`register`）
必须携带节点私钥签名。信息读取接口是否允许匿名访问取决于具体接口，不应把
“远程 HTTP 必须签名”误解为所有 HTTP 请求都需签名。

带网关令牌的本机调用（`server.auth` 关着的节点上，则是本机任何一个不是浏览器替别的网站发出的 JSON 调用）就是节点自己：
`trust` 对它不适用，它能调用节点提供的每一项能力，包括 `system/exec`、`system/shell` 和 `pull.file`，只受节点给这些能力设的限制。
所以能读到网关令牌的人就能以节点的账户运行命令；`server.auth` 关着时，本机任何账户的任何程序都能。
多人共用的机器上，保持 `server.auth` 开着，令牌只让节点的账户读。

`trust.peers[].peer` 写的是 Agent。节点 ID 指该节点的默认 Agent（即节点本身），也覆盖该节点的
`operator` Agent（节点主人添加、节点在其签名托管记录里担保的 Agent），从不覆盖 `tenant` Agent：
tenant Agent 只能用它自己的 Agent ID 授权。精确授权同样如此。这些列表是本节点默认 Agent 的授权；
本节点的其他 Agent 有自己的授权（`openafp agent grant 名字 notify-from|send-to|accept-from ...`；`accept-from`
授权用 `--workspace` 写明工作区），operator Agent 也接收 `trust.peers` 允许的
消息，以及 `trust.peers` 加 `tasks.accept_from` 允许的任务。默认 Agent 以外的 Agent 只用于收发消息
（`system/notify`）和任务（`task/run`、`task/status`、`task/cancel`、`event/status`，以及询问 `task/accepts`）；`system/exec`
等能力要发给节点本身。每个 Agent 都以自己的身份调用能力，
tenant Agent 也一样：它自己的节点按它自己的 `send_to` 放行（operator Agent 或默认 Agent 也可以按
`outbound_delegation`），本节点按上面所说、以它的 Agent ID 在 `trust.peers` 里授权。没有 shell 的 Agent
通过适配器的 MCP 工具做这件事（`openafp_invoke`、`openafp_query` 和 `openafp_dispatch`；见
[用 MCP 工具调用能力和发送任务](../contrib/agent/README.md#capabilities-and-tasks-from-mcp-tools)）。

节点也可以信任整个团队：`trust.peers` 不允许时，`trust.teams` 接纳持有该团队有效成员卡的调用方，
范围不超过卡上的能力和规则的 `allow`。它和 `trust.peers` 一起热加载；`system/exec`、`system/shell`、
`pull.file` 从不经团队授予：

```yaml
trust:
  teams:
    - team: "team:12D3KooW..."   # 团队 ID
      home: "p2p://12D3KooW..."  # 签发成员卡的节点
      allow: ["system/notify"]
```

## 内置能力

| 能力 | 输入 | 说明 | 风险与授权建议 |
|---|---|---|---|
| `system/discover` | 无 | 发现节点身份、版本和能力 | 已注册的本地能力，返回与 JSON-RPC `discover` 方法相同的内容；会暴露能力信息 |
| `system/list_agents` | 无 | 列出已注册 Agent | 可能暴露拓扑信息 |
| `system/hostname` | 无 | 获取主机名 | 低风险 |
| `system/whoami` | 无 | 获取当前用户 | 低风险，但会暴露主机信息 |
| `system/ip` | 无 | 获取出口 IP | 低风险 |
| `system/ifconfig` | 无 | 获取网卡配置（Windows `ipconfig`，其他系统 `ip addr` 或 `ifconfig`；进程树运行、不弹窗，10 秒上限，调用方更早的截止或取消优先；输出上限 64 KiB，截断时 `truncated: true`） | 会暴露网络信息 |
| `system/notify` | `message`，可选 `from`、`message_id`、`result_mode`（仅 `terminal`）、`correlation_id`（`terminal` 时必填） | 向一个节点发送通知；必须带 `agent_id`，没有广播（不带时返回 `-32602`） | 低风险；远程调用只能以本节点为目标 |
| `task/run` | 由节点发送，不用手写 | 在本节点落一条持久任务，经开工许可交给本机执行方；不带生命周期时限的 `task/run` 会被拒收，原因是 `task_clocks_required` | 授权的 Peer 能让本节点执行任务，只给可信节点；要求本机有任务子系统（持久任务库） |
| `task/accepts` | 无 | 列出本节点会在哪些工作区和模式下接受调用方的任务（发到 `p2p://<Agent ID>?via=<节点>` 时针对该节点承载的那个 Agent），由准入调用方 `task/run` 的同一套授权算出；没有授权适用时为空列表 | 准入与 `task/run` 完全相同，两个节点都看 `task/run` 的授权；它没有单独的授权，不能派任务的调用方会被拒绝。不会告诉调用方其他发送方的授权 |
| `system/runtime_result` | 终态任务结果 | 接收执行方回传的持久终态任务结果，返回带指纹的 ACK | 持久 runtime hook 支持终态结果时才注册；只经 P2P 直接接收，只收本节点登记过的关联、且来自该任务执行方的结果；HTTP `/afp` 调用被拒绝 |
| `pull.file` | `path` | 读取文件 | 默认不注册；配置绝对 `allowed_paths` 后才可用 |
| `system/exec` | `command`、可选 `args`（字符串列表；别的一律拒绝） | 执行命令 | 默认不注册；配置精确 `allowed_commands` 后才可用 |
| `system/shell` | `command`、可选 `args`（字符串列表；别的一律拒绝） | 执行命令 | 默认不注册；配置精确 `allowed_commands` 后才可用 |
| `system/list_capabilities` | 无 | 列出本节点已注册能力 | 可能暴露能力信息 |
| `system/team` | 由节点发送，不用手写 | 在团队主节点和成员之间传递成员卡和吊销清单 | 对每个已认证的对端提供，不需要信任授权；每种操作各查各的规则：主节点只回答成员和出示了该团队有效邀请的节点，卡和清单只收该团队主节点发来的，节点看到对方出示的成员卡时只告知自己在同一个团队里的卡，经它碰不到别的能力 |
| `system/agent_mcp` | 由节点发送，不用手写 | 把本节点托管的某个 Agent 的一个 MCP 方法从入口节点（该 Agent 的聊天应用在那里登录）转过来；Agent 适配器把它当作自己远程入口上的调用来执行 | 只有目标 Agent 自己的入口授权写了调用方节点才放行（`openafp agent grant NAME entry p2p://<入口>`，或 `openafp agent enroll`）；绝不经 `trust.peers`、通配符或团队放行，MCP 数据通道也不列出它。不服务节点的默认 Agent。需要 Agent 适配器（http provider 的 runtime hook） |
| `system/agent_move` | 由节点发送，不用手写 | 把本节点的一个 Agent 交给迁入它的节点（`openafp agent move-in`）：包的清单、包的各块，以及带该 Agent 新托管记录的 done | 只凭一次性迁移码接纳，迁移码由本节点所有者（`openafp agent move-out`）或该 Agent 自己生成，且只对它指定的节点有效；任何信任列表、通配符或团队都不授予它，本机程序也不能调用。包里有该 Agent 的密钥和邮件，迁移码只交给目标节点的所有者 |
| `node/health` | 无 | 报告本节点的服务：节点自己的 `gateway`、`tasks-service`、`agent`、`watcher`，（只有这些，不能指名别的服务）。每条给出运行/停止/失败/启动中（Windows 上还有「重启中」：计划任务在跑，但启动程序在一次次重新启动出错的组件）、从何时起、重启次数、上次退出码、是否有平滑重启 | 只读；默认不注册 |
| `node/logs` | `service`，可选 `lines`（1-200，默认 100） | 返回某个服务日志的最后若干行，发出前遮掉凭据，答案上限 8 KiB | 只读；日志仍可能暴露节点配置，其中的路径（含账户的用户名）照原样返回，只授权给信任的节点 |
| `node/start` | `service` | 拉起已停止或失败的服务；服务正在启动时拒绝；同一服务 10 分钟最多一次；启动失败时，错误照原样带上启动命令自己的输出，或节点缺少的程序的路径，其中可能有本机路径和用户名 | 会改动节点；默认不注册 |
| `node/restart` | `service` | 对节点自己的程序一律拒绝，它们没有平滑重启（用 `openafp stop` 和 `openafp start` 停止、启动节点）；启动中的服务同样拒绝；与 `node/start` 共用 10 分钟限频 | 会改动节点；默认不注册 |

示例：

```yaml
builtin_capabilities:
  system/exec:
    allowed_commands: ["hostname"]
    timeout_seconds: 10
    max_output_bytes: 4096
  pull.file:
    allowed_paths: ["C:/OpenAFP/shared"]
    max_file_bytes: 1048576
```

命令输出按文本返回且不丢字节：本来就是合法 UTF-8 的原样保留（只有输出到了上限被截断时，末尾半个字符才写成转义）；
`system/ifconfig` 调用的 `ipconfig` 已知按 OEM 代码页输出，先按代码页读；
其余不是 UTF-8 的，在 Windows 上按 OEM 代码页（中文系统 936）逐字转换，只取解码后再编码回去与原字节完全相同的字符；
其余字节一律写成 `\xNN`，不会变成替换字符 U+FFFD。Linux、macOS 不做代码页转换。
`max_output_bytes` 等上限按转换后的字节数截断，不切断字符。
`system/exec` 和 `system/shell` 的 `max_output_bytes`（默认 65536）最大 786432（768 KiB）：更大的值照样能加载，网关按 786432 用，并在启动警告里说明。
一次调用的回答以一个 P2P 回答能带的为限，即 JSON 编码后 1 MiB（编码会把 `<`、`>`、`&`、引号和控制字符放大到最多六倍）：会超出的输出在字符边界上截断，`truncated` 为 `true`。2026-11-13 之前，更大的回答在命令执行之后被调用方节点拒收，还计入本节点的熔断器。

缺失策略时能力表中不出现这三项；`trust` 中的 `allow: ["*"]` 也不会绕过本机边界。
命令白名单匹配可执行命令，文件根必须是绝对路径。每个节点负责人独立决定是否启用，
其他节点不能通过发现、信任或任务正文替它授权。

`allowed_commands` **只比命令名，不管参数**：参数由调用方任意给，没有 shell，进程以节点账户运行。
所以名单里不要放参数能执行别的程序、联网或写删文件的命令——解释器和 shell（`python`、`go`、`bash`、
`powershell`…）、`find`（`-exec`、`-delete`）、`git`（`-c` 等参数能执行命令）、`curl`、`wget`、`tar`、
`sed`、`cp`、`rm`、`systemctl` 等；也不要放读文件的命令（`cat`、`head`、`tail`、`grep`、`diff`、`journalctl`…），
它们能读节点账户能读的任何文件，包括网关令牌和节点身份密钥，`working_dir` 只是当前目录、挡不住绝对路径；
要传文件用 `pull.file`（它有 `allowed_paths` 和大小上限）。真正的边界是 `trust` 里谁持有 `system/exec`、`system/shell`
的精确授权（通配符 `*` 不含这两项，也不含 `pull.file`）：只给完全信任的节点。名单里出现上面这类命令时，网关启动日志和
`openafp config-check <config.yaml> --full` 会给出警告（不是错误：某个流程确实需要时可以保留，例如用 `git` 打包源码）。

Windows 上，目标是批处理文件（`.bat`、`.cmd`）的命令一律拒绝，经 `PATH` 和 `PATHEXT` 找到的也一样（`npm` 实际运行 `npm.cmd`）：
Windows 通过 cmd.exe 运行批处理文件，cmd.exe 会再解析一遍它的参数，调用方给的参数会被当作 cmd.exe 语法。请把程序本身
（`node.exe` 等）列入名单。Linux 和 macOS 不变。

Windows 上，名单里的命令带不带 `.exe`、大小写怎样都算同一个：调用方要 `HOSTNAME.EXE` 或 `Hostname`，运行的是名单上的
`hostname`，用的是名单上的写法。只去掉 `.exe`，所以 `hostname.cmd` 不算 `hostname`。Linux 和 macOS 照旧精确比较命令名。

### 只给一个节点的授权范围

`trust.peers` 的一条可以给自己对 `system/exec`、`system/shell` 或 `pull.file` 的精确授权加一个 `scope`：这个节点
可以运行的命令、可以读取的文件夹。对这个节点，范围代替全节点的 `allowed_commands` 或 `allowed_paths`；全节点的限制
（`timeout_seconds`、`max_output_bytes`、`max_file_bytes`、`working_dir`）照样有效，其他调用方仍用全节点的名单。
一条命令就把授权和范围写进同一条：

```bash
openafp peer add alice p2p://12D3KooW... --allow-receive system/exec,pull.file --commands hostname,whoami --paths C:/OpenAFP/shared
```

```yaml
trust:
  peers:
    - peer: "12D3KooW..."
      allow: ["system/exec", "pull.file"]
      scope:
        system/exec:
          commands: ["hostname", "whoami"]
        pull.file:
          paths: ["C:/OpenAFP/shared"]
```

`system/exec`、`system/shell` 只收 `commands`，`pull.file` 只收绝对路径的 `paths`，而且这一条的 `allow` 里必须授予了
该能力；`peer add` 不接受没有 `--commands` 的 `system/exec`、`system/shell`，也不接受没有 `--paths` 的 `pull.file`，
这三个也从不用 `--allow-send` 申请。命令的规则和 `allowed_commands` 一样（只比命令名，不管参数），范围里出现上面那类
危险命令时，网关启动日志和 `openafp config-check --full` 同样会警告。`openafp peer list` 在每个带范围的授权后面写出
范围，例如 `system/exec(hostname|whoami)`。`--commands` 和 `--paths` 用逗号分隔，也可以给多次；名字里带逗号的
文件夹不能这样给：直接写进 `config.yaml` 里这一条的 `paths:`。

没有 `builtin_capabilities` 配置、只有某个范围授予的能力，会以空的全节点名单提供，所以只有范围里写了它的节点能调用。
配置热加载时会重新读取范围；让节点开始提供一个原来没提供的能力的范围，要 `openafp restart` 之后才生效（热加载的日志会说）。

每次 `system/exec`、`system/shell` 调用都在网关日志里留一行：
`[exec] capability=<能力> from=<调用方 Peer ID 或 local> command=<命令名> args=<参数个数> outcome=ok|failed|refused duration_ms=<毫秒>`。
参数本身不记，因为参数里可能带令牌或密码。

## 团队互救

`node/health`、`node/logs`、`node/start`、`node/restart` 让受信任的节点照看另一个节点，而不开放原始命令。它们只接受一个固定的服务名，不接受路径、单元名或命令：
节点自己的服务（`gateway`、`tasks-service`、`agent`、`watcher`；没有任务子系统或适配器的节点，缺的服务报告为不存在）。服务名在运行前按固定形状校验，
实际工作由节点自己的 `openafp node` 命令完成，它和 `openafp start`、`stop`、`status` 用同一套节点程序管理（节点的程序都在 `openafp-launch` 之下运行，手动启动或登录时启动；不需要管理员权限，也不经过系统服务管理器）。

```text
openafp node health  [--dir DIR] [--json]
openafp node logs    --service NAME [--lines N] [--dir DIR] [--json]
openafp node start   --service NAME [--dir DIR] [--json]
openafp node restart --service NAME [--dir DIR] [--json]
```

授权前需要知道的规则：

- 正在运行、或启动器正在一再重新启动它（`restarting`）的服务保持原样：`node/start` 只回答它的状态。另一个命令正在处理这个节点时（启动、停止、升级或卸载拿着节点的运行锁），调用返回英文错误并拒绝。
- `node/start` 用于已停止或失败的服务；`node/restart` 一律拒绝，因为节点的程序没有平滑重启，也绝不硬重启——不提供 `kill`。
- 在 Windows 上 `node/start` 在网关里运行，处在网关的启动器为网关建的 job 对象里，这个 job 会随网关一起结束网关的进程。被启动组件的启动器会离开这个 job（启动器的 job 允许节点自己的 `openafp-launch` 应请求离开，别的都不用这个），所以它独立运行，网关停了它还在，`openafp stop` 像停其他组件一样停它。Windows 会把这样的程序移出上层每个允许离开的 job，直到第一个不允许的为止（[Nested Jobs](https://learn.microsoft.com/en-us/windows/win32/procthread/nested-jobs)），所以 OpenAFP 只离开自己的 job：节点本身是在另一个程序的、不许任何进程离开的 job 里启动的（有些终端和工具把它们的程序放在这样的 job 里）时，被启动的组件留在那个 job 里，和节点其余部分一样，回答的 `warnings` 会说明。以下情况 `node/start` 拒绝并说明原因：离开时会连带离开另一个程序的 job（它允许进程离开）；它运行在不是网关自己的 job 里（任务的 job）；网关是由早期版本的启动器启动的（升级后执行一次 `openafp stop` 和 `openafp start`）。在 Linux 和 macOS 上，启动的组件独立运行（自己的单元、launchd 作业或会话）。
- 同一服务 10 分钟内最多启动或重启一次；这个窗口在网关进程内存里，网关重启后清零。节点命令报告失败或拒绝的启动、重启（服务没装、正在启动）不占这个窗口；
  同一服务上一次调用还没结束时，再来的调用会被拒绝。因 60 秒上限被中止的调用算一次，因为服务可能还在拉起。调用方中途离开（HTTP 调用方断开连接）时，启动、重启照样执行到底，结果照常计入。
- 日志离开节点前先遮掩（`token`、`secret`、`password`、`apikey`、`credential`、`private_key` 的赋值，包括 JSON 字段，`Bearer`/`Basic` 值，以及长十六进制串），
  单个答案上限 8 KiB：最新一行单独就超过上限时，截到能放下并以 ` [truncated]` 结尾。日志文件只读最后 64 KiB；比这更长的最新一行整行省略（换成一行占位说明，答案标记为截断），因为它的开头没有读到，凭据的字段名可能就在那里。服务读 `<node>/logs/<service>.log`。
- 每次调用在网关日志里留一行：
  `[rescue] capability=<能力> from=<调用方 Peer ID 或 local> service=<服务> outcome=ok|failed|timed_out duration_ms=<毫秒>`。
- 成功的启动或重启还会通过本地 runtime hook（`system/notify` 走的同一条路）告知本节点自己的会话，人下次醒来就能看到。这条通知是结构化节点消息（`[openafp:msg rescue]`），适配器按节点语言显示。没有 runtime hook 时，审计行就是唯一记录。
- 四个能力默认全关：在 `builtin_capabilities` 下列出（不写任何字段——它们的策略就是"出现即开启"），并在 `trust.peers` 里授权。`allow: ["*"]` 仍不包含未注册的能力。
```yaml
builtin_capabilities:
  node/health: {}
  node/logs: {}
  node/start: {}
  node/restart: {}
```

## 脚本能力

可在 `config.yaml` 中声明脚本能力，无需修改 Go 代码：

```yaml
capabilities:
  - name: my/hello
    script: scripts/hello.sh
    timeout: 30
    input_schema:
      $schema: https://json-schema.org/draft/2020-12/schema
      type: object
      properties:
        name:
          type: string
      additionalProperties: false
    output_schema:
      $schema: https://json-schema.org/draft/2020-12/schema
      type: object
      properties:
        output:
          type: string
      additionalProperties: false
```

- 脚本必须位于网关工作目录的 `scripts/` 内，符号链接解析后也不能越界。脚本目录本身按真实路径比较：经符号链接、Windows 联接点或 8.3 短名（`C:\PROGRA~1`）到达的目录，以及 macOS 上的 `/var`、`/tmp`，不再把目录内的脚本全部拒绝；脚本路径上层某个文件夹写成 8.3 短名（`C:\Users\ABCDEF~1\...`）、另一边写全名时也不再被拒绝（v0.74.5 修复）；规则不放宽，脚本的真实路径仍须在目录的真实路径之内。节点程序的工作目录是节点目录，部署脚本运行的节点须核对实际工作目录；越界配置会让网关拒绝启动，热加载失败则保留旧能力目录。当前 `config-check --full` 不校验此路径边界，升级前须单独核对。
- `input_schema` 和 `output_schema` 均为可选项；原有的 `name`、`script`、`timeout` 配置无需修改即可继续使用。
- 非空 Schema 必须声明 `$schema: https://json-schema.org/draft/2020-12/schema`，每份 Schema 编码后不得超过 65,536 字节。`config-check --full` 按网关加载时同样的规则校验这两份 Schema（缺 `$schema`、超长、编译不过都会报错），以前要到网关启动才发现；它不读 `scripts/` 目录。
- Schema 顶层的 `type` 如果写了，必须是 `object`：能力的参数和结果都是 JSON 对象，MCP 工具也只接受对象 Schema。没写 `type` 的 Schema（例如 `{}`，或只有 `properties`）提供给 MCP 客户端时会补上 `type: object`。
- `input_schema` 只是给调用方的声明：网关调用脚本时**不按它校验输入**，参数原样传进脚本的参数和标准输入。脚本必须自己校验参数。
- Windows 上，脚本是批处理文件（`.bat`、`.cmd`）时调用会被拒绝：cmd.exe 在脚本启动前就会再解析一遍参数，脚本无从校验。请用程序（`.exe`）。
- 支持同一文档内的片段 `$ref`（例如 `#/$defs/item`）；为避免运行时网络或文件访问，不允许 URL、文件等外部 `$ref`。
- 修改配置后会由配置监视器原子更新脚本能力。配置或 Schema 校验失败时，保留上一版有效配置和能力目录。
- `system/discover` 返回脚本能力声明的输入、输出 Schema，调用方可据此生成参数或校验结果。
- 支持 `args`（字符串数组）和 `input`（stdin 字符串）；默认超时为 30 秒。
- 命名脚本能力固定运行配置的 `script`。调用方不能用 `input.script` 替换为其它脚本，即使位于同一目录也会明确拒绝；传入与配置完全相同的路径可兼容保留。脚本仍须通过目录和符号链接校验。
- 调用中的 `timeout` 只能是 1 到配置上限之间的整数秒；错误类型的参数或 stdin 会被拒绝。输出最多保留 64 KiB，超限返回 `truncated: true`，不是完整输出。
- 脚本及内置 exec/shell 子进程不继承 `OPENAFP_*` 节点环境变量及已知节点凭据值的别名，也不继承启动网关的 Agent 会话标识（发行包 `brands.yaml` 的 `session_env`，现在是 `CLAUDECODE`、`CLAUDE_CODE_*`；没有这个文件，exec 和 shell 不启动任何程序并说明原因）。模型提供商凭据（含 `ANTHROPIC_*`）、HOME、PATH 和代理设置保留；这不是文件系统或命令参数沙箱，命令白名单仍由节点主人配置。
- 脚本能力同样受接收方的 `trust.peers[].allow` 控制。

## 调用示例

```bash
# 查看本机能力（加 --json 看 Schema）
openafp capabilities

# 本机调用
openafp invoke system/hostname

# 调用指定 P2P 节点
openafp capabilities --to p2p://<PeerID>
openafp invoke system/whoami --to p2p://<PeerID>
```

需要传入 JSON 对象时，可以使用 `--input`、`--input-file` 或 `--stdin`
三种方式之一。以下是等价的原始 JSON-RPC 诊断命令（`PORT` 是节点的网关端口，即 `openafp ports` 里的 `server.port`）：

```bash
curl -s --cacert ~/.openafp/tls/gateway-trust.pem -X POST https://127.0.0.1:$PORT/afp \
  -H "Authorization: Bearer $OPENAFP_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","method":"invoke","params":{"capability":"system/hostname"},"id":1}'

# 调用指定 P2P 节点：请求仍发给自己的网关
curl -s --cacert ~/.openafp/tls/gateway-trust.pem -X POST https://127.0.0.1:$PORT/afp \
  -H "Authorization: Bearer $OPENAFP_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","method":"invoke","params":{"agent_id":"p2p://<PeerID>","capability":"system/whoami"},"id":2}'
```

目标节点必须已发现、可连接，并在它的白名单中允许你的 PeerID 调用所请求的
能力；否则请求会被拒绝。
