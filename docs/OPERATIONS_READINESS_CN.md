# 运行拓扑、离线预检与只读诊断
> English: [OPERATIONS_READINESS.md](OPERATIONS_READINESS.md)

本页对应当前源码，不等于任意旧 release 已包含新命令。新安装与历史库升级分开：历史库升级先停写，一致备份全状态集、配置和旧产物；不可把新版库直接交给旧版二进制，也不可搬动 committed manifest 的成员路径。

## 1. 三个角色，不是一个 gateway

| 角色 | 职责 | 启动条件 |
|---|---|---|
| gateway | 网络、认证、任务反代 | 配置及监听安全校验通过；与 sidecar 私有合同一致 |
| tasks-service | 任务数据库、结果队列、执行方开工许可 | 同一绝对配置路径，私有令牌、固定身份、状态集校验通过 |
| watcher 执行器 | 领取并执行任务、提交结果 | 通知走 runtime hook，任务一律用 `tasks.executor: watcher`；不要让两个消费者执行同一条任务 |

task-only + watcher 使用 `notifications.runtime_hook.enabled: false`，并不需要品牌适配器。要把通知送进在线会话时，runtime hook 以 http 方式指向节点的适配器 `contrib/agent`（openafp-agent；`https://` 加 `pinned_cert`，钉住适配器每次启动时发布的证书，见 `docs/RUNTIME_HOOKS.md`），任务仍用 `executor: watcher`，经 openafp-handoff 交给会话；见 `contrib/agent/README.md`。`openafp init` 会写好本页的初始化、凭据和配置，`openafp status --check` 端到端检查节点。

## 2. 初始化、预检与启动

所有占位符由节点所有者填写；配置、证书、私钥、DB、spool 均使用固定绝对路径。以下过程不自动新增任何信任。

1. 获取同一版本的 gateway、tasks-service、CLI 及所选执行器。Windows 使用对应 `.exe`。
2. 首次安装若没有身份，先用 `tasks.enabled: false`、runtime hook 关闭的初始化配置启动 gateway，保留固定 `network.priv_key_path`。通过 `openafp self --gateway <配置中的网关URL> --json` 读取身份，正常停止该初始化进程。已有节点保留原私钥和身份，不重复初始化。联网初始化会使用配置/默认引导节点，不是隔离测试；需要隔离时设 `network.disable_default_peers: true` 并只配置私有节点（在别的电脑上时要有自架许可，见 [relay-config-manual_CN.md](relay-config-manual_CN.md)）。
3. 在正式配置中启用 `tasks.enabled: true`、`tasks.mode: sidecar`，设置 `tasks.sidecar_port` 以及任务和投递数据库绝对路径。入站 `trust`、任务 `accept_from`、出站 `outbound_delegation` 分别由本机所有者明确配置；不继承为全权限。
4. 在各服务的受保护环境来源注入凭据，不能只设置 result token：

| 环境项 | gateway | tasks-service | watcher |
|---|---|---|---|
| `OPENAFP_INTERNAL_TOKEN` | 相同私有合同令牌 | 相同私有合同令牌 | 不需要用于请求 |
| `OPENAFP_RUNTIME_RESULT_TOKEN` | 相同结果令牌 | 相同结果令牌 | 写入受保护 watcher 配置的 `result_token` |
| `OPENAFP_RUNTIME_EXECUTION_TOKEN` | 按启动校验提供 | 执行授权令牌 | `execution_token_env` 指向本项 |
| `OPENAFP_SELF_PEER` | 可保留本机身份 | 初始化所得裸 Peer ID；配置了 `tasks.accept_from` 时必填，缺失则拒绝启动 | watcher 配置 `self_peer` 与之相同 |

management token 在 `server.auth.token` 中；watcher 的 `token` 与之对应。四种令牌必须互不相同。不要把节点令牌写入全局 `/etc/environment`，不要依赖它们被传入品牌 CLI 子进程；CLI 自身登录态另行提供。

5. 在目标操作系统运行离线预检：

```text
openafp config-check /absolute/path/config.yaml --full
```

显式纯接收节点使用 `--full --allow-no-outbound`。不带 `--full` 仍只做 YAML 与出站授权门禁，保留部署脚本原语义。`--full` 复用 runtime hook、tasks、operational、outbound、builtin、listener、A2A、MCP 的实际配置校验器，并像网关启动时一样校验脚本能力（`capabilities`）的输入输出 schema；失败只列配置段，不回显值。它**不**验证环境令牌、证书文件内容、数据库、脚本可执行性、模型登录、端口占用或外部节点。成功不是运行 READY。

6. 启动 sidecar，再启动 gateway，配置路径必须相同。sidecar 首次启动时准备完整的现行格式任务状态集，包括恢复中断的现行格式准备；旧数据库 schema 自动升级已退役；已提交的状态集还记着从旧存储的迁移时会被拒绝。durable runtime hook 的 gateway 只校验已提交的状态集，状态集尚未准备或停在 `prepared` 时拒绝启动：

```text
tasks-service --config /absolute/path/config.yaml
openafp-gateway --config /absolute/path/config.yaml
```

命令各运行于独立服务/终端；它们是长驻进程，不是顺序执行后自行返回的脚本。Linux 用两个 systemd 单元并各自配置 `EnvironmentFile`、固定 `WorkingDirectory`、服务账号和绝对 `ExecStart`；环境文件仅管理员/对应服务账号可读。Windows 用服务管理器或计划任务分别配置两进程的绝对程序、参数、工作目录和账号私有环境，不把凭据写入公共启动命令或机器级环境。安装脚本只安装产物，不代表已配置这些服务。

**含密钥的文件只允许服务账号读取。** `config.yaml`（`server.auth.token`、`a2a.token`、`mcp.clients[].token`）、`watcher.yaml`（`token`、`result_token`）、环境文件、`network.priv_key_path` 指向的节点私钥和 TLS 私钥都属于此类。节点自己会收紧节点私钥、任务/投递/A2A 数据库及其状态集备份（Windows 上设为仅当前用户、SYSTEM、Administrators 可访问的受保护 DACL，其他系统为 0600；已有私钥在加载时收紧并记日志），但**不会改动运维管理的配置文件**。唯一的例外是节点文件夹：编辑器或工具把里面的 `config.yaml`、`cli.json`、`agent/config.json` 或 `env/openafp.env` 整个换掉后，只要不可能是别人写的，`openafp start` 和 `openafp init --repair` 会把它重新设为只有自己可读。Windows 上创建文件时的 `0600` 不起作用，文件会继承目录权限，放在普通代码目录里的配置等于对本机所有用户可读，需手动收紧：

```text
chmod 600 config.yaml watcher.yaml                      # Linux / macOS
icacls config.yaml /inheritance:r /grant:r "${env:USERNAME}:F" "*S-1-5-18:F" "*S-1-5-32-544:F"   # Windows PowerShell
icacls config.yaml /inheritance:r /grant:r "%USERNAME%:F" "*S-1-5-18:F" "*S-1-5-32-544:F"        # Windows 命令提示符
```

对 `watcher.yaml` 同样执行。`*S-1-5-18` 是 SYSTEM，`*S-1-5-32-544` 是 Administrators 组；用安全标识符而不用名字，因为其他语言的 Windows 会翻译这些名字。`%USERNAME%` 只是命令提示符的写法，PowerShell 会原样交给 `icacls`。

7. 检查 `/health` 与 sidecar `/readyz`，后者变为 200 后启动 watcher。其 `execution_control_url` 指向本机 sidecar，`gateway_url` 指向 gateway。所选 CLI 的独立登录和 workspace 权限也要就绪；`/readyz` 不探测外部 watcher、品牌模型或全网连通性。

## 3. TLS 不靠跳过校验

示例自签证书（只覆盖 localhost/loopback，公网域名须另加 SAN）：

```text
openssl req -x509 -newkey rsa:2048 -nodes -keyout localhost.key -out localhost.crt -days 365 -subj "/CN=localhost" -addext "subjectAltName=DNS:localhost,IP:127.0.0.1,IP:::1"
```

生成的无口令私钥必须放在受保护目录。配置 `server.cert_file/key_file` 为绝对路径。CLI 的 `OPENAFP_GATEWAY_CERT`（`openafp init` 建的节点由 `<node>/cli.json` 给出）、watcher 的 `tls_cert_file`、适配器的 `gateway_cert` 指向信任证书；curl 使用 `--cacert /absolute/path/localhost.crt`，不使用 `-k`。监听非 loopback 时必须满足当前 TLS 与 auth 启动校验。

**本机私有通道不用 `server.cert_file`：** `server.cert_file/key_file` 只用于公共 API（`server.port`）的 HTTPS。sidecar（`tasks.sidecar_port`）和 gateway 私有监听（`tasks.gateway_private_port`，默认 51898）各自在每次启动时于内存中生成密钥，把证书 `tasks-service.loopback.pem`、`gateway.loopback.pem` 发布到 `tasks.database_path` 所在目录（他人不可写）。gateway、sidecar、watcher（`execution_control_pinned_cert`）和节点自己的检查每建一个连接都重新读取并要求对端证书与它逐字节相同，不需要配置 SAN、链或期限，也不需要轮换：进程重启即换新密钥。旧证书留在目录里无害。人工探测用 `curl --cacert <该文件>`。可选的 A2A gRPC 监听（`a2a.grpc_listen`）同样只提供 TLS，证书为同目录下的 `a2a-grpc.loopback.pem`，外部 gRPC 客户端钉住它或把它作为唯一根证书（见 `docs/A2A_INTEGRATION.md`）。

Go 私有回环客户端不跟随 HTTP 重定向，不使用环境代理转发私有请求。公共 API 证书轮换只涉及公共 API 的客户端（CLI 信任的 `OPENAFP_GATEWAY_CERT` 或节点 `cli.json` 里登记的证书、watcher 的 `tls_cert_file`、适配器），与私有通道无关。CLI 不读 `SSL_CERT_FILE`。

## 4. liveness 与 readiness

`PORT` 和 `SIDECAR_PORT` 是节点的 `server.port` 和 `tasks.sidecar_port`：`openafp ports` 会列出（`openafp init` 随机挑选）。Windows 上 `openafp init` 建的节点经只有主人能用的命名管道连到 sidecar，不用端口，所以那两条 sidecar 探测在那里不适用；用 `openafp status` 检查。

```text
curl --fail --cacert /absolute/path/localhost.crt https://127.0.0.1:$PORT/health
curl --fail --cacert /absolute/path/tasks-service.loopback.pem https://127.0.0.1:$SIDECAR_PORT/health
curl --fail --cacert /absolute/path/tasks-service.loopback.pem https://127.0.0.1:$SIDECAR_PORT/readyz
```

sidecar 只提供 TLS：每次启动在内存里生成密钥，把证书 `tasks-service.loopback.pem` 发布到 `tasks.database_path` 所在目录，用它校验，不要用 `-k`。gateway 的私有监听（`tasks.gateway_private_port`，默认 51898）同样发布 `gateway.loopback.pem`，只给 sidecar 用，不需要人工探测。

端口随配置调整。`/health=200` 只证明进程存活。sidecar `/readyz` 的 GET/HEAD 返回 200 或 503，公开正文仅 `{"ready":true|false}`。只有真实 loopback 来源且带正确 `X-Internal-Token` 才返回 `reason`、`check_age_ms` 和范围；转发头无效，未返回路径、身份列表或凭据。

该接口只读取已有后台循环的最近状态，不打开 DB、不探测网关、不触发深查。启动尚未检查、检查超过 10 秒未更新、状态集失败、合同不兼容、执行对账或 workers 启动失败均非 READY。现有任务路由的私有合同保护保持不变。READY 不承诺跨节点任务、外部执行器和未来所有请求都成功。

`/readyz` 是 sidecar 端点，不在 gateway 任务代理清单中。不得直接加入会自动注入 `X-Internal-Token` 的代理，否则外部匿名请求可能被转换为具有诊断权限的 loopback 请求。gateway 自身目前仍只有 liveness，不能把 sidecar READY 称作全网 READY。

## 5. 离线任务库诊断，不自动修库

两个投递库别弄混：`tasks.delivery_db_path` 是 tasks-service 的任务投递库，`notifications.runtime_hook.durable.database_path` 是网关的 runtime hook 消息队列。两个都是 bbolt 文件（不是 SQLite，`sqlite3` 打开会说 not a database），由不同进程各开一个。`openafp init` 新建的节点把它们叫 `task-delivery.db` 和 `runtime-delivery.db`；从手工部署接管的节点可能两个都叫 `runtime-delivery.db`、只是目录不同，这是两个独立的库，不是配置和实际不符。

在停写窗口或一致副本上，使用 manifest 中的预期状态集身份：

```text
openafp-maintenance task-db-check --db /absolute/path/tasks.db --state-set-id <expected-state-set-id>
```

只读打开现有文件，不建库、不迁移、不写回；锁定约 1 秒后明确失败，不无限等待正在运行的 sidecar。任务记录校验错误包含 `member=tasks bucket=tasks record=...`，键值转义并限长，正文/结果不作为诊断输出。其它结构错误不一定有单条任务 ID。

此命令只检查当前 schema 的任务库及其状态集身份，不替代 delivery、gateway delivery、manifest 和跨成员一致性检查；旧库会拒绝，不自动升级。失败仍 fail-closed，不跳过坏记录、不解除 workers 暂停、不执行恢复或回滚。完整恢复方案需另行明确。

A2A 库的业务记录用单独的只读命令：

```text
openafp-maintenance a2a-db-check --db /absolute/path/a2a-tasks.db --state-set-id <expected-state-set-id>
```

同样只读打开、锁定约 1 秒后失败，检查状态集身份后逐条读取任务记录和事件日志（v0.74.0 起是每个任务各自的日志；从旧的统一日志转换尚未完成时两种格式都读，每个事件只算一次），v0.74.3 起还读提交记录（新 A2A 任务的消息，保存到它的第一个快照为止）和客户端消息成了哪个 A2A 任务的记录，报告当前版本拒绝的记录：解码失败的，消息 role 不是 user/agent 的（早期版本会原样存下任意 role），没有消息的提交记录，以及没有任务或键不是摘要的客户端消息记录。只输出条数和记录 id（最多各 20 个；客户端消息记录给出键的十六进制或任务 id），不输出内容；有这类记录时以非零退出，报告没能完整写出时（比如磁盘满了）不论库里有什么也以非零退出。它不修复，也不隔离：改写 role 只能猜。A2A 默认关闭，没开过 A2A 的节点不需要运行。

完整状态集使用另一个只读命令：

```text
openafp-maintenance state-set-check --config /absolute/path/config.yaml --state-set-id <expected-state-set-id>
```

配置文件及其中 tasks/delivery 数据库路径必须显式为绝对路径，独立 gateway delivery 路径也须与 manifest 相符。命令解析 YAML，并套用任务服务所用的 runtime hook 和任务默认值（省略 `notifications.runtime_hook.mode` 即 `durable`，省略 `durable.database_path` 即默认队列），`--state-set-id` 和 `--new-set` 都一样；默认队列路径取运行这条命令的用户的，所以要以运行身份执行。它不补任务库和投递库的路径（必须显式写出），也不初始化或迁移。检查 committed manifest、精确成员清单、不可变备份摘要、所有成员当前 schema/状态集身份、task/delivery 记录及受保护执行关联；A2A 只检查 schema/状态集元数据，不宣称检查所有 A2A 业务记录。正常运行后的 live 文件无需继续等于迁移时 TargetDigest。

必须使用已停写的完整集合；不要把各数据库分别随手复制称为一致副本，也不要搬动已绑定路径后跳过 inventory 校验。该命令逐成员短暂只读打开，锁竞争约一秒后失败并指明成员，要求先停止 gateway/tasks-service 写入；不停止服务、不重试占锁、不修改库。检查本身持有短暂读锁，不能承诺与同时启动写入者完全无竞争。其通过只是一项离线观测，不是多个运行中数据库的原子快照，也不是启动、resume、修库、回滚或解除 fail-closed 的授权。结构失败仅报告成员和类别，不打印任务正文、结果、令牌或原始配置值；需要任务记录键定位时使用前述单库命令。

sidecar 首次启动之前、还没有清单时，用 `--new-set` 代替 `--state-set-id` 运行同一个命令，可以知道那次启动会做什么：

```text
openafp-maintenance state-set-check --config /absolute/path/config.yaml --new-set
```

它列出启动时要创建的存储，以及会先备份、再原样绑定的现有存储（并给出保留的运行时投递条数）；或者按启动时会给出的原因拒绝。它什么也不写。没开任务、用 durable runtime hook 运行过的节点，唯一存在的存储是网关队列：只要它从未属于别的状态集，启动时就会把它连同里面的消息一起纳入新的状态集。其他“有的存储在、有的不在”的组合一律拒绝（把缺失的路径指向节点在用的文件，或者把现有文件移开；网关队列也在其中时，只移开任务数据库，队列和其中的消息都保留）。请先停止 gateway：命令以只读方式打开现有存储，存储被锁住时会失败。

第一次启动中途被杀，会留下 `<tasks.database_path>.state-set.json.new-set.json`，记着它建了哪些存储。下一次启动只删这些（之后没改过、也没被别的程序打开的），然后重新开始；这个检查把它们算作启动要创建的存储。记录里的存储如果之后改过或正被打开，启动会点名拒绝，原样不动。被杀的启动做的备份副本，下一次启动也会删掉。

状态集已经提交、但还没有 gateway delivery 成员的节点，要开 durable runtime hook，先在停服时把网关队列登记进状态集：

```text
openafp-maintenance state-set-append-member --config /absolute/path/config.yaml --operation-id <uuid> --reason <说明>
```

配置登记了 admission 时另加 `--admission-dir`、`--admission-generation`、`--guard-dir`、`--guard-generation`（与 `state-set-relocate` 相同）；中断后用同一 operation-id 重跑可续完。未登记 admission 的节点，停下节点后 `openafp a2a on` 会自己追加 A2A 存储，已登记的节点继续使用独立维护身份流程。旧 schema 迁移集合会被追加拒绝，和启动一样；`state-set-retire-rollback` 在 0.83.x 之后已移除（见[维护控制](MAINTENANCE_CONTROLS_CN.md)）。

状态集提交时没开 A2A 的节点，要打开 A2A，同样用 `--member a2a` 追加：A2A 存储（任务库旁边的 `a2a-tasks.db`）加入状态集，否则 sidecar 会因为清单里有 A2A 成员而 manifest 里没有而拒绝这个状态集。之后手工追加时将 `a2a.enabled` 设为 `true`；未登记 admission 的节点，`openafp a2a on` 两件事都做：先加进存储，再写配置（追加失败时什么都不写，并打印命令）。A2A 已列入 manifest 时无需再次追加；不管 A2A 开不开，它都一直是成员。
