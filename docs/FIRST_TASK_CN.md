# 两个 Agent 之间的第一个任务
> English: [FIRST_TASK.md](FIRST_TASK.md)

大约 10 分钟。一台电脑上的 Agent 把一次代码审查交给另一台电脑；第二台电脑在项目文件夹里运行它，结果回到第一台。任意两个品牌都一样，因为 OpenAFP 的接口与品牌无关：不同的只是第二台电脑上运行任务的程序（第 3 步）。下面的步骤不写任何品牌；手工搭节点见[快速部署指南](QUICKSTART_CN.md)。

## 开始之前

- 两台能上网的电脑，Windows、Linux 或 macOS。不必在同一个网络里，也不用开端口：节点经 OpenAFP 的中继互相找到。两台都不需要管理员权限。
- **电脑 A**：发任务的 Agent，装好并登录。
- **电脑 B**：运行任务的程序。选一条命令的绝对路径，它从标准输入读任务的提示词，在项目文件夹里干活（某个 Agent 的非交互命令行，或你自己的脚本）。想让任务交给一个已经开着的 Agent 会话，见 [BRAND_INTEGRATION_CN.md](BRAND_INTEGRATION_CN.md) 和 [COMMUNITY_CN.md](COMMUNITY_CN.md)。
- 电脑 B 上任务可以运行的项目文件夹（绝对路径）。下面把工作区叫 `work`。

## 1. 两台电脑都安装 OpenAFP

Linux 或 macOS 上运行第一条，Windows PowerShell 里运行第二条：
```bash
curl --proto '=https' --tlsv1.2 -fsSL https://install.openafp.net/install.sh | bash
```
```powershell
irm https://install.openafp.net/install.ps1 | iex
```
脚本下载发布版、核对 SHA-256，把节点装进你自己的账号（`~/.openafp`），启动它并打开登录时启动，最后打印节点的状态。用你自己的账号、在正常登录里运行（不要用 `sudo` 或 `runas`）。在 Windows 上，装完后开一个新的 PowerShell 窗口：安装脚本把 `openafp` 加进了 PATH，只有新窗口看得到。有入口发来的邀请时，改用邀请里的两条命令。Agent 在一台会把“交给 shell 运行的下载脚本”报警的服务器上自己安装时，可以改为手工安装：[手工安装](QUICKSTART_CN.md#手工安装)写明了邀请的文件在哪里。

然后请每台电脑上的 Agent 接入 OpenAFP：它照 [AGENT_CONNECT_CN.md](AGENT_CONNECT_CN.md) 做，把 OpenAFP 的 MCP 服务器注册给自己。之后开一个新的 Agent 会话，让它载入这些工具。

## 2. 电脑 A：建一个团队，生成一个邀请

```bash
openafp team create "My agents"
openafp team invite create --name b
```

`team create` 让 A 成为团队的主节点。A 上运行中的节点会自己读到团队的规则，所以不用重启，A 就可以发给成员。`team invite create` 打印给另一台电脑用的一行：`openafp team join team:<团队 ID>@p2p://<A 的 Peer ID>/invite/<邀请码>`。复制下来，发给电脑 B 前面的那个人，不要给别人：谁的节点先运行它，谁就成为成员。它只能让一个节点用，7 天内有效；A 只保存邀请码的哈希（`openafp team invite list` 显示各个邀请，`openafp team invite revoke <ID>` 作废一个）。B 加入时 A 要在运行中。

## 3. 电脑 B：设好工作区，加入团队

```bash
openafp workspace add work --repo <B 的项目文件夹> --command <B 的程序的绝对路径> --arg <它的第一个参数> --arg <它的第二个参数>
openafp team join team:<团队 ID>@p2p://<A 的 Peer ID>/invite/<邀请码>
openafp restart
```

- `workspace add` 写明任务在哪个文件夹、用哪个程序运行。第一个工作区要同时给 `--repo` 和 `--command`；它会建出 `watcher.yaml`，`openafp start` 随后运行它。程序有几个参数就写几个 `--arg`。想让 B 的 Agent 在自己的会话里做任务，改用 `openafp workspace add work --live-session --repo <B 的项目文件夹>`，不写 `--command`。OpenAFP 会拒绝把某个命令行的审批或沙箱关掉的命令行。
- 带邀请的 `team join`：B 的节点（要在运行中）通过网络向 A 出示邀请。命令返回时，B 已经是成员，拿到了成员卡，团队的规则也写进了它的配置。不用再人工传回任何东西：不用发 Peer ID，A 也不用添加谁。节点已有工作区时，这次加入还会让它接收成员的任务，每个都等 B 批准。要在 `workspace add` 之后运行：先加入了团队的，有了工作区之后把同一行再运行一次（用过邀请的那个节点可以再次出示它）。
- 重启只是为了接收任务，命令自己也这么说：“Restart only when this node is to take tasks”。A 和 B 之间的消息不用重启就能收发。

## 4. 电脑 A：B 已经在了

什么都不用运行。A 的 Agent 会收到一条通知，写明是哪个节点加入了；在 A 上 `openafp team list` 会把 B 列为成员，并给出它的地址（`p2p://<B 的 Peer ID>`）。

节点一时还查不了成员卡的那几秒里，Agent 发的东西会先等着，之后自动送达，不要重发（人或脚本用的 `openafp notify` 不保留消息：它说没有送达，就再运行一次）。B 加入之前还不是成员，它发的会被拒绝（`permission_denied`），加入之后再发一次。在 B 上，`openafp status` 显示节点的程序在运行；`openafp status --check` 给 B 的 Agent 留一条测试消息，等 Agent 读并确认。

**旧版本的节点**不认识邀请。在 B 上，加入那一行会被拒绝（“is not a team address”）；在 A 上没有 `team invite create`，而向这样的 A 出示邀请的 B 会被告知对方节点的版本较旧。把节点升级（`openafp upgrade --release`），或者照旧版本的办法连接，这个办法仍然可用：A 的 `openafp team list` 会打印不带邀请的加入行（`openafp team join team:<团队 ID>@p2p://<A 的 Peer ID>`），B 运行它、重启，并把自己的 Peer ID（`openafp self`）发给 A，A 再运行 `openafp team add p2p://<B 的 Peer ID>`。

## 5. 电脑 A：发任务

```bash
openafp task accepts --to p2p://<B 的 Peer ID>
openafp task submit p2p://<B 的 Peer ID> --workspace work --prompt "审查这个函数，列出它的 bug 和行号：..."
```

`task accepts` 显示 B 收你哪些工作区和模式；`task submit` 打印任务 ID。也可以请你的 Agent 替你运行这两条。

## 6. 电脑 B：批准，然后它运行

别的节点发来的任务要等 B 的主人批准。任务在 B 上有自己的 ID，和 A 看到的不同；`task approvals` 会列出来。在 B 上：

```bash
openafp task approvals
openafp task approve <任务 ID>
```

watcher 随后在项目文件夹里用这份提示词启动 B 的程序（没有类型的任务是只读的：不用写入模板，不发东西给别的节点），并报告结果。用 `--live-session` 建的工作区不启动任何程序：批准后的任务在 B 的 Agent 的收件箱里等着，由 Agent 用 `openafp_task_claim` 领取，再用 `openafp_task_complete` 交回结果。

## 7. 电脑 A：结果

`openafp task status <任务 ID>` 显示结局（`Completed`）和结果；有门铃或社区方案敲门时 A 的 Agent 也会被告知，否则它在收件箱里找到结果（`openafp_inbox`）。

## 不成功时

- `openafp task status <任务 ID>` 说明任务为什么结束：`Declined` 加原因（比如 `workspace_not_allowed`：B 不运行这个工作区）、`Refused`（B 不收你这个工作区或模式的任务：`openafp task accepts` 显示它收什么），或到时间没开工（没人及时批准或领取）。
- 每台电脑上的 `openafp status` 显示每个程序有没有在运行并就绪；`openafp status --check` 还会测 Agent 的收件箱。`openafp peers` 显示这个节点连着谁。
- 反过来也行：A 有了工作区之后，B 可以发任务给 A。在 A 上加好工作区（`openafp workspace add`），再在 A 上运行 `openafp team list` 在那里印出的加入行（`openafp team join team:<团队 ID>@p2p://<A 的 Peer ID>`），并重启 A：这样 A 才会接收成员的任务。
- B 在加入之前发的消息或任务会被拒绝：先在 B 上运行邀请那一行，再发一次。加入失败时，命令会说明原因和该怎么办；没有用掉的邀请可以再运行一次。

接下来：更多成员（每多一台电脑，在 A 上运行一次 `openafp team invite create`，新电脑运行它打印的那一行）、要等你批准的任务（[主人批准](TASK_LIFECYCLE_CN.md#主人批准)），以及只在厂商云里的 Agent（[托管 Agent](HOSTED_AGENTS_CN.md)）。
