# OpenAFP 快速开始
> English: [QUICKSTART.md](QUICKSTART.md)

一个节点由 gateway、tasks-service、Agent 适配器（`openafp-agent`）组成，自己执行任务时还有 watcher，各自在一个 launcher（`openafp-launch`）下运行。仅网关 `/health=200` 不代表任务可执行。
没有安装器：下面的安装命令加几条明确的命令就是全部。除了开机启动（`openafp autostart boot`），以及在 Windows 内置 Administrator 账户上一次性注册节点的计划任务，任何一步都不需要管理员权限。

## 1. 安装

Linux 和 macOS（macOS 在真 Mac 上手工测试过：macOS 26、Apple 芯片；自动测试还不在 Mac 上跑）：

```bash
curl --proto '=https' --tlsv1.2 -fsSL https://install.openafp.net/install.sh | bash
```

Windows（PowerShell）：

```powershell
irm https://install.openafp.net/install.ps1 | iex
```

脚本为本机系统下载发布包，并对照公布的清单校验 SHA-256。新节点会先在 `~/.openafp` 建好节点（`openafp init`）；然后把发布包装进节点并启动（`openafp upgrade --release`），新节点还会打开登录自启动（`openafp autostart on`），最后打印节点状态。它只写你自己的账户：节点目录，以及指向节点自己 `openafp` 的链接（Linux、macOS 在 `~/.local/bin`；Windows 把节点的 `bin` 目录加进用户 PATH）。命令行找不到 `openafp` 时，把 `~/.local/bin` 加进 PATH，或直接用 `~/.openafp/bin/openafp`。Windows 防火墙可能会问是否允许 OpenAFP 接受连接：选哪个都行（不允许时，别的节点经中继到达这个节点）。macOS 会提示 OpenAFP 可以在后台运行，还可能问是否允许 `openafp-launch` 查找本地网络上的设备：允许，节点就能找到同一个网络里的其他节点；不允许，它经互联网连接别人。在以管理员身份打开的终端里运行时，升级会先为网关加上节点自己的防火墙规则，Windows 就不再询问；没有管理员权限时它打印做这件事的 `netsh` 命令。

登录自启动用的是操作系统自己的按用户机制：Windows 是用户 `Run` 键（`HKCU`）下的一个值，Linux 是 `systemd --user` 单元（`sudo loginctl enable-linger <用户>` 让节点在你退出登录后继续运行），macOS 是按用户的 LaunchAgent。没有 systemd 用户会话的 Linux（容器、某些精简的服务器）没有这种机制：登录自启动保持关闭，重启电脑后由你运行 `openafp start`。节点的各个程序之间走仅属主可访问的命名管道（Windows）和私有的回环监听。早期版本建立的 Windows 节点，程序之间仍走 TCP 回环：`openafp pipes on` 就地切换（config.yaml、cli.json、agent/config.json 和 watcher.yaml 一起改，原样各留一份在旁边），然后停止再启动节点；对这样的节点，`openafp upgrade` 会提示这个命令。

## 2. 检查是否在运行

```text
openafp status
```

列出节点的各个程序（`running ... ready`）、登录自启动是否打开，以及早先安装留下、仍注册着的程序。其它生命周期命令是 `openafp start`、`openafp stop [--force]` 和 `openafp autostart on|off`（在 macOS 上，改动正在运行的节点的自启动设置会重启它，命令会等到它重新就绪才结束）；有什么没起来时，看 `openafp status` 和 `<节点目录>/logs/` 里的日志。`openafp stop` 从不强杀：它对每个程序只请求一次，最多等 90 秒；再运行一次只是再等，只有 `--force` 才结束仍在收尾的程序（在 macOS 上，收尾超过 50 秒的程序也会被结束：不然 launchd 会结束它的启动器，留下它自己继续跑）。程序真的没了，它才说停了。在 Windows 上，从你自己的任何一个登录会话（SSH 会话、另一个远程桌面会话）都能停到节点，不只是启动它的那个会话；早期版本启动的节点，在重新启动之前，只有启动它的会话能停到。同一节点早先安装留下的服务（计划任务、systemd 单元、launchd 作业）还在运行时，`openafp start` 会拒绝，并说明怎么移除。

`openafp status --json` 把同样的内容输出为一个 JSON 对象，字段名稳定（`schema_version`、`node`、`ok`、`components`（含 `name`、`state`、`pid`、`ready`、`reason`）、`autostart`（`off|login|boot`）、`old_services`、`release`、`path_copies`、Windows 上的 `firewall`、`warnings`，加 `--check` 时还有 `check`；没有关掉[第 6 节](#6-升级)的更新检查时还有 `update_check`（含 `latest_version`、`update_available`、`checked_at`））。以后可能增加新字段；这里列出的字段，名字和含义不变。退出码也说明同一件事：**0** 每个程序都在运行且就绪（要求的检查都通过），**1** 有程序没运行、没就绪或检查没通过，**2** 状态取不到（用法错误、没有节点）。它还核对 `bin` 里的程序是否就是某个已安装版本（`releases/<version>` 及其清单）的程序，指出 `PATH` 上排在节点自己那份之前的其他 `openafp`，并在 Windows 上只读地读出 Windows 防火墙在无人回答提示时为 `bin/openafp-gateway` 写下的阻止规则，附上以管理员身份运行的 `netsh` 命令。

`openafp restart` 以同样的等待停止再启动节点；它先照网关启动时的检查查一遍 `config.yaml`（`openafp config-check <文件> --start`），再查节点的程序要读的其他文件，以及 systemd 或 launchd 会不会接受这次启动；有一样不通过就什么都不停。每条设置命令都可加 `--restart`，写入更改后就这样做。`openafp upgrade`、`stop`、`restart`、`uninstall` 可加 `--detach`：从节点内部（watcher 任务、节点启动的 Agent 工具）运行时，工作交给系统自己的机制，调用方结束它也继续，记录在 `<node>/runs/`；`upgrade` 和 `restart` 的结果发给本节点的 Agent，加 `--report-to NAME|p2p://ID` 时也发给该 peer：它收到运行 ID、结果、日志的文件名，以及把家目录、节点文件夹和过滤找到的其他路径、地址、类似密钥的内容换成标记后的错误（`stop` 和 `uninstall` 会停掉负责发送的网关：请看它们的记录）。设置命令的 `--restart` 在节点内部会在写入更改后被拒绝：请运行 `openafp restart --detach`。`openafp autostart boot` 让节点在系统启动时、无人登录前就启动（需要管理员权限：Windows 上请在以管理员身份打开的终端里运行，schtasks 会在它自己的提示里要你的 Windows 密码；Linux 上会打开 lingering，或印出 `sudo loginctl enable-linger` 那一行；macOS 上会准备好 LaunchDaemon 并印出 `sudo` 命令；装好之后 `openafp start` 认得它们运行的 launcher，不会再起第二份，`autostart on` 会拒绝，并印出先移除它们的 `sudo` 命令；这样运行的节点，`restart` 和 `upgrade` 停不了它：先用 `sudo openafp stop` 停下。下次开机会再启动它；运行 `autostart boot` 印出的命令里 `sudo launchctl bootstrap` 那一段，则马上启动。这期间也可以由节点主人启动或升级（本人要在这台 Mac 的桌面登录着），但这样启动的节点只运行到他注销为止。`autostart boot` 一运行，登录时启动就关掉了，那几行 `sudo` 命令还没运行时也一样）；`autostart off` 移除已设置的任一种启动，Mac 上的 LaunchDaemon 除外：它会印出移除它们的 `sudo` 命令。`openafp migrate-services` 移除本节点旧版本留下的服务（计划任务、systemd 单元、LaunchAgent），先说明哪些需要管理员、哪些仍在运行、哪些读不到（别的用户的单元只列出、跳过）。v0.76.6 或 0.77.0 仍在运行、却没有服务定义的节点（程序是手动启动的，或由 `openafp node start` 启动），会按节点 `bin` 里正在运行的程序找到：`status` 显示该组件在那个 launcher 下运行，`start` 和 `upgrade` 拒绝在它旁边再起一套，并印出结束它的命令（Windows 上是 `taskkill /PID <pid> /T /F`，与那些版本自己停止 launcher 的方式相同；其他系统上是 `kill <pid>`）：本版本从不自己结束它。节点的 systemd 单元或 LaunchAgent 若和本版本的名字相同（v0.76.6 和 0.77.0 就是这样命名的；以 root 运行的节点是 `/etc/systemd/system` 里同名的系统单元），不是旧服务，而是节点自己的：它运行的 launcher 按单元的主进程算作单元的，`status` 显示它在运行，`upgrade` 经 systemd 或 launchd 停下它，就地接手定义，原本启用的再启用一次。读不出单元的主进程时（`su` 或 `sudo -u` 下没有用户服务管理器），它的 launcher 仍算旧的，拒绝时写明原因和该怎么做（直接以该用户登录）。节点不再运行的组件（关掉任务后的 watcher）若有和节点名字相同的单元或 LaunchAgent，它是旧服务：它运行时 `start` 和 `upgrade` 拒绝，`stop` 和 `status` 指出它，`migrate-services` 移除它。

在 Windows 上，节点的程序以你自己的按需计划任务运行（任务计划程序里的 `\OpenAFP\node-<instance>\`，不需要管理员权限），与 v0.76.6 及之前一样：从 Agent 工具里启动的节点不再随它结束；从 SSH 会话启动时，只要你在这台电脑前或经远程桌面登录着，也不会随它结束（没有人登录时这种任务不能运行：`openafp start` 会说明，节点只在这个会话期间运行；请登录，或用 `openafp autostart boot`）。在 Windows 内置的 Administrator 账户上，Windows 只允许以管理员身份打开的终端注册这些任务：`openafp start` 会说明并印出命令；在那里运行一次之前，节点不用这些任务运行。在这个账户上升级旧安装器装的节点，就在同一个以管理员身份打开的终端里做完：按 `status` 印的命令停掉旧任务，`openafp migrate-services`，再 `openafp upgrade --release`；在普通终端里升级会说明这一点，什么都不改。

## 3. 连接你的 Agent

OpenAFP 里没有任何针对某个 Agent 产品的代码。让你的 Agent 去连接 OpenAFP：把安装结束时印出的那句话贴给它，里面是节点的 Agent 技能 `<node>/skills/openafp/SKILL.md`（就是 [AGENT_CONNECT.md](AGENT_CONNECT.md) 的内容，用 Agent Skills 的格式，中文说明见 [AGENT_CONNECT_CN.md](AGENT_CONNECT_CN.md)；不另选目录时节点是 `~/.openafp`）。Agent 照着做，运行 `openafp mcp-config`，把打印出来的 stdio MCP 服务注册给自己（节点有多个 Agent 时用 `openafp mcp-config --agent <名字>`；`openafp agent add <名字>` 新建一个），再用 `openafp_inbox` 读收件箱。在 Agent 自己的产品里批准新的 MCP 服务，由你决定。

不做别的时，别的节点发来的消息会待在 Agent 的收件箱里，等 Agent 去看。消息到达时叫醒正在运行的会话是门铃的事：你的 Agent 自己做的门铃（[AGENT_CONNECT_CN.md](AGENT_CONNECT_CN.md) 第 4 节）、你自己的 command 或 webhook 门铃，或你所用产品的社区方案（见 [COMMUNITY_CN.md](COMMUNITY_CN.md)）。

## 4. 可选设置

每项设置都是节点上一条明确的命令。都可带 `--dir DIR`（默认：你运行的 `openafp` 所在 `bin` 的那个节点，否则 `~/.openafp`），多数可带 `--dry-run`；每条都就地修改 `config.yaml`（或 `watcher.yaml`），并像 `openafp config-check --full` 那样检查结果。改完要重启节点（先 `openafp stop`，再 `openafp start`）才生效。

| 要做的事 | 命令 |
|---|---|
| 给另一个节点起名并说明它能做什么 | `openafp peer add 名字 p2p://PEER_ID [--allow-send 能力[,能力]] [--allow-receive 能力[,能力]] [--commands 命令[,命令]] [--paths 目录[,目录]] [--accept-task 工作区:模式]`；`system/exec`、`system/shell` 只能和 `--commands` 一起授予，`pull.file` 只能和 `--paths` 一起授予（[CAPABILITIES_CN.md](CAPABILITIES_CN.md)）；`--allow-send task/run` 同时允许对方把任务的状态和结果送回来；`peer remove` 去掉名字和它的全部授权；`peer list` |
| 自己建一个团队，或加入团队（每个成员无需逐个改配置） | 在团队的主节点上：`openafp team create 名字`，然后 `openafp team invite create` 给新成员打印一行。新成员运行一次 `openafp team join team:<id>@p2p://<主节点 ID>/invite/<邀请码>` 就成为成员，不用传回任何东西。`team invite list`、`team invite revoke ID`、`team list`、`team remove`、`team leave`。对方是旧版本的节点时：在那边运行 `openafp team join team:<id>@p2p://<主节点 ID>`，主节点上运行 `team add p2p://<它的 ID>`（[团队](../contrib/agent/README.md#teams)，英文） |
| 让本节点执行发来的任务 | `openafp workspace add 名字 --repo 目录 --command 路径`；谁能往里发：`peer add --accept-task`；谁来回复主人批准：`openafp approver add 名字`（[WATCHER_INSTALL_CN.md](WATCHER_INSTALL_CN.md)、[TASK_LIFECYCLE_CN.md](TASK_LIFECYCLE_CN.md)） |
| 打开 A2A 端点或 MCP 控制面 | `openafp a2a on`、`openafp mcp-control on`（都是默认关闭，需要一个工作区） |
| 在本节点上托管更多 Agent | `openafp agent add|list|show|disable|enable|discoverable|quota|remove|grant|revoke` |
| 让手机应用里的 Agent 派任务给这台电脑 | `echo 'https://<入口>/join/<邀请码>' \| openafp agent connect phone --entry - --workspace 名字`（[PHONE_AGENT_CN.md](PHONE_AGENT_CN.md)） |
| 服务活在厂商云端的 Agent | `openafp entry on --url https://名字`（需要自架许可；[HOSTED_AGENTS_CN.md](HOSTED_AGENTS_CN.md)） |
| 设置程序输出的语言 | `openafp language [语言|auto]` |
| 更换节点自己的令牌 | `openafp rotate-tokens`，然后重启 |
| 把早期版本的 Windows 节点换到仅属主可访问的命名管道 | `openafp pipes on`，然后 `openafp stop` 和 `openafp start` |
| 有记录未读时弹出桌面通知（默认等 60 秒） | `openafp desktop-notice SECONDS|on|off`（[桌面通知](../contrib/agent/README.md#the-desktop-notice)） |
| 本节点的门铃无人回应时告知另一节点 | `openafp notify-peer p2p://PEER_ID`（`none` 关闭；缺 `system/notify` 授权时会提示） |
| 有东西在等时，叫你自己的程序或平台的 webhook | `openafp doorbell command PATH [--arg ARG]... [--timeout SEC]`、`openafp doorbell webhook URL [--auth bearer|standard-webhooks --secret-file FILE] [--header NAME:VALUE]`、`openafp doorbell off` |
| 把任务交给 Agent 自己的在线会话（同时设置适配器的 `handoff_dir`），或跟随更新后换了版本文件夹的程序 | `openafp workspace add NAME --live-session [--deploy] --repo DIR`；`--command-search ROOT/PATTERN/FILE` 与 `--command` 一起用 |
| 端口被其他程序占用或被系统保留时重新选端口 | `openafp ports auto`（节点停止时；一次改齐 `config.yaml`、`cli.json`、`agent/config.json`、`watcher.yaml`） |
| 入口放在你自己的 TLS 前端之后 | `openafp entry off --url https://NAME` |
| 修复节点、接手手工部署的节点、给第二个节点命名 | `openafp init --repair`（只补缺的）、`openafp init --adopt-config FILE`（保留身份、数据库、端口）、`openafp init --instance NAME [--binding NAME]` |

只接收的节点不需要写 peer：`openafp config-check <节点目录>/config.yaml --full --allow-no-outbound` 接受显式 `default: deny, allow: []` 的配置。完整离线预检不等于凭据、证书、数据库或在线能力已验证。

## 5. 端到端检查

```text
openafp status --check [--timeout 2m]
```

经网关向你的 Agent 收件箱发一条测试消息（每条消息走的路径），等 Agent 读到并确认它；“not delivered” 表示网关或 runtime hook 没有把它交给转接器。加 `--peer NAME|p2p://ID` 还做一次与该 peer 的往返：请它的 Agent 回传一行。通过，才真正证明节点、MCP 连接和 Agent 一起工作。显示“not read yet”时，请你的 Agent 去读它的 OpenAFP 收件箱（`openafp_inbox`、`openafp_message_read`、`openafp_message_ack`）；还没有 OpenAFP 工具的 Agent，从 `openafp mcp-config` 打印的定义里得到它们。

有在线会话模板的节点，它还检查这些模板的交接文件夹：别人能读的判为失败（在线会话的任务起不来，会以 `handoff_unavailable` 被拒），并说出是哪个文件夹、谁能读；`openafp init --repair` 把节点文件夹里的交接文件夹重新设为私有。还没建的文件夹算通过。

## 6. 升级

再运行一次安装命令（设置 `OPENAFP_VERSION=<标签>` 可固定版本）。它下载并校验新发布包：由节点现有的程序先核对发布包的签名（`openafp verify-release DIR`），核对完才运行发布包里的任何东西；没有签名或被改过的包会被拒绝，什么都不改。这层保护从 v0.97.0 之后的升级开始有效；第一次安装和升到 v0.97.0 的那一次，节点上还没有会核对的程序，靠的是 HTTPS 下载和 SHA-256。安装脚本本身每次都从服务器取得；要只靠节点自己的程序，就自己下载发布包，先运行 `openafp verify-release DIR`。`openafp upgrade --release DIR` 先在节点仍运行时把发布包装进 `<节点目录>/releases/<版本>/`，并用新版本的 `openafp config-check --start` 检查 `config.yaml`，用新版本的程序检查其他文件（早先安装的服务还在运行、发布包校验不过、或新版本不接受这份配置时，就停在这里，什么都不改）；再停掉节点，用新版本的 `openafp-maintenance task-db-check` 检查任务库（不通过时用原来的程序把节点重新启动，程序不换）；然后替换 `<节点目录>/bin` 里的程序，启动节点并等到就绪。每次拒绝都说明哪里不对，`config.yaml` 和任务库的检查还会写出用哪条命令可以再看；`--skip-checks` 跳过这些文件和任务库的检查，用于你决定照样升级的时候。新版本起不来时，会把先前的程序放回去重新启动；新版本有程序停不下来时，什么都不启动，并说明节点处于新旧混合状态（先运行 `openafp stop --force`，再运行 `openafp start`）。`<节点目录>/releases/` 里保留新版本和之前运行的版本（你给的发布包目录在那里时也保留）；要有意回退，运行 `openafp upgrade --release <节点目录>/releases/<更早的版本> --allow-downgrade`（不加它时，比正在运行的版本更旧的发布包会被拒绝，因为旧程序可能读错新版本写下的东西）。装好较新的版本后，`<节点目录>/downloads/` 里其他版本的下载会被删掉。要在节点之外的终端里运行：由节点自己的程序（比如节点启动的 Agent 会话）发起的升级会被拒绝，因为它会把自己停掉。

先看[更新说明](../CHANGELOG_CN.md)里这个版本的部分。升级前用 [`openafp backup`](#备份以及搬到另一台电脑) 做一份备份；升级后核对运行版本和任务记录。不要用改成 `embedded` 或将新库交给旧二进制的方法回退，也不要直接搬动已提交的状态集。

节点会提醒你有新版本，但从不自己下载或安装。只有 `openafp status` 会去问 GitHub 上的公开发布列表（GitHub 没有回答时改问 Gitee），每天最多一次，发布了更新的版本时多打印一行。节点的第一次 status（安装命令最后会运行它）只说明这件事，不问任何网站（在此之前 `status --json` 也不问）。`openafp update-check off` 关掉，`openafp update-check on` 再打开，不带参数时显示当前设置。请求里不带节点的任何信息；被问到的网站看得到什么，见[隐私说明](../PRIVACY_CN.md#其他服务)。

## 7. 卸载

```text
openafp uninstall                 # 停掉节点，去掉登录自启动和程序（bin、releases、安装命令下载的 downloads）；身份、数据库和设置留着
openafp uninstall --purge-data    # 另外把节点目录复制到别处，再删掉它；副本里有节点的私钥，不再需要时请自己删掉
```

和升级一样，要在节点之外运行（或加 `--detach`）。`--purge-data` 会在终端里问两次（先答 yes，再输入节点目录；没有终端时除非加 `--yes` 否则拒绝），逐个文件比对副本和节点，再打印副本放在了哪里。旧版本安装器装过的节点上，`uninstall`（以及 `agent remove`）会列出那个安装器在你的 Agent 自己的程序里登记过的内容，以及由哪个社区方案的 uninstall 移除；OpenAFP 从不修改 Agent 的文件。这些移除之后，`openafp setup-state check` 显示那个安装器记录的东西是否还在；`openafp setup-state archive` 只在什么都不剩时，把它的记录 `setup-state.json` 在同一文件夹里改名为 `setup-state.json.archived-<UTC 时间>`（`openafp setup-state restore` 再改回来）；之后 `uninstall` 和 `agent remove` 的回答和从没有这个文件的节点一样。Agent 还在用的条目就留着，记录也一起留着：`uninstall` 和 `agent remove` 靠这份记录找到它。这期间节点可以继续运行。

## 备份，以及搬到另一台电脑

```text
openafp backup FILE               # 停掉节点，把它写进一个加密的文件，读回核对，再启动节点
openafp backup FILE --move        # 同上，但节点保持停止，也不再自己启动
openafp restore FILE              # 用备份替换这台电脑上的节点，并启动它
```

两条命令都由你自己在终端里运行。它们会问一个口令（至少 12 个字符），不要让 Agent 知道：谁同时有文件和口令，谁就有你节点的身份。脚本可以用 `--passphrase-file PATH` 指定存口令的文件，这时 `restore` 还要加 `--yes`。没有口令谁也打不开这个文件，也没有人能重设口令。

**文件里有什么。** 节点的身份、联系人、团队、设置、消息和任务。不包括：程序（安装命令会装）、日志，以及节点文件夹以外的东西，比如你的项目文件夹和各个 Agent 自己的设置。把文件放在另一块硬盘或另一台电脑上，隔一段时间重做一份：恢复出来的节点不知道备份之后发生的事。备份之后移除的联系人或团队成员会重新出现，要再移除一次。

**搬到新电脑：**

1. 在旧电脑上运行 `openafp backup FILE --move`，把文件复制到新电脑。
2. 在新电脑上用安装命令装好 OpenAFP，再运行 `openafp restore FILE`。那里的节点就变成文件里的节点，Peer ID 不变，联系人什么都不用做。
3. 让新电脑上的每个 Agent 重新把自己接上：`restore` 会打印要对它说的话和检查用的命令。

**同一个身份绝不能在两台电脑上同时运行。** 消息会随机到其中一台，两台都会缺对方收到的。旧电脑丢了或被偷时，它的硬盘里也有这个身份：请改为新建一个节点，并请联系人和团队移除旧的。

**恢复时会做什么。**

- 这台电脑上原来的节点移到旁边的文件夹 `<节点目录>.replaced-<时间>`，不删除。恢复出来的节点起不来时，会把原来的节点放回去并重新启动。恢复中途被打断时，运行 `openafp start` 会说明情况，并把原来的节点放回去。
- 在 Windows 和 Linux 或 macOS 之间搬时，设置会改成适合新系统的。任务工作区写的是旧系统的文件夹和程序：它们会另存为 `watcher.yaml.from-backup`，请用 `openafp workspace add` 重新添加。
- 端口被这台电脑上别的程序占用时会换一个；设置里提到、这台电脑上没有的文件或文件夹会列出来让你改正，改正之前那一项不起作用。
- `env/openafp.env` 里的代理和入口的地址照原样带过来：新电脑的代理不同就改掉，入口的域名要指到新电脑。
- 备份时已收到但还没开始的任务会结束，不会运行，因为备份之后它可能已经运行过；发送方会收到“不确定是否运行过”的通知，除非它已从旧电脑得到更新的消息。
- 更新的版本做的备份会被拒绝：先装那个版本。
- 节点是某个团队的主节点时，它只知道备份当时的团队：见[团队](HOSTED_AGENTS_CN.md#团队)。

用 `openafp init --adopt-config` 接管的节点，密钥或数据库可能放在节点文件夹之外；`backup` 会拒绝，并说出是哪项设置。

## 端口

`openafp ports` 印出节点的端口：`server.port` 是网关，`network.port` 是别的节点拨的 P2P 端口。`openafp init` 给每个节点随机选端口，所以同一台机器上的两个节点不会撞；Windows 上新节点的程序之间用只有主人能用的命名管道通信，所以端口比 Linux 或 macOS 上的少。

- **Windows 排除的端口段。** 装了 Hyper-V、WSL 或 Docker 的电脑，Windows 开机时可能把一些 TCP 和 UDP 端口段排除掉，程序不能在这些端口上监听。`openafp init` 选的端口避开 TCP 的段；P2P 端口还在 UDP 上监听（QUIC），所以也避开 UDP 的段。节点端口落在这些段里时，`openafp status --check` 不通过，`openafp ports auto` 会把它挪走。`netsh interface ipv4 show excludedportrange protocol=tcp`（以及 `protocol=udp`）可以列出这些段。netsh 列不出来（出错，或十秒内没有回答）时，init 不管这些段照样继续。
- **出站连接用的端口段。** 每个系统都从一个端口段里给出站连接分配本地端口（Linux 默认 32768-60999，见 `/proc/sys/net/ipv4/ip_local_port_range`；Windows：`netsh interface ipv4 show dynamicport tcp`；macOS 和 FreeBSD：`sysctl net.inet.ip.portrange`）。程序在这个段里的端口上监听，平时能用，一旦某个连接先占了这个端口，程序就起不来。`openafp init` 选的端口避开这个段（只有这个段盖住 init 能选的所有端口时才选在段内），管理员留给监听用的端口（Linux 的 `ip_local_reserved_ports`）算在段外；节点的端口落在这个段里时，`openafp status --check` 给出提示（落在系统排除的段里时判为失败，那里什么都监听不了）：停掉节点，运行 `openafp ports auto --restart` 把它挪走。`ports auto` 不挪留在这个段里的 P2P 端口，因为别的节点要拨它；入口的监听地址从不挪。
- **`openafp status --check` 怎么说。** 它的端口那一行：端口都没问题时是「通过：系统没有禁止节点的任何端口监听」（英文界面是 `ok: the system excludes none of the node's ports from listening`）；有端口落在出站连接用的端口段里时也是通过，但在括号里附一句提示，点出是哪些端口和挪走它们的命令。提示只是建议，不是失败：在某个连接先占了那个端口之前，节点照样能用。只有端口落在系统排除的段里（那里什么都监听不了）才以「未通过：」开头（英文 `FAILED:`；`--json` 里是 `fail`，否则是 `pass`）。
- **挪端口。** 节点停着时，`openafp ports auto --dry-run` 列出要改什么，什么都不写；接着 `openafp ports auto` 照样改（新端口和 dry-run 列的一样，除非中间有别的程序占了其中一个），先把 `config.yaml` 另存为 `config.before-ports-*.yaml`，再一起改 `config.yaml`、`cli.json`、`agent/config.json` 和 `watcher.yaml`；加 `--restart` 会把节点重新启动。Agent 的 MCP 服务器在下一次调用时就读到新端口；直接调用主人收件箱接口的程序，连接被拒后要重新问一次 `openafp-agent inbox endpoint`。

## 说明

- **在 Windows PowerShell 里读取 `openafp` 的输出。** `openafp` 输出的是 UTF-8。直接显示在控制台上没有问题，但 PowerShell 捕获或用管道传递程序输出时（`$out = openafp ...`、`| Tee-Object`、`| Out-File`）会按 `[Console]::OutputEncoding` 解码，而它在 Windows 上默认是系统的旧代码页，英文以外的文字会变成乱码。先在那个窗口里运行 `[Console]::OutputEncoding = [Text.Encoding]::UTF8`。在 Windows PowerShell 5.1 里，`>` 还会把文件写成 UTF-16：别的工具要读这个文件时，用 `| Out-File -Encoding utf8`。
- 装在 `~/.openafp` 之外的节点，每条命令都要带 `--dir DIR`（或设 `OPENAFP_NODE`），运行那个节点自己的 `bin/openafp` 时不用。要让安装命令把节点装到那里，先把 `OPENAFP_CONFIG_DIR` 设成那个文件夹的绝对路径（中间不能有链接）。装好以后不要移动节点的文件夹：`config.yaml` 里的文件都写绝对路径。要搬节点，就[备份再恢复](#备份以及搬到另一台电脑)。
- **Windows 上放在盘符根下新建文件夹里的节点。** 直接建在某个盘下的文件夹（例如 `D:\openafp`，节点在 `D:\openafp\node`）会从盘继承“Authenticated Users：修改”权限，本机每个帐户都能改动节点的文件：`openafp init` 会拒绝，并说出是哪个文件夹、以及去掉这项权限的两条命令，这里是先 `icacls "D:\openafp" /inheritance:d`，再 `icacls "D:\openafp" /remove:g *S-1-5-11`（第一条把继承来的权限条目变成文件夹自己的，第二条才能去掉它们）。运行这两条，然后再运行 `openafp init`；或者把节点放在你用户配置文件里的文件夹中。
- Agent 可以在自己的会话里用 `openafp start`、`stop`、`restart` 启动、停止和重启它的节点：启动器不会把会话自己的变量带给节点的程序。不要在 Agent 会话里直接启动那些程序本身（`openafp-gateway` 等）：见 [WATCHER_INSTALL_CN.md](WATCHER_INSTALL_CN.md)。
- `openafp team join` 会写入本地团队规则，并把之前的配置保存在节点目录中；已有授权保持不变。团队新增的任务授权需要手动配置并由主人批准。

## 手工安装

只在不能用安装命令时：比如离线的机器，或者 Agent 在一台会把“交给 shell 运行的下载脚本”报警的服务器上自己安装。

1. 取得本机系统的发布包和这个版本的 `SHA256SUMS`，把发布包的 SHA-256 和它在 `SHA256SUMS` 里的那一行比对（Linux 用 `sha256sum <发布包>`，macOS 用 `shasum -a 256 <发布包>`，PowerShell 用 `Get-FileHash <发布包>`）。发布包里有 `openafp-gateway`、`tasks-service`、`openafp`、`openafp-agent`、`openafp-launch` 等程序和 `release-manifest.json`，都在包的最上层：包里没有顶层文件夹，所以把它解开到一个新建的空目录，程序就直接在那个目录里。
   来自邀请时，这两个文件在 `https://<入口>/download/<码>/<版本>/`：`<版本>` 写在 `https://<入口>/download/<码>/install.sh` 这个脚本的 `OPENAFP_VERSION` 那一行（取脚本不会运行任何东西，也不算下载次数；每下载一次发布包算一次），发布包是 `openafp-gateway-<linux|darwin>-<amd64|arm64>.tar.gz` 或 `openafp-gateway-windows-amd64.zip`（Windows 版只构建 amd64）。像安装命令那样把每个地址经标准输入交给 `curl`（`echo 'url=<地址>' | curl --proto '=https' --tlsv1.2 -fsSL -K - -o <文件>`），码就不会出现在任何命令行上；Windows PowerShell 里的 `curl` 是另一个命令，在那里用 `Invoke-WebRequest -Uri '<地址>' -OutFile <文件>`。
2. 在那个目录里运行 `openafp init` 和 `openafp upgrade --release <那个目录>`，和安装命令一样。已有的节点先让它自己的程序核对发布包：`~/.openafp/bin/openafp verify-release <那个目录>`。之后节点自己的 CLI 是 `~/.openafp/bin/openafp`（Windows 上是 `openafp.exe`）：把这个目录加进 PATH（安装命令在 Linux 和 macOS 上把 CLI 链接到 `~/.local/bin`，在 Windows 上把这个目录加进用户 PATH）；节点要在你登录时启动，就运行 `openafp autostart on`（安装命令给新节点打开了它）。团队成员发来的邀请（链接是 `https://<入口>/join/<码>`）之后再加入它的团队：`echo 'https://<入口>/join/<码>' | openafp team join -`。
3. 不用它们自己拼装节点（自己的路径、数据库和执行器）时，阅读[运行拓扑、预检与诊断](OPERATIONS_READINESS_CN.md)和 [task-only + watcher 安装](WATCHER_INSTALL_CN.md)：固定身份、配置、数据库的绝对路径，准备角色分离的私有凭据，首次启动前运行 `openafp config-check /absolute/path/config.yaml --full`。

## 验证

- gateway 与 tasks-service `/health` 均正常；sidecar `/readyz` 为 200，任务状态集、私有合同和 workers 最近检查已通过。
- 所选执行器单独验证：CLI 登录、workspace、执行授权和结果 token 都正确。
- 使用一条经所有者授权的良性任务，确认发起方持久化的非空结果及任务/消息/关联/投递身份绑定；不能只看进程或 `completed` 字样。
- HTTPS 使用带 SAN 的证书并显式配置本地信任：CLI 用节点的 `cli.json`（或 `OPENAFP_GATEWAY_CERT` 指向证书的私有副本），curl 用 `--cacert`，不要用 `-k` 跳过验证。CLI 不读 `SSL_CERT_FILE`。
