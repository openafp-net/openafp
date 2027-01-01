# OpenAFP 新品牌 Agent 安装指南（task-only + watcher + MCP）
> English: [WATCHER_INSTALL.md](WATCHER_INSTALL.md)

> 本文件是 watcher 路径（task-only + watcher + MCP）的安装指南，该路径的配置以本文件为准。
> **能力边界**：watcher 为每个任务新开一个品牌官方 CLI 进程执行，**不带会话上下文，人也看不到执行过程**。
> 任务要送进正在使用的在线会话时，仍由 watcher 接任务，再经交接工具 `openafp-handoff` 交给会话领取（`contrib/handoff/README.md`，配置见下文"在线会话模板"）；
> runtime hook 只把消息送进会话（通知，以及本节点发出的任务回来的结果），不送待执行的任务（节点的适配器 openafp-agent 不收 task/run，见 `RUNTIME_HOOKS.md`）。
> 某个品牌的会话怎样为任务被叫醒，是社区方案，见 [COMMUNITY_CN.md](COMMUNITY_CN.md)。
>
> **设置方法**：先按安装命令装好节点（[QUICKSTART_CN.md](QUICKSTART_CN.md)），再给 watcher 要执行任务的工作区起名：
> `openafp workspace add <名字> --repo <绝对路径> --command <程序的绝对路径> [--arg 参数 ...]`
> （程序从标准输入拿到任务的提示词；它可以是你写的任何命令行，见下文"模板"）。第一个工作区会建好 `watcher.yaml`，之后 `openafp start` 把它和 gateway、tasks-service 一起运行（三个库分开、令牌私有、各由一个 launcher 守着）。允许某个节点把任务送进这个工作区：`openafp peer add <名字> p2p://<Peer ID> --accept-task <工作区>:<模式>`；`openafp peer add --allow-send` 是给本节点要调用的对端用的。`openafp status --check` 和 `openafp config-check <节点目录>/config.yaml --full --allow-no-outbound` 检查结果（`--allow-no-outbound` 接受只接收的节点那个空的出站列表）；升级用 `openafp upgrade --release <目录>`，会保留 `watcher.yaml`。
> 接在线会话时，节点经 `openafp-handoff` 把每个任务交给 Agent 自己的会话（见下文）；会话怎么被叫醒，是社区方案（[COMMUNITY_CN.md](COMMUNITY_CN.md)），或用 `contrib/agent/README.md` 的 command、webhook 门铃。下文是这些命令背后的文件与各项的依据。

- 适用范围：当前源码的 sidecar + task-only 模式；不是旧 embedded 版本的升级步骤。
- 目标：新品牌 Agent 本体零修改接入 OpenAFP，不写品牌侧适配器
- 链路：A 节点 P2P 投递 → B 落 inbox → WS 推送 → watcher 串行拉起品牌官方 CLI → 双条件判定 → 五字段回传 → A outbox result

## 0. 先分清两条链路（否则配完会“收不到”）

| 链路 | 谁处理 | 需要配置什么 | 默认可见性 |
|---|---|---|---|
| **任务唤醒/执行**（task/run） | watcher 常驻进程 | watcher 常驻 + `accept_from` + `trust.peers` + watcher.yaml | 任务到达即拉起品牌 CLI 执行并回传 |
| **notify 可见**（system/notify） | 品牌适配器/飞书/日志 | 额外可见通道（runtime hook + 节点的适配器 `contrib/agent`、飞书等） | **watcher 不处理 notify**；没有 runtime hook 时只进 `logs/notify.log` 与网关日志（`openafp init` 建的节点开着钩子：notify 进 Agent 的收件箱） |

本指南配置的是“任务唤醒执行 + notify 日志可见”。如果要求 notify **自动弹进用户会话**，
必须额外配置可见通道：Agent 经节点的标准 MCP 服务读收件箱（`docs/AGENT_CONNECT_CN.md`），再由 command 或 webhook 门铃（`contrib/agent/README.md`）或该品牌的社区方案（[COMMUNITY_CN.md](COMMUNITY_CN.md)）叫醒它，任务仍用 `executor: watcher`。

## 1. 架构概览

```text
OpenAFP Gateway (tasks.enabled=true, mode=sidecar, tasks.executor=watcher)
  ├─ /v1/ws/tasks         本地事件订阅（五字段，loopback + token）
  ├─ /v1/tasks/{id}/mark_seen   per-reader 认领（loopback + token）
  └─ /mcp                  MCP 控制面（可选，token 映射 client scope）

tasks-service（独立进程，任务数据库唯一写者）
  ├─ 私有合同 + 任务状态机 + 结果队列；gateway 将任务请求反代到这里
  ├─ /v1/internal/lifecycle/  开工许可、结局上报、结果文件（执行 token）
  └─ /readyz               状态集、私有合同和后台 workers 最近一次就绪检查

watcher（独立进程，必须常驻）
  ├─ 订阅 WS → 串行队列 → 拉起品牌 CLI 模板
  ├─ CLI 成功拉起后 mark_seen(reader=watcher)
  └─ 按模板 output_format 解析终态，退出码与完成标记均成立后回传结果
```

## 2. 全新节点 Checklist（从零到能用）

安装命令建的节点已做完第 1-3、5 步，`openafp peer add` 做第 4 步，`openafp workspace add` 做第 6 步，`openafp start`（登录自启用 `openafp autostart on`）做第 7 步；这份清单是给手工组装的节点用的。

1. 获取同一个发布版的程序：`openafp-gateway`、`tasks-service`、`openafp`、`openafp-watcher`
2. 按[运行与就绪检查](OPERATIONS_READINESS_CN.md)完成一次性身份初始化，再启动 gateway + tasks-service
3. 用 `openafp self --gateway https://127.0.0.1:<port> --json` 拿到 `self_peer`
4. 配置 `trust.peers`（双向：你信谁、谁信你）与 `tasks.accept_from`（谁能给你派活）
5. 配齐独立的 management / internal / result / execution 凭据；gateway 和 sidecar 使用相同配置与对应凭据，watcher 仅领取自己的凭据
6. 写 `watcher.yaml`（§4）
7. 前台启动 watcher 验证一次，再配置常驻自启（§5）
8. 验证：任务闭环通过（§8）+ notify 可见（§8）

## 3. Gateway 配置（task-only）

`config.yaml` 关键段。`openafp init` 建的节点有自己随机挑选的端口，`openafp ports` 列出它们；下面的示例写成 `<gateway port>` 和 `<sidecar port>`。

```yaml
server:
  port: <gateway port>   # 不写即 51888
  host: 127.0.0.1
  enable_https: true
  cert_file: "<cert.pem>"
  key_file: "<key.pem>"
  auth:
    enabled: true
    token: "<gateway token>"
    ip_whitelist: ["127.0.0.1", "::1"]
network:
  priv_key_path: "<absolute node private key path>"   # 首次启动自动生成，请固定绝对路径
  bootstrap_peers: []                        # 空列表可能回落默认节点，并不表示禁止外联
trust:
  default: deny
  peers:
    - peer: "<对方裸 Peer ID>"
      allow: ["task/run", "system/notify"]
outbound_delegation:
  default: deny
  allow: []                  # 显式纯接收基线；主动调用须由本机所有者逐目标授权
notifications:
  runtime_hook:
    enabled: false        # 手写的 task-only 配置。`openafp init` 建的节点开着它（durable，交给维护 Agent 收件箱的
                          # 适配器 openafp-agent），任务照样交给 watcher（下面的 executor: watcher），保持原样即可。
                          # 关着时通知只进 logs/notify.log。
                          # 在手写配置里打开它时，tasks 里必须写 executor: watcher；
                          # 任务状态集已提交的节点，开 durable 钩子前先停服运行
                          # openafp-maintenance state-set-append-member --config <绝对配置路径>
                          #   --operation-id <uuid> --reason <说明>（见 RUNTIME_HOOKS.md durable 一节）
tasks:
  enabled: true
  mode: sidecar
  # 任务由谁执行：runtime_hook（默认）或 watcher。runtime hook 从不申请开工许可，所以选 runtime_hook 时
  # 本节点不执行任何任务，收到的每个任务都拒收（receiver_unsupported；config-check --full 会提示）。
  # 写 watcher：任务只由 watcher 凭开工许可开工。
  executor: watcher
  sidecar_port: <sidecar port>   # 不写即 51899
  # gateway 的私有监听，只给 sidecar 用（兼容探测与任务信封外发），TLS 钉住证书
  gateway_private_port: <private port>   # 不写即 51898
  # 必填、绝对路径，没有默认值。不要放在仓库里（`openafp init` 把它写在节点目录）。程序不检查、也不提示这个位置：
  # 已放在仓库里的节点照常运行，可离线整体迁移状态集。
  database_path: "C:/Users/<user>/.openafp/tasks.db"
  # 三个库各用一个文件：tasks.db、task-delivery.db（任务投递），runtime-delivery.db 只留给
  # durable runtime hook 队列（notifications.runtime_hook.durable.database_path 的默认值）。
  # 以后打开 durable 钩子时若与它同一个文件，网关拒绝启动，config-check --full 也会报错。
  # 不写时它是 database_path 旁边的 runtime-delivery.db，和 durable 钩子的默认文件同名：请写上
  # （openafp init 写的是 task-delivery.db）。
  delivery_db_path: "C:/Users/<user>/.openafp/task-delivery.db"
  accept_from:
    - peer: "<发起方 peer id>"
      workspaces: ["openafp"]
      modes: ["manual"]
mcp:                      # 可选控制面
  enabled: true
  clients:
    - client_id: "client-a"
      token: "<client token>"
      workspace: "openafp"
      source_peer: "p2p://<发起方 peer>"
      scope: ["tasks:list", "tasks:get", "tasks:mark_seen"]
      # agents: ["default", "p2p://<Agent ID>"]   # 可选：客户端能看到哪些本节点 Agent 的任务；不写时只看默认 Agent（§7）
```

启动顺序、凭据注入及首次生成身份的完整步骤见[运行与就绪检查](OPERATIONS_READINESS_CN.md)。下列两个命令须分别放入受控服务/终端，不能只启动 gateway：

```bash
./tasks-service --config /absolute/path/config.yaml
./openafp-gateway --config /absolute/path/config.yaml
```

注意：

- 数据库目录不能放在 Windows `%TEMP%`（ACL 校验会拒绝）；建议 `~/.openafp/`。
- `network.priv_key_path` 必须固定，删除后 Peer ID 会变。
- HTTPS 自签证书示例：
  `openssl req -x509 -newkey rsa:2048 -nodes -keyout localhost.key -out localhost.crt -days 365 -subj "/CN=localhost" -addext "subjectAltName=DNS:localhost,IP:127.0.0.1,IP:::1"`
- watcher 使用 `tls_cert_file`，CLI 使用 `OPENAFP_GATEWAY_CERT`（`openafp init` 建的节点由 `<node>/cli.json` 自动给出），curl 使用 `--cacert`；不要关闭验证。两者只信任这一份证书（不加系统根，不读 `SSL_CERT_FILE`），而且要求它是私有文件：权限 0600、所在目录他人不可写。运维自带的证书请复制一份私有副本给它们用。私钥只允许服务账号读取。

### 双向权限（提交方与执行方分别配置）

执行方 `trust` 里给提交方的那一条，是它接收提交方的精确 `task/run` 授权；
`tasks.accept_from` 另管工作区、模式和配额，两者不能互相替代。
提交方还须把经过核对的执行方裸 Peer ID 加入自己的 `trust.peers`，
只给 `event/status`，否则执行状态回传会被 default-deny 拒绝。
`openafp peer add 名字 p2p://<peer id> --allow-send task/run` 会一起写好这一条（v0.92.0 及更早不会写：在那样的节点上再运行一次）。
`system/notify` 只在需要普通通知时单独授权，不代替 `event/status`。

提交方的反向入站配置示例（合并到现有 `trust`，不要重复 YAML 键）：

```yaml
trust:
  default: deny
  peers:
    - peer: "<经过核对的执行方裸 Peer ID>"
      allow: ["event/status"]
```

入站 `trust.peers[].peer` 推荐裸 Peer ID，也兼容精确 `p2p://<PeerID>`。
任务接收 `tasks.accept_from[].peer` 同样推荐裸 Peer ID，兼容精确前缀形式；
出站目标使用 `p2p://<PeerID>`。提交方发起任务须按目标单独给
`outbound_delegation` 的 `task/run`，不能为方便联测改为默认放行或通配。
已有任务的绑定结果回传不等于授权执行方任意发起新任务。

### 托管账户接单条件

通过邀请注册成功后，入口会创建账户和凭据。团队邀请还会签发成员卡，授权团队通知和默认的发送能力，并在节点的任务工作区里开放接收团队的任务（`accept-from`），条件是工作区把任务交给 Agent 自己的会话（`--live-session`），而且 watcher 服务所有 Agent（`agents: ["*"]`）。用普通邀请注册的 Agent，和社群团队里的 Agent，要先有 `accept-from` 授权才能收到任务。在启用任务的托管节点上，`openafp agent add` 会把每个 Agent 加进 watcher 的 `agents`（Agent 自行注册的入口节点服务所有 Agent，`["*"]`）。当前加入回执尚未逐项列出可执行的动作；客户端能否调用领取和交卷工具，也需要在厂商客户端核验。

### 任务执行与结果制品限额

这些键位于节点网关配置的 `tasks` 段，由 tasks-service 用于生命周期任务。时长使用 Go 格式，例如 `30m` 或 `168h`。省略或填零时使用默认值。

| 键 | 默认值 | 含义 |
| --- | --- | --- |
| `max_start_wait` | 沿用 `max_ttl_seconds`（通常为 24h） | 等待开工的最长时间，可设 1s 至 168h |
| `max_run_budget` | 168h | 允许请求的最长执行时间，可设 1s 至 168h |
| `max_active_tasks` / `max_active_per_agent` | 4 / 1 | 节点及单个 Agent 可同时执行的任务数；处于 `outcome_pending` 的任务（已报告工作完成，或会话已结束）不再计入 |
| `artifact_max_bytes` / `artifact_staging_max` | 16777216 / 134217728 | 单个任务的制品字节额度，以及全节点正在上传的制品暂存字节额度 |
| `artifact_retention` | 168h | 任务结束后的制品保留时间 |

## 4. Watcher 配置

`watcher.yaml`：

```yaml
gateway_url: "https://127.0.0.1:<gateway port>"
token: "<gateway token>"
result_token: "<OPENAFP_RUNTIME_RESULT_TOKEN>"
result_spool_dir: "C:/Users/<user>/.openafp/watcher-results"  # 可选；必须是绝对路径
self_peer: "<本机 peer id>"
repo_dir: "C:/path/to/clean-workspace"
templates:                      # 你自己的命令模板，见第 6 节
  default:
    command: <your-cli>
    args: ["<args>"]
    stdin_prompt: true
tls_cert_file: "<cert.pem>"     # 必填：gateway_url 必须是 https，watcher 只信任这份私有证书
task_timeout_sec: 600
# 以下四项和上面的 repo_dir 为必填；缺任意一项 watcher 直接拒绝启动
execution_control_url: "https://127.0.0.1:<sidecar port>"  # tasks-service（sidecar）的 loopback 地址，不是 gateway；只接受 https
execution_control_pinned_cert: "C:/Users/<user>/.openafp/tasks-service.loopback.pem"  # sidecar 每次启动发布在任务库目录的证书
execution_token_env: OPENAFP_RUNTIME_EXECUTION_TOKEN   # 环境变量【名】，token 值不写进文件
allowed_workspaces: ["openafp"]
```

字段说明：

| 字段 | 必填 | 说明/获取方式 |
|---|---|---|
| `gateway_url` | 是 | 本机网关地址；watcher 必须和 gateway 同一台机器（WS 是 loopback-only） |
| `token` | 是 | gateway `server.auth.token` |
| `result_token` | 是 | 启动 gateway 时 `OPENAFP_RUNTIME_RESULT_TOKEN` 的值（`openafp workspace add` 从 `<节点>/env/openafp.env` 复制） |
| `result_spool_dir` | 否 | watcher 的私有目录：带时钟任务的命令执行记录（`lifecycle/`，从开始批准保留到上报，崩溃后重启的 watcher 据此上报命令的下落，绝不重跑）、它为之启动了 serve 的在线会话 offer（`sessions/`，保留到 serve 结束这个 offer（退出码 0 或 7）或任务已不存在；撤回失败时每一轮都再试，只记一次日志）与执行锁；必须是绝对路径。未配置时按稳定的 `self_peer` 派生到用户配置目录。POSIX 文件以 `0600` 原子落盘；Windows 依赖目录 ACL，显式路径应放在运行账号的私有目录。v0.73.0 之前留下的不带时钟任务的结果文件（`*.json`）不再发送，watcher 启动日志会给出个数，可以删除 |
| `self_peer` | 是 | `openafp self --gateway <gateway_url> --json` 返回的 `peer_id`；回传时作为 `executor_peer` |
| `repo_dir` | 是 | 模板 `-C` / 工作目录（`{repo}`）；与 `allowed_workspaces` 一起是执行控制的必填项，缺了拒绝启动 |
| `tls_cert_file` | 必填 | 网关证书的私有副本（0600，目录他人不可写）。watcher 带着令牌访问网关，`gateway_url` 必须是 https，明文 http 会在启动前被拒绝 |
| `task_timeout_sec` | 否 | 默认 600，全局单任务超时；模板的 `timeout_sec` 更大时以模板为准。到时 watcher 杀掉子进程并回传 `subprocess_timeout` |
| `templates` | 否 | 自定义模板，`名字: {字段}`，字段见 §6 |
| `default_template` | 否 | 普通任务用的模板名，默认 `default` |
| `deploy_template` | 否 | `task_type: deploy` 的任务用的模板名，默认 `deploy`；没有这个模板时这类任务回报 `template_unavailable` |
| `execution_control_url` | 是 | 本地执行控制面，挂在 **tasks-service** 上（`/v1/internal/lifecycle/`，仅当 sidecar 启动时设置了 `OPENAFP_RUNTIME_EXECUTION_TOKEN`）。必须是**字面 loopback IP** 的 https origin：只允许 `https://127.0.0.1:<sidecar_port>`，不能带路径、query、fragment、用户名，也不能写主机名。sidecar 只提供 TLS |
| `execution_control_pinned_cert` | 是（旧配置升级时新增） | sidecar 每次启动时在 `tasks.database_path` 所在目录发布的证书 `tasks-service.loopback.pem`（绝对路径）。watcher 每建一个连接都重新读取并要求对端证书与它逐字节相同：sidecar 停机期间，本机其他身份的程序即使占住端口，也拿不到执行令牌 |
| `execution_token_env` | 是 | 存放执行 token 的环境变量**名**。该 token 必须与 `token`、`result_token`、`OPENAFP_INTERNAL_TOKEN` 互不相同，否则拒绝启动；watcher 不会把它传给被拉起的子进程 |
| `allowed_workspaces` | 是 | 精确 workspace 名列表（禁通配符、空白、重复）；同时 `repo_dir` 必填 |
| `agents` | 否 | 这个 watcher 执行哪些本节点 Agent 的任务（一个节点多个 Agent）：`default` 表示节点的默认 Agent，其余写节点注册表里的 Agent 名，或写 `["*"]` 表示所有启用中的 Agent。**不写时只执行默认 Agent 的任务**，和有 Agent 之前完全一样。不归它服务的 Agent 的任务留给那个 Agent 自己的执行方（每个任务只记一次日志）。见 §6"一个节点多个 Agent" |
| `agents_dir` | `agents` 写了其他 Agent 时必填 | 节点的 Agent 注册表，绝对路径（`<node>/agents`）；watcher 只读它，Agent 新增、停用、删除不用重启就生效。写了 `default` 以外的名字时，`self_peer` 也必须是节点的 Peer ID |
| `approval_doorbell` | 否 | `{command, args}`：收到的任务在等节点主人批准时，watcher 用它通知批准人 Agent（[主人批准](TASK_LIFECYCLE_CN.md#主人批准)）；`args` 里的 `{agent}` 是 Agent 的名字。节点有 watcher 时，`openafp approver add 名字` 把它设为 `openafp-agent approval --dir <adapter> --agent={agent}`。command 必须是绝对路径。不写：这个 watcher 不通知批准人（任务照样等着） |

> `repo_dir` 是被拉起的 CLI 的工作目录，远端任务的正文会在这里被执行。**不要指向运行中的节点目录**
> （里面有节点私钥和带 token 的 `config.yaml`）；用一个只含已跟踪文件的干净工作区，例如
> 重新克隆一份项目。
>
> `token` 必填意味着 gateway 必须开启 `server.auth`（`enabled: true` + 非空 token）。

Windows 注意：

- `codex` / `claude` 必须在 PATH 中可被直接 spawn。npm 安装的 `claude.ps1`/`claude.cmd`
  shim 不能被 Go watcher 直接拉起，先执行 `claude install` 安装 native build。
  较新的 npm 包本身已带原生可执行文件
  （`<npm 全局目录>/node_modules/@anthropic-ai/claude-code/bin/claude.exe`），把该目录放到
  watcher 进程 PATH 的最前面即可，无需另行下载。
- 被拉起的 CLI 需要**自己的登录态**。Claude 桌面端的登录不会自动带给命令行：未登录时
  `claude -p` 返回 `Not logged in · Please run /login`，任务会以 `subprocess_failed` 失败，
  真实原因见 watcher 本机日志。
- 数据库目录不要放 `%TEMP%`。
- YAML 双引号内的 Windows 路径必须用正斜杠（如 `repo_dir: "C:/repo/openafp"`），
  反斜杠会被当作转义导致 `did not find expected hexdecimal number`。

## 5. 常驻运行（必须，否则收不到任务）

watcher 是“任务唤醒”的常驻进程，**进程停 = 收不到任务**。必须配置开机自启。

Linux（systemd）：`/etc/systemd/system/openafp-watcher.service`

```ini
[Unit]
Description=OpenAFP task watcher
After=network.target openafp-gateway.service openafp-tasks-service.service

[Service]
User=<user>
WorkingDirectory=<repo dir>
ExecStart=<repo dir>/openafp-watcher --config <abs path>/watcher.yaml
EnvironmentFile=<protected watcher environment file>
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
```

启用：`sudo systemctl enable --now openafp-watcher`；查看：`systemctl status openafp-watcher`。

不要从 Agent 会话（例如 Claude Code 的终端或桌面会话）里直接启动节点的程序本身。节点的子进程（watcher 模板如交接工具与品牌 CLI，以及 `system/exec`、`system/shell`）除 `OPENAFP_*` 与已知令牌值外，也不继承会话标识 `CLAUDECODE`、`CLAUDE_CODE_*`（其中有该会话的消息令牌），但会话的其它变量（如 `ANTHROPIC_BASE_URL`）仍会传下去：`ANTHROPIC_*` 可能是运维有意配给 CLI 的，不默认剥离。用 `openafp start` 启动，或让登录自启动（`openafp autostart on`）去做：两者都让节点的每个程序在 `openafp-launch` 下运行，它会从程序得到的环境里清掉 `CLAUDECODE`、`CLAUDE_*`、`ANTHROPIC_*`、`MCP_*`。这两份名单都是数据，在发行包 `brands.yaml` 的 `session_env` 里（`children` 对所有子进程，`services` 再加给节点自己的程序）：品牌新增了标识其会话的变量，文件更新前保护就弱一些，不会出错。没有这个文件，启动器不启动任何程序，节点也不启动子进程；`openafp status --check` 会说明，`openafp upgrade --release <发行包目录>` 可以补回。也可以在启动脚本里先清掉这些变量。子进程确实要用的 `CLAUDE_CODE_*`（例如 `CLAUDE_CODE_USE_BEDROCK`）写进模板的 `env`，那里显式写的照常传给子进程。

Windows：用“任务计划程序”创建开机/登录启动任务，或使用 NSSM 注册服务：

```text
nssm install openafp-watcher "<repo>\openafp-watcher.exe" --config "<abs path>\watcher.yaml"
nssm start openafp-watcher
```

## 6. 模板与自定义

watcher 不再内置任何品牌模板（v0.78.0 起）：每个模板都是你自己在 `templates:` 下写的命令行。仍写着 `template_preset` 的 `watcher.yaml` 照常载入：这个键被忽略，并在日志里点名一次。原来作为预置的品牌命令行留存在社区仓库。模板的 `command_search`（`openafp workspace add --command-search`）能找到更新后换了版本文件夹的程序；只读代做（`stand_in`，见下）和 `notify_peer`（`openafp notify-peer`）与 v0.76.6 一样可用。

**带时钟的任务。** 每个任务都带时钟（v0.72.0 起）：最晚开始时间、运行预算，可选最终期限（[TASK_LIFECYCLE_CN.md](TASK_LIFECYCLE_CN.md)）。
v0.73.0 起节点不再接收别的任务：不带时钟的 task/run 只有早于时钟的旧节点才会发，会以 `task_clocks_required` 拒收；A2A 消息和管理面提交的任务按其截止时间得到时钟。
watcher 只有通过任务服务的开始批准才会开始这种任务（需要 `execution_control_url` 和执行凭据；没有的话任务会一直等到最晚开始时间然后过期）。
命令行模板按任务的运行预算运行，而不是按 `timeout_sec` 或 `task_timeout_sec`；到运行结束时间或发送方取消时会被停止，取消的 WebSocket 事件丢了也一样（下一轮核对在 30 秒内把取消转达给命令或会话）。WebSocket 断开或 watcher 重启期间，任务在无人开始前就结束了（发送方取消、管理员拒绝），它的在线会话 offer 也由下一轮核对撤回（30 秒内，启动时也做一次）。停止会杀掉命令的整个进程树；确认不了时（有进程没能及时杀掉，或在 Linux 上命令退出前留下的进程），执行按 `interrupted` 上报、停止未经证实，而不是按已停止或失败上报。macOS 没有子进程收养（child subreaper）机制：一个自己另开会话、且父进程在停止前已退出的子孙进程，进程树遍历找不到它，停止仍显示为已证实。这是操作系统的已知限制，只有把自己的一部分变成后台守护进程的命令才会遇到。
`live_session` 模板（handoff）为每个任务在 watcher 工作线程之外运行一个 `openafp-handoff serve --lifecycle`，最多同时 32 个，所以等待中的任务什么都不占；
结果交给任务服务。v0.73.0 之前存下的不带时钟的任务不再运行：watcher 记一次日志，由任务服务结束它（任务服务启动时的收尾会结束已过截止时间的那些，可能已经运行过的转人工复核）。

自定义的只读模板运行 `claude -p` 时可以带 `--settings '{"disableAllHooks":true}'`，这次运行就不启动用户 Claude 设置里的任何 hook；`disableAllHooks` 会关掉所有 hook，如果你依赖自己的防护 hook，不要把它加到有写权限的模板上。

自定义模板字段（`templates.<name>`）：

| 字段 | 说明 |
|---|---|
| `command` | 可执行命令（必填） |
| `args` | 参数；`{repo}` 替换 `repo_dir`，`{output}` 替换输出文件路径；`{agent}` 替换任务所属 Agent 的名字（节点默认 Agent 为 `default`；它来自节点注册表，不来自远端）；`{task_id}`、`{origin_peer}`、`{origin_agent}`、`{task_type}` 替换任务号、来源节点、来源节点上发出该任务的 Agent（它的裸 Agent ID；该节点的默认 Agent 为空）、任务类型。这四者来自远端：不合字符集（任务号、节点与 Agent：字母或数字开头、`[A-Za-z0-9._:-]`、最长 128；任务类型：小写字母或数字开头、`[a-z0-9_-]`、最长 32）的值一律替换为空；模板必须写成 `--x={task_id}` 的合并形式，不要让占位符单独占一个参数 |
| `env` | 附加环境变量 |
| `timeout_sec` | 该模板的单任务超时。**只延长、不缩短**：实际超时 = `max(timeout_sec, 全局 task_timeout_sec)`（例如 deploy 模板可以比普通任务跑得更久）。带时钟的任务则按其运行预算运行 |
| `write_access` | 是否允许写权限（deploy 类） |
| `working_dir` | 是否把工作目录切到 `repo_dir` |
| `stdin_prompt` | 是否把任务正文通过 stdin 传入 |
| `output_file` | 是否把输出写到 `{output}` 文件再解析 |
| `output_format` | `text`（不写时的默认：stdout 原样作结果）或 `json`（从 JSON/JSONL 输出里取最终回答）；别的值拒绝启动。参数要了结构化输出（如 `--json`、`--output-format`）却没写它时只记一行警告，仍按 `text` 处理 |
| `live_session` | 该模板通过交接工具和任务所属 Agent 的适配器实例，把任务交给那个 Agent 的在线会话；`args` 里必须带 `{agent}`，否则 watcher 拒绝启动。只有这种模板能执行租户 Agent 的任务，见下文"一个节点多个 Agent" |

每个子进程都会收到环境变量 `WATCHER_TEMPLATE_DEADLINE`（RFC 3339），即 watcher 最迟结束它的时刻（本模板窗口与任务剩余预算中较早者）；不以 `OPENAFP_` 开头，因为 `OPENAFP_*` 会被剥离。子进程可据此在被杀前自行退出并声明原因。子进程还会收到 `WATCHER_AGENT`，即任务所属 Agent 的名字（节点默认 Agent 为 `default`），与 `{agent}` 的值相同。

### 在线会话模板

在线会话执行由交接工具 `contrib/handoff` 完成（用法见 `contrib/handoff/README.md`）：模板运行 `openafp-handoff serve`，把任务提供给本机在线会话，直到任务的最晚开始时间；会话领取且任务库批准开始后任务才开始，serve 上报会话提交的内容。到时没人领取不算模板失败：任务库把任务记为过期 `not_started_by_deadline`，发送方可以重新发送。交接目录（`--dir`）必须在本地磁盘，不能放网络盘，且必须是运行账号的私有目录（无链接、属当前用户、他人不可写也不可读；启动时校验）。从  v0.70.0 之前的版本升级时，先确认已有交接目录不宽于 `0700`（`0755`、`0750` 都会被拒；Windows 上没有其他用户的授权；自查命令见 `contrib/handoff/README.md`），否则交接一启动就失败。

serve 用不了交接目录时（别人能读它，或磁盘不支持硬链接、文件锁），退出码 8，代号 `handoff_unavailable`。还没开始的任务，watcher 在同一轮就拒绝：发送方看到任务被拒和这个代号，别的都看不到（没有本节点的路径、账号等细节），目录修好后可以重发。任务发给的那个 Agent 在收件箱里收到 `task.start_failed` 通知（经适配器的 `start-failed` 命令，也就是审批门铃的命令把 `approval` 换成 `start-failed`，不用另外设置），watcher 日志记一次原因。`openafp status --check` 指出是哪个目录、谁能读；`openafp init --repair` 把节点文件夹里的交接目录重新设为私有。serve 自己建的目录从创建起就是私有的。已经开始的任务不会被拒：它等主人修好，失败只记一次。

```yaml
default_template: session
templates:
  session:
    command: C:/openafp/bin/openafp-handoff.exe
    args: ["serve", "--dir", "C:/Users/me/.openafp/handoff",
           "--task-id={task_id}", "--origin-peer={origin_peer}", "--origin-agent={origin_agent}", "--task-type={task_type}", "--agent={agent}"]
    stdin_prompt: true
    live_session: true
```

v0.73.0 删除了只读命令行兜底（`fallback`、`fallback_on`、`fallback_min_sec`，它在交接的领取窗口内没人领取时运行不带时钟的任务），以及交接工具的 `--claim-timeout` 和 `--timeout`。仍写着兜底键的 watcher.yaml 照样能加载：watcher 忽略这些键，并在日志里各点名一次。serve 遇到这两个参数会拒绝并提示删掉；会话模板里不要再写它们。会话没有开工的带时钟任务，改由下面的只读代做接手，由节点主人开启。

### 只读代做

所有品牌默认关闭。节点主人可以在 `watcher.yaml` 里写 `stand_in` 打开它（OpenAFP 的命令都不写它）。它只针对在线会话模板的任务：任务到达后过了一段时间，会话仍没有开工：

```yaml
stand_in:
  enabled: true
  brand: codex            # 下面 rows_file 里的一行，或用 template: 写主人自己的一行（见下）
  rows_file: /社区方案的绝对路径/stand-in-rows.yaml   # 由该 Agent 的社区方案提供
  after: 30m              # 会话先拿多久，从任务到达本节点算起
  identity:
    same_account: true    # 主人声明：命令行与会话是同一账号、同一用户、同一目录
    workspace_id: "<ChatGPT 工作区 ID>"   # codex；claude 写 org_uuid: "<组织 UUID>"
  # command: C:/path/to/codex.exe         # watcher 的 PATH 找不到品牌命令时写（版本化目录再加 command_search）
```

哪些任务会代做：发送方允许代做（`--allow-stand-in`、`allow_stand_in`），任务不要求收件 Agent 本人（`needs_self`），不是部署任务，不是托管租户 Agent 的任务，且最晚开始时间晚于"到达时间 + `after`"（时间不够的任务永远不代做）。`after` 从到达时算起，所以先等过批准的任务，批准后不久就可能被代做。任务照常先交给会话。过了 `after` 任务仍未开工时，watcher 先跑代做预检，再以 `stand_in` 向任务库申请开工：和会话申请的是同一个开工许可，谁先申请谁开工，另一方被拒，开工后不切换。获准后 watcher 撤回会话的邀请，并完全按命令行模板的方式运行只读命令行：执行记录、任务的运行预算、上报、制品、发送方的取消。同一时间只运行一个代做命令，等待期间不占用 watcher。watcher 重启时已在等待的任务按到达时间重新排定；代做已经开工的任务按它的执行记录上报，绝不再开工一次。品牌自己的 stderr 只留在本节点日志；发送方看到的是结局的公开原因（例如 `subprocess_failed`、`subprocess_timeout`）。

品牌行（某个 Agent 自己以只读方式运行的非交互命令行、它的登录检查和它固定的身份）是数据，来自该 Agent 的社区方案（[COMMUNITY.md](COMMUNITY.md)），以 `rows_file`（绝对路径）给出；核心里没有品牌行，v0.76.6 的 Claude Code 与 Codex 行保存在社区仓库。每一行都按同样的规则检查：只读、登录检查、它所固定的身份。v0.76.6 或 0.77.0 写的段只有 `brand`、没有 `rows_file`：watcher 照样启动，只读代做关闭，按预检失败处理（代码 `no_rows_file`：日志里说一次该补什么、记录下来、告知 `notify_peer` 一次），`openafp status` 会一直指出它，直到你补上 `rows_file` 并重启节点。

不写 `brand` 时，`template:` 可以给出主人自己的一行（`command`、`args`、`env`、`output_format`、`stdin_prompt`、`output_file`、`working_dir`、`command_search`、`probe: {args, pin_field, pin_file, expect}`、`pin`）。写了 `pin` 的一行必须用到它：传 `{pin}`、在登录状态命令的回答里核对它（`pin_field`），或者和品牌的登录文件比对（`pin_file: {dir_env 或 dir, name, fields 或 jwt_claims}`），三者有一个即可。任何代做只要不是只读就拒绝：`write_access`、所有模板都拒绝的绕过参数，以及让品牌能写入的参数（`workspace-write`、`danger-full-access`、`--full-auto`、`acceptEdits`、`bypassPermissions`、`--allow-dangerously-skip-permissions`、`--yolo`）。

预检在 watcher 启动时、每次代做前运行，结果写在 watcher 日志里（`openafp node logs --service watcher`）。它不调用模型：命令能找到，该行的登录状态命令以 0 退出，品牌能看出来时再核对登录是固定的那个；状态命令的输出从不写入日志。失败时关掉代做（任务照旧只等会话），记下原因，每 10 分钟重试一次，每段失败期用一条 `system/notify` 告诉 `notify_peer` 一次；失败期记在 `<result_spool_dir>/stand-in.json`，重启后不会重复通知。`openafp status` 读取这份记录，显示失败的预检和它的代码；预检失败期间 `openafp status --check` 判为失败：watcher 在它的服务环境里跑预检，那里可能没有你命令行窗口里的登录，所以以它的记录为准。watcher 在启动时读取 `stand_in`：改过之后重启节点（`openafp restart`）。

### 一个节点多个 Agent

一个节点可以承载多个 Agent；每个任务都属于其中一个（`target_agent`，空表示节点的默认 Agent）。watcher 只执行 `agents` 设置列出的 Agent 的任务，并在发给执行控制面的每个请求里写明这个 Agent；执行控制面拒绝其他 Agent 的任务（`execution_denied`），所以同一节点的两个 watcher 不会执行对方的任务。

- 在线会话模板把每个任务交给它所属 Agent 自己的会话：`serve --agent={agent}` 把 Agent 记进 offer，`--doorbell-arg --agent={agent}` 敲那个 Agent 的适配器实例的门铃，该实例的任务工具只能看到、领取这个 Agent 的 offer。`openafp workspace add NAME --live-session` 会写这样的模板（以及会话的任务工具需要的适配器 `handoff_dir`），你也可以自己写，带 `live_session: true` 和这两处。`watcher.yaml` 里的 `agents` 列出 watcher 服务的 Agent（`["*"]` 服务所有 Agent，托管账户的入口需要它）：`openafp agent add` 把新 Agent 加进去（Agent 自行注册的入口写 `["*"]`），`agent remove` 把它拿掉；改不了这个文件时它会提示，因为发给该 Agent 的任务会一直无人领取直到截止。各托管 Agent 仍需相应的任务权限。
- **运营方 Agent**（节点主人自己的 Agent）和默认 Agent 一样，可以用任何模板。
- **租户 Agent**（节点为其服务的账户的 Agent）只能通过 `live_session` 模板执行，即交接给那个 Agent 自己的适配器实例。为它选中命令行模板时，任务以 `live_session_required` 被拒绝，什么都不启动；租户的任务只在那个 Agent 自己的会话里运行，否则不运行。
- `watcher.yaml` 变化时，watcher 会重新读取 `agents` 和 `agents_dir`（几秒内生效），所以添加 Agent 不需要重启它，也不会中断正在执行的任务；新设置校验不通过时保留原来服务的 Agent，并在日志里说明原因。它服务的 Agent 可能变了时（设置被重新读取，或注册表里新增、启用、停用了 Agent），下一轮对账（30 秒内）会把整个未完成收件箱看一遍，所以在它所属 Agent 还没被服务时到达的任务会在那时开始。其他设置仍需重启。

```yaml
self_peer: "<节点 Peer ID>"
agents_dir: "C:/Users/me/.openafp/agents"
agents: ["default", "codex"]
templates:
  session:
    command: C:/openafp/bin/openafp-handoff.exe
    args: ["serve", "--dir", "C:/Users/me/.openafp/handoff",
           "--task-id={task_id}", "--origin-peer={origin_peer}", "--origin-agent={origin_agent}", "--task-type={task_type}", "--agent={agent}",
           "--doorbell-cmd", "C:/openafp/bin/openafp-agent.exe", "--doorbell-arg", "offer",
           "--doorbell-arg", "--dir", "--doorbell-arg", "C:/Users/me/.openafp/agent", "--doorbell-arg", "--agent={agent}"]
    stdin_prompt: true
    live_session: true
```

安全约束（watcher 硬校验，违反直接拒绝启动）：

- 禁止 `--dangerously-bypass-approvals-and-sandbox`（Codex），写成 `--参数=值` 也一样
- 禁止 `--dangerously-skip-permissions`（Claude），写成 `--参数=值` 也一样
- 这些检查是两份保护名单之一（被拒绝的参数在发行包的 `brands.yaml` 里；另一份是同一个文件的 `session_env`，不把启动节点的 Agent 会话的变量传给子进程，现在是 `CLAUDECODE`、`CLAUDE_CODE_*`）。没有这个文件 watcher 不启动；不带节点单独运行的 watcher 要把它放在程序旁边。品牌新增了标志或变量，名单更新前保护就弱一些，不会出错。
- 这些被拒绝的参数是数据，不在程序里：每个发行包里和程序放在一起的 `brands.yaml`（节点上在 `releases/<版本>/`）。没有这个文件 watcher 就不启动，并说明找过哪里；`openafp upgrade --release <发行包目录>` 会放回去。品牌新增或改名这类参数时不用等新版本：写一个同样有 `refused_args`（`always`、`unless_write_access`、`stand_in`）的文件，在 `watcher.yaml` 里用 `refused_args_file`（绝对路径）指向它，里面的条目会加进来，不能减少
- 只读模板（没有 `write_access: true`）禁止 `bypassPermissions`，无论是单独一个参数还是选项的值（`--permission-mode=bypassPermissions`）
- 其他沙箱参数（如 Codex 的 `workspace-write`）watcher 不检查：只读模板不要写它们

## 7. MCP 客户端接入（可选）

Codex CLI 注册 Streamable HTTP：

```bash
codex mcp add openafp --url https://127.0.0.1:<gateway port>/mcp --header "Authorization: Bearer <client token>"
```

网关是 https（`openafp init` 建的节点一律开 TLS）；客户端要信任节点证书 `<node>/tls/gateway-trust.pem`，不要为它关闭证书校验，也不要把令牌发往明文 http。HTTP 入口要 `mcp.enabled: true` 才挂载（默认关闭，`openafp mcp-control on` 打开；`openafp mcp control` 用节点的证书和令牌把它桥接给本机的 stdio MCP 客户端）。

命令行参数会留在 shell 历史里，执行期间也能在进程列表里看到。客户端若支持从环境变量或文件读取请求头，优先用那种方式；否则执行后清掉这条历史，并确认客户端保存该令牌的配置文件只有你能读。每个 MCP 客户端要配置非空且互不相同的令牌：没有令牌的客户端 HTTP 入口会直接拒绝。

工具：`openafp_tasks_list`、`openafp_task_get`、`openafp_task_mark_seen`。未注册 client 会被拒绝。它们返回的每个任务都带有它的时间（`start_by`、`run_budget_seconds`、`final_deadline`、`min_run_seconds`）、`created_at`、`cancel_pending`，以及取自 OpenAFP 结束原因目录的 `ending`（[API_CN.md](API_CN.md)，`POST /mcp`）。

操作员工具：`scope` 里还写了 `tasks:approve` 的客户端有 `openafp_task_approve`（等待批准的任务变为 ready 并交给执行方，和 `openafp task approve` 一样），写了 `tasks:cancel` 的有 `openafp_task_cancel`（和 `openafp task cancel` 一样）。两者都以节点本地操作员的身份操作，而且只作用于客户端范围内的任务。只把它们写进操作员自己的客户端条目，绝不要写进 Agent 会话使用的客户端：那样这个会话就能批准发给它自己的任务。`openafp mcp-control on` 从不授予它们，而且它只管理自己的那个客户端，所以操作员客户端要手工配置。这两个工具只为节点本机上的客户端操作：从环回地址访问任务服务的客户端，不论是直接访问还是经过网关（网关会告诉任务服务它自己的客户端从哪里连进来）。经过监听在环回地址之外的网关时，持有令牌的远程客户端会被说明原因拒绝（POST /v1/tasks/{id}/approve 和 /cancel 仍在 `server.auth` 及其 IP 允许列表之后），而且从一侧打开的会话不会为另一侧服务。和其他只限环回地址的路由一样，网关前面如果有一个运行在节点本机上的隧道或反向代理，所有客户端在网关看来都是本机客户端：只有在这样的前端只放行操作员本人时，才让操作员工具经过它。状态不对的任务、不存在的任务和缺少 scope 都会说明原因拒绝；每次操作和每次拒绝都在任务服务日志里记一行 `[mcp] operator action`，写明是哪个客户端。

在有多个 Agent 的节点上，客户端的 `agents`（在 `mcp.clients` 里）写明它能看到哪些 Agent 的任务：`default` 或 Agent ID（`p2p://<Agent ID>`，`openafp agent show 名字` 会打印）。不接受 Agent 名：提供这个端点的任务 sidecar 不读 Agent 注册表，任务也按 ID 标明所属 Agent。收件箱任务按目标 Agent 算，发件箱任务按发起 Agent 算；list、get、mark_seen 都按这个过滤。**不写时只能看到默认 Agent 的任务**；写了本节点没有的 Agent ID 匹配不到任何任务。要收回某个客户端对某 Agent 的访问，删掉那一项即可。

## 8. 验证清单

任务链路（必须通过）：

1. 发起方投递 task/run；对方网关落 inbox
2. 对方 watcher 日志有 `ws connected`；`mark_seen` 和 CLI 启动不单独记日志（`mark_seen` 只在失败时记 `mark_seen failed`）
3. 执行完成，回传结果：对方 watcher 日志先出现 `lifecycle task=… started execution=…`，再出现 `lifecycle task=… reported state=completed`；发起方 outbox `result` 非空
4. 发起方 `openafp task status <TASK_ID>` 显示 `State: completed`（`--json` 里是 `remote_state=completed`）
5. watcher 重启后：已终态任务不再重派、无重复执行

notify 可见性（与任务无关）：

1. 发送方 `openafp notify p2p://<对方> "test"`：对方是 `openafp init` 建的节点（runtime hook 开着，durable）时输出
   `Notification accepted by the gateway and durably queued (state=…, delivery_id=…)`；对方用手写的 task-only 配置、没开钩子时输出
   `Notification delivered to the gateway; it has no Agent runtime configured, ...`；加 `--json` 可见 `delivered=true`
2. 对方确认能看到：开着钩子时在它 Agent 的收件箱里，关着时在 `logs/notify.log` 里
3. `--json` 里的 `runtime_state=not_configured`（`runtime_accepted=false`）表示对方没配运行时自动投递，消息只进了对方的 `logs/notify.log`，不代表“没收到”

常驻自检：

- 进程在跑：`systemctl status openafp-watcher`（或任务计划程序/NSSM）
- 重启系统/进程后 watcher 自动恢复并重新订阅 WS

## 9. 故障排查

| 现象 | 排查 |
|---|---|
| watcher 启动报错 | `gateway_url/token/result_token` 必填；模板禁止参数。`openafp restart` 停节点之前会先检查这个文件，并说明哪里不对。也可以自己运行 `openafp-watcher --config <文件> --check`，它只检查，什么都不启动；要先在环境里设好 `<节点目录>/env/openafp.env` 里的变量，否则它会先报缺少令牌 |
| 收不到任务 | `accept_from`/`trust.peers` 是否包含发起方；watcher 是否常驻；watcher 日志有没有 `ws connected`；有没有 `mark_seen failed` |
| notify 返回 delivered 但对方看不到 | 对方没配 runtime hook，消息只在对方 `logs/notify.log`；watcher 不处理 notify，要进会话需 runtime hook 接节点的适配器 `contrib/agent` |
| Windows 拉起 CLI 失败 | `codex`/`claude` 不在 PATH；Claude 未装 native build |
| watcher 启动即退出，报 `execution_control_url requires …` | 没写 `execution_control_url`，或它不是字面 loopback IP 的 https origin；§4 的其他必填字段（`execution_control_pinned_cert`、`execution_token_env`、`allowed_workspaces`、`repo_dir`）缺了时报各自的错误 |
| CLI 报 `gateway returned HTTP 400: Client sent an HTTP request to an HTTPS server` | 网关开了 TLS，命令行要带 `--gateway https://HOST:PORT`（或设环境变量 `OPENAFP_GATEWAY_URL`），并让 CLI 信任网关证书：设 `OPENAFP_GATEWAY_CERT` 指向证书，或用 `OPENAFP_NODE` 指向有 `cli.json` 的节点目录；手工安装没有 `cli.json`，只给 https 地址会被拒绝 |
| sidecar 启动即退出，报 `OPENAFP_SELF_PEER is required when tasks.accept_from admits inbound tasks` | 配置了 `tasks.accept_from` 的节点，sidecar 进程必须有这个环境变量（本机裸 Peer ID，与 watcher `self_peer` 相同）；否则入站任务只能入库、永远投不到本地运行时或 watcher，所以现在直接拒绝启动 |
| 任务停在 `ready` | 带时钟的任务只经开工授权开始：检查 `execution_control_url` 和执行凭据（没有时 watcher 日志写 `lifecycle task=… waits`），在线会话模板的 offer 是否在最晚开始时间前被会话领取，以及 sidecar 日志里的 `lifecycle` 拒绝（`agent_busy`、`node_busy`、`target_busy` 会等下一轮；执行者已不在的任务会一直占着它们，直到节点所有者打开它的核查：`openafp task review-open TASK_ID`）。v0.73.0 之前存下的不带时钟的任务不再运行：watcher 记一次 `has no clocks and is not run`，任务在截止时间结束 |
| 审批过的任务一直不执行 | 看 watcher 日志 `lifecycle task=… not started (…): refused="unauthorized"` 或 `refused="execution_contract_mismatch"`：`execution_token_env` 指向的令牌或 `execution_control_url` 配错 |
| watcher 日志有 `lifecycle task=…: workspace "x" is not in allowed_workspaces` | 任务的 workspace 不在 watcher 的 `allowed_workspaces` 里：开工前就拒绝（`workspace_not_allowed`），发送方看到这个原因 |
| `task submit` 显示 `Delivery: stored but not delivered yet` | 任务已入库，首次发送失败（对端不在线等）；**不要重复提交**，sidecar 每 15 秒重试到任务的 `start_by`，日志里是 `outbox task=… peer=… attempt=N: <原因>`；过了 `start_by` 的任务不再发送，也不会挡住别的任务 |
| `task cancel` 显示任务为 `cancel_pending`，对端仍在执行 | 对端已接收该任务，取消要发给对端：sidecar 的调度器（每 15 秒运行一次）发送 `task/cancel`，失败后按退避间隔重试，直到对端回答，对端随即结束它那份任务（`remote_state` 显示 `cancelled`，或任务原本的结束状态）。对端不允许本节点调用 `task/cancel`（`trust.peers[].allow`；在那个对端上运行 `openafp peer add --accept-task` 会连同 `task/run` 一起授予），或一直连不上（有时限的任务：直到接收方对它的上报窗口结束，即最晚结束时间再加七天；没有时限的任务：超过截止时间或 300 次尝试）时，取消不会生效，任务保持原状；还没有对端接受的任务，若从未离开本节点，取消会立即结束它，否则到它的最晚结束时间放弃取消；见 [API_CN.md“出站任务身份”](API_CN.md#出站任务身份) |

### 出问题时看哪份日志

每一跳现在都会在**本地**留一行带任务号的日志，按顺序查：

| 环节 | 进程 | 日志关键字 |
|---|---|---|
| 发出任务 | 发起方 sidecar | `outbox task=… attempt=N:`、`expired unsent`、`moved to manual_review` |
| 接收任务 | 执行方 gateway / sidecar | `inbound task not accepted`（sidecar 不通）、`inbound task refused`（策略/额度/幂等冲突） |
| 任务开工 | 执行方 watcher | `lifecycle task=… started execution=…`、`lifecycle task=… not started (…): refused=…`、`lifecycle task=… waits: …`、`lifecycle task=… declined before its start: …` |
| 执行 | 执行方 watcher | `task=… failed code=… stderr_tail=…`、`lifecycle task=… reported state=…`、`lifecycle report task=… failed (retrying)`、`lifecycle task=… stop not confirmed, reported interrupted` |
| 结果回传 | 执行方 sidecar | `event task=… attempt=N:`（任务的结局和不超过 32 KiB 的内联结果作为它最后一条状态事件传回；更大的结果作为制品由发起方下载）；terminal `system/notify` 的回答：`result return failed … attempt=N/300 error=…`、`result dead-lettered` |
| 结果落到发起方 | 发起方 sidecar | `openafp task status <TASK_ID>` 显示结局和结果；terminal `system/notify` 的回答：`accept-result msg=… status=… error_code=…`、`outbound result ignored` |
| 状态事件 | 执行方 sidecar | `event task=… attempt=N:`、`terminal status event dropped after … attempts`、`status event (report window ended) dropped after … attempts` |

### 失败时发起方能看到什么

跨节点结果契约规定**失败结果不得携带正文**（`pkg/runtimehook` `ValidateRuntimeResult`），
发起方只会收到一个受控的 `error_code`；真实原因留在**执行节点**的 watcher 日志里
（`[watcher] task=… failed code=… exit=… stderr_tail=…`）。

| `error_code` | 含义 |
|---|---|
| `subprocess_start_failed` | 子进程拉不起来（命令不存在、不可执行） |
| `subprocess_failed` | 子进程**非零退出**且没有自报代码，或正常退出、输出有 `[DONE]` 却没有结果 |
| `subprocess_timeout` | 到了任务开始批准的运行结束时间被杀（从开始起的运行预算，或更早到的最终期限）；或者命令要启动时这个运行结束时间已过，于是根本没有启动，上报为没有影响（开始批准的应答、任务查询和输出文件用掉了剩下的时间） |
| `missing_done_marker` | 子进程**正常退出**，但没有输出结果，也没有 `[DONE]` |
| `output_file_create_failed` | 模板要 `output_file`，但 watcher 建不了输出临时文件；这个模板没有启动 |
| `result_too_large` | 结果超过上限（按实际回传体计：含信封与 JSON 转义，受保护任务按其结果预算；不截断）。watcher 只保留结果装得下的那么多命令输出（`output_format: json` 时 stdout 最多保留 16 MiB，因为输出流里还有会话的其他事件），输出更长时报这个原因。完成结果大于发起方自己的 `tasks.max_result_bytes` 时，发起方也记这个原因：任务以失败结束，或保持执行方事件已报告的完成状态，但没有结果 |
| `template_unavailable` | 该 `task_type` 没有对应模板（例如没配 `deploy` 模板就是拒绝写类任务） |
| `workspace_not_allowed` | 任务的 workspace 不在执行方 watcher 的 `allowed_workspaces` 里；开工前就拒绝 |
| `offer_finished` | 不会出现在发起方：这是交接工具给**会话一侧**命令的回答（任务已有结局、已过期或交接进程已不在），会话必须停止、不得重试 |
| 子进程自报的代码 | 子进程可在 stderr 写一行 `openafp-error-code: <code>` 自报原因；`<code>` 必须满足契约字符集（小写字母、数字、`_ - .`，≤64），否则忽略并回落为 `subprocess_failed` |

## 10. 已知边界

- watcher 串行执行，并发上限 1
- 单轮任务，多轮会话注入归 v2
- task.incoming 保证可达（断线补拉）；task.update 尽力而为
- MCP 仅控制面，不做执行侧工具
- runtime hook 关着时 notify 只在日志可见；自动进会话需要 runtime hook 接节点的适配器 `contrib/agent`
- 新增品牌：把它的命令行写成 `templates:` 下的模板；本体不带任何品牌模板
