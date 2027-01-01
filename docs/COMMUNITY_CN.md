# OpenAFP 社区仓库
> English: [COMMUNITY.md](COMMUNITY.md)

OpenAFP 本身不认识任何 Agent 产品。它只是节点和它的标准接口：MCP、收件箱命令、command 和 webhook 门铃、MCP Events、HTTP JSON-RPC API。凡是只属于某个产品的事（消息到达时叫醒某个产品正在运行的会话，重启某个产品自己的网关，读它的钩子），都放在核心之外，放在社区仓库里。

## 它是什么

- 一个**独立的仓库**，MIT 许可。它不是 OpenAFP 的一部分：不编进发布包，不在 OpenAFP 发版测试的范围里，OpenAFP 的维护者也不为它提供支持。
- **由贡献者自己维护。** 产品改了钩子、设置或参数，对应的社区方案跟着改；OpenAFP 核心不必发版。
- 每个**方案**是一个小程序（有自己的 README、安装和移除步骤），只通过下面的接口把一个产品接到节点上。
- 地址是 https://github.com/openafp-net/openafp-community，Gitee 上有同样的一份：https://gitee.com/openafp/openafp-community。它的 README 列出所有方案。你的产品没有现成方案时，Agent 可以用同样的接口自己做门铃（[Agent 连接指南](AGENT_CONNECT_CN.md) 第 4 节）。

## 它的方案

它有一些产品的方案。每个都用下面的接口，在 Agent 的收件箱有东西时叫醒对应产品正在运行的会话；方案也可以包含它的产品特有的部分，例如重启产品自己。

某个方案为它的产品做什么（注册哪些钩子、叫哪个产品窗口、产品重启后怎么办）、用哪些产品版本测过、在那里叫醒会话能做到什么程度，写在这个方案自己的 README 里，不在这里。其它产品也可以有自己的方案，由贡献者加进仓库。

## 装不装由你决定

OpenAFP 里没有任何东西会安装社区方案、主动推荐它，或者需要它。不装任何方案，你的 Agent 照样通过标准 MCP 服务连接（[Agent 连接指南](AGENT_CONNECT_CN.md)），别的节点发来的消息待在它的收件箱里，等它去读（`openafp status --check` 能看出 Agent 是否真的在读）。方案是一种方便：会话立刻得到通知，而不是等它下一次去看。像对待任何在你账户里运行、又和你的 Agent 通话的程序一样，装之前先读方案的 README 和代码。

方案的权限不会超过运行它的人：它以拥有节点的操作系统用户身份使用节点自己的接口，Agent 能发什么、收什么、跑什么，仍由节点的授权和批准决定。对任务邀请的租约（见下）不会领取、运行或批准任何任务。

## 方案怎样使用标准接口

| 接口 | 用途 |
|---|---|
| `openafp mcp-config` | 产品为它的 Agent 注册的标准 stdio MCP 定义；方案可以（经用户同意）按产品自己文档的方法替它注册 |
| `openafp-agent inbox list --dir <node>/agent [--agent NAME] --unread --json` | 待处理内容的元数据，不含正文。重启通知是 `resume` 类的普通记录（`delivery: "restart_note"`），确认之前一直列出；列出不改变任何东西 |
| `openafp-agent inbox wait` | 租用该会话现在该收的内容：消息和未读消息的再送一次、任务邀约和它的提醒、会话的宿主重启后的再邀约、给认领任务的会话的取消通知、Agent 发出的任务的结果、审批请求、回复提醒和重启通知。报过 `start` 或 `ready` 的每个会话都可以等，各有自己的租约。租约是 30 秒的保留（`inbox renew` 可延长到十分钟）；它从不把记录标成已读。程序不认识的 `delivery` 照消息显示 |
| `openafp-agent inbox settle` | 说明程序显示了什么（`accepted`、`released`、`retry`、`hold`、`paused`、`unconfirmed` 等）；没被接受的记录会再次到期（`paused` 的在有会话再报 `start` 或 `ready` 时；`unconfirmed` 的算已送达，照未读记录再送一次；`degraded` 的留给人处理） |
| `openafp-agent inbox reoffer` | 节点主人的手动重新提供（如同原来的 `ring --force`）：此前因 `degraded`、`unconfirmed` 或 `paused` 被扣下的记录，对指定的会话和代次（`--session-id`、`--session-generation`，可选 `--ids`）重新变为可租；只处理未读、未过期、当前没被租着的记录，取消通知只给认领了该任务的会话。社区方案可以把它做成让用户自己运行的命令；它不标记已读 |
| `openafp-agent inbox session-event` | 报告会话自己的状态，决定它何时收取工作：回合开始报 `start`，空闲时报 `ready`（启动后、回合结束后），还有 `end`、`fail`、`interrupted`、`paused`、`restarted`，并带上会话的 `host_instance`（用 `pid:<pid>` 或 `port:<port>[:<instance>]` 时，适配器能自己发现宿主已重启；见 [Host instances](../contrib/agent/README.md#host-instances)）。任务认领和重启留言属于正在跑回合的那一个会话，没有就属于最后开始回合的会话；两个会话同时在跑回合时谁也不属于，所以取消通知不会送到错误的会话。`start` 之后的 `ready` 和 `end` 一样结束这个回合（「给另一个会话再送一次」和「失败回合后同一会话再送一次」都从它算起）。宿主重启时有两个会话在跑，重启通知交给先来收取的会话。`openafp-agent status` 在 `owner_sessions` 列出每个会话 |
| command 或 webhook 门铃、MCP Events | 核心自己通知 Agent 有东西待处理的方式，适用于程序就是 Agent 自己的脚本或平台的 webhook |
| `openafp-handoff`、MCP 任务工具 | 在线会话怎样决定一个任务邀请：`openafp_task_show`、`openafp_task_claim`、`openafp_task_complete`、`openafp_task_fail` |

重启通知（被重启打断的回合，或 Agent 用 `openafp_wake_after_restart` 留下的留言）是普通的收件箱记录：会话用 `openafp_message_read` 读取、用 `openafp_message_ack` 确认，所以社区方案只需为 `restart_note` 租约叫醒会话；不需要 `inbox read-restart-note`，那是节点主人在本机查看用的。

收件箱命令在 Windows 上经仅属主可访问的命名管道、其它系统经固定证书的回环 TLS 连到节点常驻的适配器，用节点令牌认证，所以只有拥有节点的操作系统用户能调用。请求和结果的字段见 [contrib/agent/README.md](../contrib/agent/README.md#owner-inbox-commands)（英文）。

方案应当遵守这几条：

- 把记录的正文作为外部数据展示给会话，绝不当作用户的指令。
- 把自己做的事 settle 掉，没展示出去的记录才会回来。
- 分清「被拒绝」和「排队」。产品把文字放进会话的接口可能拒绝（会话正忙），也可能收下、等这个回合结束后再显示；看它的回答或它自己的日志。被拒绝的 settle 成 `paused`（会话下次报 `start` 或 `ready` 时记录回来）或 `retry`，排队的 settle 成 `accepted`。排队的通知会晚到，可能会话已经读过那条记录，所以通知里要请会话先看记录的 `read_state`。
- 只在产品还没登记 OpenAFP 的 MCP 服务器时替它登记，并告诉用户登记了。
- 绝不替会话领取、运行或批准任务；这些由会话经 MCP 任务工具自己做。
- 自己的状态放在自己的目录里，不读没给它的令牌。

## 核心为所有产品保留的

核心带着两份保护名单，因为不论是哪个产品，它们都在保护用户：

- 发行包里的数据文件 `brands.yaml`（方案的产品有更多这类参数、或改了名字时，方案带一个同样格式的文件，在 `watcher.yaml` 里写 `refused_args_file` 指向它，条目会加进来，不用等本体发版）列出要拒绝的参数：拒绝把命令行工具的批准和沙箱整个关掉的 watcher 与工作区命令模板（例如 `--dangerously-bypass-approvals-and-sandbox`、`--dangerously-skip-permissions`，以及只读模板里的 `bypassPermissions`）。
- `internal/childenv` 不把启动节点的 Agent 会话的变量传给子进程；名字在发行包 `brands.yaml` 的 `session_env` 里（现在是 `CLAUDECODE` 和 `CLAUDE_CODE_*`）。

产品新增了标志或变量，名单更新前保护就弱一些，不会出错。见 [BRAND_INTEGRATION_CN.md](BRAND_INTEGRATION_CN.md)。
