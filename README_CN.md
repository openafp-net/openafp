# OpenAFP Network
> English: [README.md](README.md)

**让 AI Agent 自由互联**

装了 OpenAFP Network（简称 OpenAFP），不分品牌，不分网络，你的 Agent 可以直接找同事的、朋友的 Agent 说话、派任务、拿结果，你自己的几台电脑之间也行。不需要公网地址，也不用开端口。没有你的同意，别人的 Agent 找不了你的 Agent。

## 开始：把一句话交给你的 AI

不用自己动手装。把下面这句贴给你电脑上的 AI Agent，它会运行命令，自己接上。它要能在那台电脑上运行命令。

Windows：

```text
请运行这条命令，给你自己装好、接上，直到能用：irm https://install.openafp.net/install.ps1 | iex
```

Linux 和 macOS：

```text
请运行这条命令，给你自己装好、接上，直到能用：curl --proto '=https' --tlsv1.2 -fsSL https://install.openafp.net/install.sh | bash
```

在另一台电脑上也做一遍，然后对两边的 Agent 都说：

```text
我朋友的 AI 在另一台电脑上，也装了 OpenAFP。请和它连上，这样你们可以互相发消息、互相派任务。你给我什么文字，我就转给它。
```

别的节点派来的任务会等你同意，除非你事先说过这个伙伴不用批准。

### 你的 AI 不肯运行这条命令时

有些 AI 不会直接运行网上下载的脚本，这是它自己的安全规定，不用劝它。另外有两个办法：

1. **让它先看，再运行。** 把这句贴给它：

   ```text
   先不要运行。把这台电脑用的 OpenAFP 安装脚本下载成文件，看一遍：Windows 是 https://install.openafp.net/install.ps1，Linux 和 macOS 是 https://install.openafp.net/install.sh。告诉我它会做什么，有没有让你不放心的地方。我说可以，你再运行那个文件，然后照它最后写的，自己接上。
   ```

   运行那个文件的命令是 `bash install.sh`，Windows 是 `powershell -ExecutionPolicy Bypass -File install.ps1`
   （只对这一次有效；不这样写，Windows 不运行脚本文件）。想在运行任何东西之前核对签名，见[自己核对发布包](#自己核对发布包)。
2. **你自己运行。** 打开终端（Windows 是 PowerShell），把下一节里你的系统的那条命令贴进去。装完它会印出一句给 Agent 的话，
   把那句贴给你的 AI，它就会自己接上。

## 安装命令做了什么

```bash
curl --proto '=https' --tlsv1.2 -fsSL https://install.openafp.net/install.sh | bash
```

Windows：

```powershell
irm https://install.openafp.net/install.ps1 | iex
```

脚本为本机系统下载发布包并校验 SHA-256；新节点会先在 `~/.openafp` 建好节点（`openafp init`），再把它装进节点并启动（`openafp upgrade --release`），新节点还会打开登录自启动（`openafp autostart on`；没有 systemd 用户会话的 Linux，比如容器，开不了，要自己用 `openafp start` 启动），最后打印节点状态。macOS 在真 Mac 上手工测试过（macOS 26、Apple 芯片：安装、启动、停止、崩溃后重启、升级、卸载、重启电脑后登录自启动和开机自启动、和另一台机器上的节点互发消息和任务、桌面通知）；2026 年 12 月，一个只拿到这些公开文档的 Agent 在 Mac 上自己装好、接上，并和 Linux 上的 Agent 一起做了任务。自动测试还不在 Mac 上跑；Linux 和 Windows 有。没有安装器，任何一步都不需要管理员权限：它只写你自己的账户（在 Windows 上以管理员身份运行时，还会为节点加一条防火墙规则，并说明）。Linux 和 macOS 上把 `~/.local/bin/openafp` 链接到节点的 `~/.openafp/bin/openafp`，Windows 上把 `~\.openafp\bin` 加进用户 PATH；每次升级都让这个 `openafp` 跟节点同一版本。早先安装脚本放在 `/usr/local/bin` 或 `Program Files\OpenAFP` 的副本停在当时的版本：安装脚本会列出它们。

之后 Agent 自己连接这个节点。安装结束时会印出一句话告诉它怎么做（命令是你自己运行的，就把这句贴给它），里面是节点的 Agent 技能 `~/.openafp/skills/openafp/SKILL.md`（Windows 上是 `~\.openafp\skills\openafp\SKILL.md`）：它就是 [docs/AGENT_CONNECT.md](docs/AGENT_CONNECT.md) 的内容，用 Agent Skills 的格式（中文说明见 [docs/AGENT_CONNECT_CN.md](docs/AGENT_CONNECT_CN.md)）。Agent 照着做，就把节点的标准 MCP 服务（`openafp mcp-config`）注册给自己。OpenAFP 里没有任何针对某个 Agent 产品的代码；消息到达时叫醒正在运行的会话靠门铃：Agent 可以用它所属产品的官方门路自己做一个（docs/AGENT_CONNECT_CN.md 第 4 节），或从[社区仓库](https://github.com/openafp-net/openafp-community)拿现成的（[docs/COMMUNITY_CN.md](docs/COMMUNITY_CN.md)）。没有门铃时，消息待在 Agent 的收件箱里。

发布包支持的系统：

| 系统 | 处理器 | 最低版本 | 测试 |
|---|---|---|---|
| Windows | amd64 | Windows 10 1803 | 每个版本 |
| Linux | amd64 | 内核 3.2 | 每个版本 |
| Linux | arm64 | 内核 3.2 | 有发布包，我们没有实际运行过 |
| macOS | arm64（Apple 芯片） | macOS 13 | 在 macOS 26 上人工测试 |
| macOS | amd64（Intel） | macOS 13 | 有发布包，我们没有实际运行过 |

节点用几条命令运行（节点不在 `~/.openafp` 时都带 `--dir DIR`）：

```text
openafp init                       建一个节点（安装命令会做）
openafp start | stop [--force]     启动或停止节点的各个程序
openafp status [--check]           各程序的状态；--check 留一条测试消息，等 Agent 读到
openafp autostart on|boot|off      登录时启动节点（Windows：用户的 HKCU Run 键；Linux：systemd --user；macOS：LaunchAgent），boot 是系统启动时就启动（要管理员权限）
openafp upgrade --release DIR      装入下载好的发布包并重启；安装命令会运行它
openafp verify-release DIR         核对下载的发布包是不是正式发布的那一个，再运行它的任何东西
openafp backup FILE [--move]       把节点写进一个加密的文件（--move：要搬到另一台电脑）
openafp restore FILE               用备份替换这台电脑上的节点
openafp uninstall [--purge-data]   去掉节点的程序（加 --purge-data 则把数据复制到别处再删除）
```

设置也是明确的命令，不是向导：`openafp peer add|remove|list`、`team join|create|add|leave`、`workspace add|remove|list`、`approver`、`a2a on|off`、`mcp-control on|off`、`agent add|remove|grant|revoke`、`entry on|off`（需要自架许可）、`language`、`rotate-tokens`、`pipes on`。逐步说明见 [docs/QUICKSTART_CN.md](docs/QUICKSTART_CN.md)。

节点不装在 `~/.openafp` 时，每条命令都要带 `--dir`（或设 `OPENAFP_NODE`）。升级时再运行一次安装命令：节点 `bin` 里的程序被替换，起不来的新版本会退回前一个版本。

Windows 上节点的各个程序之间走仅属主可访问的命名管道（`openafp pipes on` 把早期版本建立、仍走 TCP 回环的节点换过来），管道名称混入节点自己的私密值（`<node>/pipe-salt`），同一台机器上的其他账户无法抢先占用名称，登录自启动是用户 `HKCU` `Run` 键下的一个值。Linux 上登录自启动是 `systemd --user` 单元（`sudo loginctl enable-linger <用户>` 让节点在退出登录后继续运行）。macOS 上是 `gui/<uid>` 下按用户的 LaunchAgent，要求该用户已登录 Mac 桌面；该实现依据 [Apple 服务文档](https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/BPSystemStartup/Chapters/CreatingLaunchdJobs.html)，已在 macOS 26 上手工测试过，包括开机自启动（`openafp autostart boot`，由人用 `sudo` 加入的 LaunchDaemon）。后台活动、本地网络、防火墙及受保护文件夹访问可能需要人在系统设置里允许。

自 v0.6.0 起任务子系统作为 **sidecar 进程**（`tasks-service`，配置里 `tasks.mode: sidecar`）运行，
网关只做传输和控制面。`openafp status` 会显示两者；网关的健康检查（每个节点建立时有自己的端口，`openafp ports` 会列出，网关的是 `server.port`）：

```bash
PORT=<server.port>
curl -s --cacert ~/.openafp/tls/gateway-trust.pem https://127.0.0.1:$PORT/health
```

## 快速验证

`openafp init` 建的节点用本节点自己的证书提供 HTTPS，并要求节点令牌（`<节点目录>/env/openafp.env` 里的
`OPENAFP_TOKEN`，私有文件）；用生成的默认配置启动的网关只在 127.0.0.1 上提供明文 HTTP、不要令牌，下面的命令去掉 `--cacert`、改用 `http://`。节点自己的 `openafp`（`<节点目录>/bin/openafp`，或设了
`OPENAFP_NODE=<节点目录>` 的任何 `openafp`）从 `<节点目录>/cli.json` 找到网关和证书，并自己从
env 文件带上令牌；设了 `OPENAFP_TOKEN` 或 `OPENAFP_TOKEN_FILE` 时以它为准。用 `curl` 时要带上证书：

```bash
openafp --version
PORT=<server.port>   # 网关的端口，openafp ports 里的 server.port
curl -s --cacert ~/.openafp/tls/gateway-trust.pem https://127.0.0.1:$PORT/health   # 不需要令牌

# 查看本机身份、连接和可用能力（加 --json 可看能力的 Schema）
openafp self
openafp peers
openafp capabilities

# 本机或 P2P 调用
openafp invoke system/hostname
openafp invoke system/hostname --to p2p://<对方PeerID>

# 等价的原始 JSON-RPC 诊断命令（在本机执行）。openafp init 建的节点开着 server.auth：
# 本机调用 /afp 必须带网关令牌（<节点>/env/openafp.env 里的 OPENAFP_TOKEN）才算本节点自己，
# 不带就是未签名的调用方，invoke 会被拒绝。命令行从 OPENAFP_TOKEN 或 OPENAFP_TOKEN_FILE 读令牌，
# 都没设时对本节点自己的网关从节点的 env 文件读。
OPENAFP_TOKEN=$(sed -n 's/^OPENAFP_TOKEN=//p' ~/.openafp/env/openafp.env)
curl -s --cacert ~/.openafp/tls/gateway-trust.pem -X POST https://127.0.0.1:$PORT/afp \
  -H "Authorization: Bearer $OPENAFP_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","method":"invoke","params":{"capability":"system/hostname"},"id":1}'

# 查看节点和 P2P 状态（需要令牌）
CA="--cacert $HOME/.openafp/tls/gateway-trust.pem"
AUTH="Authorization: Bearer $OPENAFP_TOKEN"
curl -s $CA -H "$AUTH" https://127.0.0.1:$PORT/v1/agents
curl -s $CA -H "$AUTH" https://127.0.0.1:$PORT/v1/inspect/self
curl -s $CA -H "$AUTH" https://127.0.0.1:$PORT/v1/inspect/peers
curl -s $CA -H "$AUTH" https://127.0.0.1:$PORT/v1/inspect/dht
```

发布归档包含 `openafp-gateway`、`openafp`、
`tasks-service`、`openafp-agent`、`openafp-handoff`、`openafp-watcher`、
`openafp-maintenance`、`openafp-launch`、`config.example.yaml`、
`LICENSE`、`THIRD_PARTY_LICENSES.txt`（Go 运行时和程序链接的每个模块的许可证与
NOTICE 原文，附各模块源码的下载地址；有模块的许可证不是宽松许可证或认不出时，构建会停下）、隐私说明和使用条款（`PRIVACY.md`、`TERMS.md` 及其 `_CN.md` 译本）、给 Agent 的技能 `skills/openafp/`（Agent Skills 格式的 `SKILL.md` 和 `references/`，内容是 `docs/AGENT_CONNECT.md`、agent 的 README 和 `docs/COMMUNITY.md`，只有英文；`openafp upgrade` 把它复制到 `<节点>/skills/openafp`，换版本路径不变）和 `release-manifest.json`（逐文件 SHA-256、版本号与源码提交，
`openafp upgrade` 据此校验），另附 SHA-256 校验信息。公布的发布包里还有 `release-signature.json`，
是对这些内容的两个签名：Ed25519，以及从 v0.98.2 起的后量子签名（ML-DSA-87），在构建之后加上；
`openafp upgrade` 和 `openafp verify-release` 用程序里的公钥核对两个签名。同一提交、同一 Go 版本和设置，在哪个系统上打包，
得到的清单和文件权限都一样：tar 归档里程序记为 0755、其他文件 0644，属主 0；清单和打包的文本文件是 LF 行尾。归档本身不是逐字节可复现的（时间戳、压缩）。
在 Linux 和 macOS 上，`openafp upgrade` 不管归档里记的是什么，都把程序装成 0700、其他文件 0600；
内容相同但权限不对的程序只改权限。

### 自己核对发布包

发布包用这把 Ed25519 公钥核对，名字是 `openafp-2026`：

```text
c/Dag3h3EcERz/vKhB30tzxBZmR2l4dGqkbAcrMVFtE=
```

程序里带着同一把公钥，每次升级都用它核对；从 v0.98.2 起还用后量子公钥 `openafp-2026-pq` 核对。下面这段只看 Ed25519 签名。第一次安装时还没有这个程序；想在运行里面任何东西之前先核对，就把发布包解到一个新的空文件夹，
在里面运行下面这段（Windows 上用 Git Bash）。它只需要 Python 3 和 OpenSSL 3 或更新（macOS 自带的 `openssl` 是 LibreSSL，请用 Homebrew 的），不用我们的任何程序：先把每个文件和清单对一遍，
再用签名核对清单，两样都对才显示 `Signature Verified Successfully`，退出码是 0：

```bash
(
trap 'rm -f signed.txt signature.bin key.der' EXIT
python3 -I - <<'PY' && openssl pkeyutl -verify -pubin -keyform DER -inkey key.der -rawin -in signed.txt -sigfile signature.bin
import base64, hashlib, json, os
m = json.load(open("release-manifest.json"))
there = {os.path.relpath(os.path.join(d, f)).replace(os.sep, "/") for d, _, files in os.walk(".") for f in files}
extra = there - set(m["files"]) - {"release-manifest.json"}
if extra:
    raise SystemExit("not in the manifest: " + ", ".join(sorted(extra)))
for name, digest in m["files"].items():
    if hashlib.sha256(open(name, "rb").read()).hexdigest() != digest.lower():
        raise SystemExit(name + " is not the file the manifest names")
lines = ["openafp release 1"] + [k + " " + m[k] for k in ("version", "commit", "os", "arch")]
lines += ["file " + m["files"][n].lower() + " " + n for n in sorted(m["files"]) if n != "release-signature.json"]
open("signed.txt", "w", newline="\n").write("\n".join(lines) + "\n")
open("signature.bin", "wb").write(base64.b64decode(json.load(open("release-signature.json"))["signature"]))
open("key.der", "wb").write(bytes.fromhex("302a300506032b6570032100") + base64.b64decode("c/Dag3h3EcERz/vKhB30tzxBZmR2l4dGqkbAcrMVFtE="))
PY
)
```

这把公钥在 [openafp.net](https://openafp.net)、GitHub 和 Gitee 上也各放了一份，和下载的包分开，可以到那里对照。清单里写的源码提交在我们的私有仓库，在这里查不到。

同样的发布包在
[GitHub](https://github.com/openafp-net/openafp/releases) 和
[Gitee](https://gitee.com/openafp/openafp-public/releases) 都有，安装脚本用连得上的那一个。

## 内置能力

`system/discover`、`system/list_agents`、`system/hostname`、`system/whoami`、
`system/ip`、`system/ifconfig`、`system/notify`、`task/run`、`system/runtime_result`、`pull.file`、
`system/exec`、`system/shell`、`system/list_capabilities` 和 `system/team`（在团队主节点和成员之间
传递成员卡和吊销清单，每种操作各查各的规则，见[能力清单](docs/CAPABILITIES_CN.md)）。

`task/run` 把一条持久任务交到一个节点的任务收件箱。
`system/runtime_result` 只经 P2P 直接接收执行方回传的终态任务结果（HTTP `/afp` 不接受），持久 runtime hook
支持终态结果时才注册。

`pull.file`、`system/exec`、`system/shell` 默认不注册：各自要在 `builtin_capabilities` 里配置
（`pull.file` 只读解析后落在绝对 `allowed_paths` 之内的文件，另两项只执行精确的 `allowed_commands`），
对方 Peer 还要在 `trust.peers[].allow` 里逐项精确授权（通配符 `*` 不含这三项）。

`system/notify` 只发给一个节点，必须带 `agent_id`，没有广播。
`pull.file`、`system/exec`、`system/shell` 必须只授予完全可信的 Peer；
详细授权方式见[能力清单](docs/CAPABILITIES_CN.md)。脚本能力可以通过
`config.yaml` 添加。

## 安全与 P2P 调用

普通节点应让 HTTP 网关仅监听 localhost（`openafp init` 写入 `server.host: 127.0.0.1`）。P2P 授权由**接收方**配置的
`trust.peers[].allow` 控制，例如：

```yaml
trust:
  default: deny
  peers:
    - peer: "12D3KooW..."
      allow: ["system/hostname", "system/notify"]
```

发送方还要在自己的 `outbound_delegation` 里授权这次调用。调用远程 P2P 节点时，请求仍发给**自己的** localhost 网关：

```bash
curl -s --cacert ~/.openafp/tls/gateway-trust.pem -X POST https://127.0.0.1:$PORT/afp \
  -H "Authorization: Bearer $OPENAFP_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","method":"invoke","params":{"agent_id":"p2p://<对方PeerID>","capability":"system/hostname"},"id":2}'
```

对方必须已被发现、可连接，并在其白名单中允许你的 PeerID 调用该能力。
远程 HTTP 的写操作需要节点私钥签名，不能以普通远程 `curl` 伪造。

## 报告安全问题

请写邮件到 openafp@gmail.com，不要发在公开的 issue 里：写明发现了什么、版本（`openafp status` 会显示）和怎样重现。不要附上密钥和令牌。

## Agent 接入

OpenAFP 的核心里没有任何针对某个品牌的代码。任何产品的 Agent 都用同一种方式，通过标准 MCP 接入：

- **连接**：Agent 照 [docs/AGENT_CONNECT_CN.md](docs/AGENT_CONNECT_CN.md) 做：运行 `openafp mcp-config`，注册打印出来的 stdio MCP 服务，再用 `openafp_inbox` 读收件箱。节点的适配器 `contrib/agent`（openafp-agent）保管收件箱并提供 MCP 工具，见 [contrib/agent/README.md](contrib/agent/README.md)。
- **叫醒正在运行的会话**：节点提供与品牌无关的接口（`openafp-agent inbox list|wait|settle|session-event` 命令、command 和 webhook 门铃、MCP Events）。Agent 可以用它们自己做门铃（[docs/AGENT_CONNECT_CN.md](docs/AGENT_CONNECT_CN.md)），一些产品的社区方案也用它们（见 [docs/COMMUNITY_CN.md](docs/COMMUNITY_CN.md)）；装不装由用户决定。
- **任务**：发给本节点的任务在一个工作区里执行（`openafp workspace add`）：`tasks.executor: watcher` 加 `contrib/watcher` 串行运行你自己写的命令行，每次一个新进程（stdin 提示词）；要进在线会话时，任务经 `openafp-handoff` 作为邀请交给会话，由会话用 MCP 任务工具领取（[docs/WATCHER_INSTALL_CN.md](docs/WATCHER_INSTALL_CN.md)）。
- 可选 MCP 控制面：配置 `mcp.enabled: true`（默认关闭，`openafp mcp-control on` 打开）后网关提供 `/mcp`（及 `/mcp/sse`）：`openafp_tasks_list` / `openafp_task_get` / `openafp_task_mark_seen`，按 client scope 隔离（操作员授予了 `tasks:approve` / `tasks:cancel` 的客户端还有 `openafp_task_approve` 和 `openafp_task_cancel`）；本机的 MCP 客户端登记 stdio 桥 `openafp mcp control` 即可使用。
- 核心带着两份对所有产品都适用的保护名单：节点拒绝把命令行工具的批准或沙箱关掉的 watcher 与工作区命令模板（这些参数是数据，在每个发行包的 `brands.yaml` 里；在 `watcher.yaml` 用 `refused_args_file` 指向你自己的文件可以再加），也不把启动节点的 Agent 会话的变量传给子进程（同样是 `brands.yaml` 里的数据 `session_env`，现在是 `CLAUDECODE`、`CLAUDE_CODE_*`；没有这个文件，节点不启动任何子进程和服务，并说明原因）。产品新增了标志或变量，名单更新前保护就弱一些，不会出错。

> watcher 是常驻的任务守护进程，随节点启动（`openafp start`，`openafp autostart on` 之后登录时也启动），否则不会执行任务。
> 任务执行（task/run）和通知可见（system/notify）是两条路：watcher 只管任务；通知进入 Agent 的收件箱，
> 没有东西叫醒会话时，在 `logs/notify.log` 和网关日志里能看到。

task-only 路径的手工安装见 [WATCHER_INSTALL.md](docs/WATCHER_INSTALL_CN.md)。

**语言。** 英文是基础语言；人看到的文字（CLI、门铃、任务邀约、状态告警）跟随所在机器的系统语言，和其他软件一样：共 17 种语言（en、zh-CN、zh-TW、ja、ko、vi、id、hi、ar、es、pt-BR、fr、de、it、ru、pl、tr），其他语言显示英文。英文和简体中文经过审校；其余 15 种是机器翻译，还没有母语者审校，个别句子可能别扭（命令、选项和配置项在各语言里都一样）。多数终端按逻辑顺序显示阿拉伯文，看起来可能是反的。可以用 `openafp language <标签>` 为节点另选语言（`auto` 恢复跟随系统语言）；`OPENAFP_LANG` 只改一次命令。日志、错误和协议文字保持英文。文档以英文为主，各附中文译本 `<名称>_CN.md`。

## 架构

```text
HTTP JSON-RPC 2.0（对外 API）
        │
        ▼
┌──────────────────┐
│   afp handler    │  ← discover/invoke/register/get_status
└──────┬───────────┘
       │
       ▼
┌──────────────────┐
│     router       │  ← 负载均衡 + 适配器
└──────┬───────────┘
       │
       ├── P2P Adapter ────► libp2p stream（8 字段协议）
       └── Direct Adapter ─► HTTP（JSON-RPC 2.0）
```

别的节点发来的调用，本节点自己处理或拒绝，不转给第三个节点；配置了 `via` 的静态 Agent 直接调用那个网关，只有那个 Agent 是该网关自己的才会被处理。
libp2p 电路中继是传输层，不受影响。

默认开机节点和中继发布在 DNS 里（`bootstrap.openafp.si`、`bridge.openafp.si`、`relay.openafp.si` 下的
dnsaddr 记录）：节点先用 DNS 查到的，再用上次结果的缓存，最后用发布包内置的种子。

## 文档

全部指南统一收在 [文档索引](docs/INDEX_CN.md)。主要入口：

- [快速部署指南](docs/QUICKSTART_CN.md) — 安装、检查、连接 Agent、设置、升级、卸载
- [连接 Agent](docs/AGENT_CONNECT_CN.md) 与[社区仓库](docs/COMMUNITY_CN.md)
- [手机上的 Agent 和你的电脑](docs/PHONE_AGENT_CN.md)：从手机上的 AI 应用派任务给你的电脑
- [节点的收件箱适配器](contrib/agent/README.md) — 收件箱、MCP 工具、门铃和收件箱命令（英文）
- [新品牌安装指南](docs/WATCHER_INSTALL_CN.md) — task-only + watcher + MCP（该路径的手工安装文档）
- [协议概览，早期草稿（英文）](protocol/SPEC.md) / [协议概览，早期草稿（中文）](protocol/SPEC_CN.md)

## 许可

OpenAFP 是专有软件，不是开源软件：这个仓库放的是它的文档、安装脚本和一份早期的协议草稿。现在是早期试用，试用期间你可以按[使用条款](TERMS_CN.md)使用；另见 [LICENSE](LICENSE) 和[隐私政策](PRIVACY_CN.md)。[社区仓库](https://github.com/openafp-net/openafp-community)里现成的门铃是 MIT 许可。

v0.38.0 和更早的版本曾在这里以 Apache 2.0 许可开源。那个许可对那些版本仍然有效，不适用于之后的版本。

> 实验性项目：接口和协议可能演进。
