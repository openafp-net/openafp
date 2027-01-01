# A2A 接入说明
> English: [A2A_INTEGRATION.md](A2A_INTEGRATION.md)

> 适用版本：v0.7.0 后续 A2A transport 基线。
> 协议层使用官方 `a2a-go/v2` SDK v2.9.0；互操作测试用官方 Go SDK 检查 JSON-RPC/REST/gRPC 三种传输。

## 1. 概览

A2A 是 OpenAFP 对外暴露的标准 Agent 协议面。默认关闭（`a2a.enabled: false`）；`openafp a2a on` 打开它（§2），也可以手工配置。

- `GET /.well-known/agent-card.json`：公开的 AgentCard 发现端点，不需要鉴权。
- `POST /a2a/`：A2A JSON-RPC 端点，调用前必须带正确的 Bearer token；配置了 IP 白名单时来源 IP 还必须在名单内（两者同时满足，见 §4）。
- `POST /a2a/rest/message:send` 及 `/a2a/rest/*`：A2A HTTP+JSON v1 REST 官方路径，调用前鉴权。
- `a2a.grpc_listen` 配置的 gRPC v1 监听：官方 `a2agrpc/v1` service，只提供 TLS（见 §4.1），调用前使用相同 server.auth 鉴权。
- 网关（在它的 `server.port` 上；`openafp ports` 列出节点的端口）反代到 `tasks.sidecar_port` 指定的 tasks-service loopback
  端口（默认 `127.0.0.1:51899`）；并行隔离实例必须为 gateway 和
  tasks-service 配置同一个独立端口，防止候选误接既有 sidecar。

启用 A2A 后，入站 A2A 消息会落为 OpenAFP 任务，先等本机操作员批准（awaiting_approval；
更早的版本直接放进可执行队列），批准走本机管理面 `POST /v1/tasks/{id}/approve`，任务变成 ready 后由它投递、
进入本地执行链路；A2A 元数据不能批准任务。等待时任务的截止时间取任务策略的 MaxTTL（`tasks.max_ttl_seconds`，默认 24 小时；没有单独的 A2A 等待时长配置项）；
同一条消息重复执行（重试、重启，或任务存下了而 A2A 映射没写上）按任务库里的幂等键沿用原任务，不重新提交、不续期；
同一条消息换了内容按幂等冲突拒绝。客户端为新任务发的消息（不带任务 id）没等到回答（回答丢了，或节点没来得及回答就停了）而再发一次时，会到达它当初开启的那个 A2A 任务及其 OpenAFP 任务（v0.74.3 起）：回答给出那个任务，不重新提交，这条消息也不给它增加任何东西，推送配置也不加。消息 id、它写明的 context id（或者都没写）、tenant 和正文都相同，才算同一条消息，所以在另一个 context 里重用的消息 id 绝不会被当成它。这适用于持久化 A2A 存储（tasks-service 的 cluster mode）下本版本收到的消息。v0.74.3 以前，这样的消息会另开一个 A2A 任务，而任务库按幂等冲突拒绝它的提交（A2A 任务对应的 OpenAFP 任务以消息 id 为键），客户端于是收到错误，在 cluster mode 下干脆收不到回答，也到不了原来的任务。原任务还保留时，消息 id 被另一条消息重用（另一个 context 或另一段正文）仍按这种方式拒绝。节点不接受为任务的消息（任务策略拒绝、没有正文，或它的消息 id 已经开启了另一个任务）会立即得到一个 `rejected` 状态的任务作为回答：状态消息是结局“未被接受”（`refused`：什么都没运行），原因作为详情；同一结局也写在生命周期扩展的元数据里；不建 OpenAFP 任务，同一条消息再发一次按新任务处理。以前在 tasks-service 的 cluster mode 下，这样的消息直到客户端自己超时都收不到回答（SDK 只在 local mode 下把执行的错误交给客户端；v0.74.3 起）。这个版本里一个 A2A 任务就是一个 OpenAFP 任务：已经有 OpenAFP 任务的 A2A 任务（例如仍处于 `working` 的）再收到一条消息（另一个消息 id），会在存下任何东西之前按不支持的操作拒绝（`continuation of an existing task is not supported in this version`）；不建新任务，A2A 任务和它的历史保持原样，仍对应原来的 OpenAFP 任务。（以前会再提交一个 OpenAFP 任务，并把 A2A 任务映射到它。）要委派新的工作，请发一条不带任务 id 的消息。对已有任务的消息（写明了任务 id 的消息），节点不能接受时同样在存下任何东西之前立即拒绝，错误说明原因：没有正文或没有消息 id、或它的消息 id 已经在这个任务上带着别的内容发过的，按 invalid params 拒绝（`<原因>: the message was not taken, and the task it names is unchanged`）；节点当时读不到它的任务的，按 internal error 拒绝，稍后再发即可。A2A 任务的状态和历史保持原样，它的 OpenAFP 任务照常继续。v0.74.3 以前，这样的消息会被存下并执行，执行的错误把 A2A 任务改成 `failed`，而它的 OpenAFP 任务仍在等批准或在运行（在 cluster mode 下客户端直到自己超时都收不到回答），客户端于是可能把这项工作当新任务再发一次，操作员也可能批准它。对已有任务的消息，其执行之后才遇到的错误（请求处理器直接用 SDK 构建，或某次读取恰好在那时失败）也不会让 A2A 任务失败：执行以任务的当前状态和这个原因作答，并继续跟随它的 OpenAFP 任务。跟随过程中读取 OpenAFP 任务失败会再读，读不出的 A2A 映射也绝不当作没有映射（以前后来的消息因此变成第二个 OpenAFP 任务）。`pkg/a2aadapter` 里另有包装官方 A2A 客户端的出站客户端：命令行客户端 `openafp a2a`（§5.2）用它调用某个 OpenAFP 网关的 A2A 接口，默认是本节点自己的网关。网关和 tasks-service 不会主动调用远端 A2A Agent。

## 2. 配置

用命令，在执行任务且已有工作区的节点上（`openafp workspace add`，见它的用法）：

```bash
openafp a2a on [--workspace NAME]
```

`a2a on` 写入 `a2a.enabled: true`、`a2a.public_base_url`（取 `cli.json` 里本节点自己的网关；你手工设在它前面的公开地址会保留）、`a2a.workspace`（取所给的工作区，设过就保留；不带 `--workspace` 时取节点的第一个）和 `a2a.token`：A2A 调用方自己的令牌，由它生成，在节点的 `env/openafp.env` 里存为 `OPENAFP_A2A_TOKEN`（已有的保留）。给客户端的是这个令牌，绝不要给节点的 `OPENAFP_TOKEN`：那个令牌管理整个节点，包括批准任务。v0.95.0 之前就打开 A2A 的节点，再运行一次 `openafp a2a on` 就会有这个令牌：重启之后客户端必须改用它。没有任务子系统、或没有 `server.auth` 及其令牌的节点，在改动任何东西之前就被拒绝。`openafp a2a off` 关闭（A2A 是有人在 `config.yaml` 里手动打开的也一样，只改 `a2a.enabled`）。`--dry-run` 只显示改动、不写入。之后重启节点（`openafp stop`、`openafp start`）。别的 Agent 发来的消息会变成该工作区里的一个任务，等主人批准（`openafp task approvals` 列出，`openafp task approve` 或 `decline` 回复）。启动过一次的节点，任务状态集是在 A2A 关闭时提交的：这时 `a2a on` 先把 A2A 存储加进状态集，用已经打开 A2A 的配置去跑节点自己的 `openafp-maintenance state-set-append-member --member a2a`（见 [OPERATIONS_READINESS_CN.md](OPERATIONS_READINESS_CN.md)），存储加进去之后才写 `config.yaml`。之前先停节点（`openafp stop`）：运行中的 tasks-service 占着这些存储，追加会被拒绝。登记了 admission control 的节点，`a2a on` 改为写出给维护身份跑的命令。手动打开 A2A 同样要做这次追加，否则 tasks-service 会拒绝这个状态集。从旧 schema 迁移来的状态集，追加和启动一样会被拒绝；这样的状态集只来自 v0.84.0 之前的版本。

手工配置时，在 gateway 与 tasks-service 共用的 `config.yaml` 中配置：

```yaml
server:
  auth:
    enabled: true
    token: "replace-with-openafp-token" # 管理节点用，不要给 A2A 客户端

tasks:
  enabled: true
  mode: sidecar
  sidecar_port: 51899
  database_path: "/var/lib/openafp/tasks.db"

a2a:
  enabled: true
  public_base_url: "https://a2a.example.test"
  grpc_listen: "127.0.0.1:51900"
  grpc_public_url: "a2a.example.test:51900"
```

字段含义：

| 字段 | 必填 | 说明 |
|---|---|---|
| `a2a.enabled` | 是 | `true` 时挂载 AgentCard 和 A2A callable transports；`false` 时端点不挂载：没开 `server.auth`，或带了正确令牌时返回 404，开了 `server.auth` 而不带令牌时返回 401（网关的兜底路由也要令牌） |
| `a2a.public_base_url` | `enabled=true` 时必填 | 外部可访问的基础 URL，如 `https://a2a.example.test`；程序会自动去掉尾部 `/`，AgentCard 中 JSON-RPC/REST 地址据此生成 |
| `a2a.grpc_listen` | P3 gRPC 挂载时配置 | tasks-service 的 gRPC v1 监听地址，主机必须写 `127.0.0.1`（如 `127.0.0.1:51900`；`localhost`、`::1` 会被拒绝）；只提供 TLS，证书发布在 `tasks.database_path` 所在目录的 `a2a-grpc.loopback.pem`（§4.1） |
| `a2a.grpc_public_url` | gRPC 对外可达时配置 | AgentCard 中 `GRPC` interface 的地址，gRPC target 不需要 `https://` scheme，如 `a2a.example.test:51900` |
| `a2a.workspace` | 可选 | 入站消息变成任务时所在的工作区（默认 `openafp`）；必须是本节点执行器服务的工作区，否则任务永远不会执行 |
| `a2a.token` | 建议 | A2A 调用方的 Bearer 令牌，至少 32 个字符，不能和节点的其他令牌相同。它只能打开 A2A 端点；设了它，A2A 端点就不再接受别的令牌。没有设时用 `server.auth.token`，节点启动时会警告：拿到那个令牌的人还能查看、批准和取消节点的任务 |
| `server.auth.token` | 必填 | 节点自己的管理令牌，不要给 A2A 客户端 |
| `server.auth.ip_whitelist` | 可选 | 额外限制调用 `/a2a/` 的客户端 IP；不能代替 token |

启用约束：

- `a2a.enabled=true` 时配置校验要求有 `server.auth.token`（A2A 产生的任务用它批准），并拒绝短于 32 个字符或与节点其他令牌相同的 `a2a.token`，否则 gateway/tasks-service 启动失败。以前只配白名单也能通过校验，调用却全部 401。
- `public_base_url` 必须使用 HTTPS：每次调用都带着令牌。
- `a2a.grpc_listen` 与 `a2a.grpc_public_url` 必须成对配置，避免挂载与 AgentCard 声明不一致。
- `a2a.grpc_listen` 的主机必须是 `127.0.0.1`：证书只写这个 IP，且只发布在本机的任务库目录；`localhost`、`::1` 等其它回环写法客户端验不过证书，配置加载时即拒绝。
- 即使路由层被直接构造，A2A 中间件也按 fail-closed 处理：没有凭证或凭证错误时返回 401。

## 3. AgentCard 发现

AgentCard 是公开端点，任何客户端都可以不携带鉴权拉取：

```bash
curl -s https://a2a.example.test/.well-known/agent-card.json
```

关键字段：

- `supportedInterfaces`：按实际挂载输出 JSON-RPC、HTTP+JSON、GRPC。示例地址：
  `https://a2a.example.test/a2a/`、`https://a2a.example.test/a2a/rest/`、
  `a2a.example.test:51900`。
- `securitySchemes.openafp_bearer`：`Bearer` 方案，描述写明令牌向节点主人要。
- `capabilities.extendedAgentCard=true`：官方 `GetExtendedAgentCard` 可用；鉴权后 extended card 会带实际 OpenAFP skill。
- `capabilities.extensions`：OpenAFP 的任务生命周期扩展 `openafp://a2a/extensions/task-lifecycle/v1`，不要求客户端支持（§6.1）。

## 4. A2A 调用鉴权

`POST /a2a/` 请求使用标准 Bearer 头：

```bash
curl -s \
  -H "Authorization: Bearer $OPENAFP_A2A_TOKEN" \
  -H "A2A-Version: 1.0" \
  -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","method":"...","params":{...},"id":1}' \
  https://a2a.example.test/a2a/
```

每个 JSON-RPC 和 REST 请求都必须带 `A2A-Version: 1.0`（A2A 协议 1.0）。服务端基于官方 a2a-go SDK，
请求没带这个头、或者带的是别的版本，都会返回错误 `VERSION_NOT_SUPPORTED`（没带头按 0.3 版本处理）。
官方 SDK 会自己带上这个头；自己手写的客户端要自己加。

行为：

- 无 token、错误 token 返回 401；配置了白名单时，来源 IP 不在名单内也返回 401。
- 正确 Bearer token 且（配置了白名单时）IP 在名单内才放行；也兼容裸 token（`Authorization: secret`），但客户端应使用标准 `Bearer`。
- JSON-RPC、REST/HTTP+JSON、gRPC 都检查 `a2a.token`（没有设时是 `server.auth.token`）和 `server.auth.ip_whitelist`，规则相同：token 必须正确，白名单是附加条件。
- 经网关反代的调用，网关检查令牌和客户端地址，tasks-service 再查一次令牌，地址则经已认证的内部转发这一跳沿用网关的检查（和任务接口一样）。以前它拿网关自己的 `127.0.0.1` 去比白名单，名单里没有 `127.0.0.1` 时每个经网关的调用都被拒绝。直接调用 tasks-service 时仍按它自己看到的来源地址检查。
- `a2a.enabled=false` 时所有 A2A 端点均不注册：没开 `server.auth`，或带了正确令牌时返回 404；开了 `server.auth` 而不带令牌（或令牌不对）时返回 401。

### 4.1 gRPC 监听只提供 TLS

gRPC 调用在每个 RPC 的 metadata 里带 A2A 令牌（`OPENAFP_A2A_TOKEN`）。以前这个监听是明文的：tasks-service 停机期间，本机另一操作系统身份的程序可以先占住端口，收下令牌。现在它与 sidecar、gateway 私有监听用同一机制（`internal/loopbacktls`）：

- 先绑定端口，再在内存里生成本次启动的密钥，把自签证书发布到 `tasks.database_path` 所在目录的 `a2a-grpc.loopback.pem`（该目录他人不可写）。第二个实例误启动时在端口上失败，不会替换正在运行的实例的证书。
- 只提供 TLS 1.3，没有明文模式，也没有明文开关：服务端是 OpenAFP 自己，任何 gRPC 客户端都能用指定的根证书建立 TLS，不存在只能走明文的接收方（与 runtime hook 的 `allow_plaintext` 不同，那是为无法提供 TLS 的外部桥保留的）。
- 客户端每次连接前读取该文件，要求服务端证书与它相同（钉住），或者把它作为**唯一**的根证书并连接 `127.0.0.1`（证书只写这个 IP）。冒名者拿不出对应的私钥，握手失败，令牌不会发出。
- 每次重启换新密钥：客户端应在每次连接时重新读取该文件（或在 tasks-service 重启后重建客户端），不要长期缓存旧证书。

按本文 §2 的配置，证书在 `/var/lib/openafp/a2a-grpc.loopback.pem`。检查握手（应输出 `Verify return code: 0 (ok)`）：

```bash
openssl s_client -connect 127.0.0.1:51900 -alpn h2 \
  -CAfile /var/lib/openafp/a2a-grpc.loopback.pem </dev/null
```

官方 Go SDK 客户端：

```go
creds, err := credentials.NewClientTLSFromFile("/var/lib/openafp/a2a-grpc.loopback.pem", "")
// ...
client, err := a2aclient.NewFromCard(ctx, card,
    a2agrpc.WithGRPCTransport(grpc.WithTransportCredentials(creds)))
```

升级提示：原先用明文连接 `grpc_listen` 的客户端会连接失败，需要改为 TLS 并指向上述证书。

## 5. ReturnImmediately 与轮询语义

OpenAFP 的任务执行是异步链路，因此建议使用 `returnImmediately=true` 的 A2A 轮询模式。

入站（外部 SDK 调 OpenAFP）：

- 使用 `ClientConfig(polling=True)`，或显式设置 `SendMessageRequest.configuration.returnImmediately=true`。
- 首次响应是 `submitted` Task，其中 `metadata.openafp_task_id` 携带 OpenAFP 持久化任务 ID。
- 等待批准和已批准待执行时都是 `submitted`（客户端不会知道节点是否还要批准；不会是 `auth-required`）；开始执行后是
  `working`，然后是终态。执行得太快、两次查看之间就结束的
  任务，也先发一次 `working` 再发终态。等待中被拒绝是 `rejected`，被取消是 `canceled`，过期是 `failed`，都不经过
  `working`。
- 执行已经开始、但结果还没有得到证实的任务（OpenAFP 状态 `outcome_pending`）保持 `working`，状态消息说明原因：
  “正在核实结果”，或“工作已结束，结果正在送达”。它的结果仍可能到来，所以不会先显示成以后可能改变的终态；它最后以
  `completed`、`failed` 或 `canceled` 结束，或者在报告窗口结束仍没有得到证实的结果时以 `failed`（结束原因“需要核查”）结束。
- 人工审核中的任务是 `failed`，结束原因“需要核查”（节点记录的原因如果是公开文字，作为详情附在后面）。以前是
  `input-required`，A2A 把这个状态留给等客户端提供输入的任务；客户端发什么都不能了结一次审核。
- `CancelTask` 立即回答，OpenAFP 任务还可能在运行时，绝不把任务显示成已结束（v0.74.3 起）。能立即结束 OpenAFP 任务的取消
  （任务在等批准，或在等开始）回答 `canceled`，任务的执行把 `canceled` 状态存下并推送一次。需要任务的执行确认的取消（任务在运行）
  会被请求，回答是任务当前的状态 `working`，状态消息是“已请求停止，尚未确认”（请求语言里的结束原因 `outcome_pending_stop`：
  不要重新发送这个任务）；再发一次取消得到同样的回答，任务结束前 `GetTask` 一直显示 `working`。之后任务经由正常的事件路径以
  实际发生的结果结束：执行确认停止后是 `canceled`，工作已经做完的就是它做完的结果，比如 `completed`。节点完全做不到的取消回答
  A2A 错误 `TaskNotCancelable`（JSON-RPC `-32002`），任务的状态不变：交给了另一个节点、对方已经接受的任务，工作已经结束、
  结果正在了结的任务，已经结束的任务（它的 OpenAFP 任务已不再保留时也一样）。取消一个已经 `canceled` 的任务，回答就是这个任务。
  v0.74.3 以前，在 tasks-service 的 cluster mode 下，这样的取消会把 A2A 任务改成 `failed`，而它的 OpenAFP 任务仍在继续（运行中的
  任务要到执行确认停止为止），客户端直到自己超时都收不到回答；被告知 `failed` 的客户端可能把这项工作再发一次，操作员也可能再批准一次。
- 已结束（或结果待定）的任务，状态消息是 OpenAFP 结束原因目录里它的结束原因：标题、下一步、关于是否开始和做了哪些改动的
  已知情况，以及详情。语言按请求的 `Accept-Language` 头，OpenAFP 有那种语言时用它，否则用英文：流式输出和推送的状态按开始
  这次执行的请求，`GetTask` 和 `ListTasks` 按这次请求本身。以前是 `openafp task failed: <原因>` 这样的英文文字。结束原因本身作为数据
  放在任务生命周期扩展的 metadata 里（§6.1）。
- 使用 `GetTask` 按 A2A Task ID 轮询到终态；完成后的 `artifacts` 携带 OpenAFP 任务结果文本。

出站（OpenAFP 调 A2A Agent）——下面是 `pkg/a2aadapter` 出站客户端的行为，`openafp a2a`（§5.2）用的就是它：

- `pkg/a2aadapter.NewFromEndpoints` 在 JSON-RPC 和 HTTP+JSON 传输上包装官方 `a2aclient` factory/client，
  transport-agnostic 方法全量透传（含 `GetTask/ListTasks/CancelTask/SendStreamingMessage/SubscribeToTask/push CRUD/GetExtendedAgentCard`）。
  它没有 gRPC 传输；gRPC 客户端按上文用官方 SDK。
- `openafp a2a send` 发送 `returnImmediately=true`，避免与远端异步执行时长不匹配。
- 返回的首个 Task 可通过 `metadata.openafp_task_id` 关联 OpenAFP 侧任务。
- 需要同步结果时继续用 A2A `GetTask` 轮询，而不是等待单个 HTTP 响应阻塞到任务完成。
- Bearer 令牌只发给为该对端配置的 origin：`WithBearerToken(token, origins...)`，每个写成
  `scheme://host[:port]`（按 scheme、host、port 全部匹配，`http` 与 `https` 不互通）；
  `openafp a2a` 给的是它调用的网关的 origin。AgentCard 由远端自己填写，可以列出任意地址，所以：
  - 客户端只在这些 origin 上的 interface 中选择传输；一个都没有时直接报错；
  - 对其他地址的调用在发送前被拒绝，令牌和消息都不发出（不是去掉令牌后照发）；
  - 带令牌时不跟随 HTTP 重定向（net/http 会把 `Authorization` 带到同主机的其他端口或子域名）；
  - 不配任何 origin 时令牌哪里都不发。

## 5.1 Subscribe 与 push 语义（P6 收口）

- tasks-service 的入站 RequestHandler 使用官方 cluster-mode 装配：持久化 TaskStore 负责 A2A 任务快照，
  事件队列负责流式事件，本地 work queue 承载当前进程的执行请求。
- tasks-service 重启后，启动时为每个尚未终态、而其 OpenAFP 任务还会有新状态的 A2A 任务（等待批准、排队、运行中、结果待定，
  或已结束却没人报告）重新放一个执行到 work queue 上。它从上次存下的状态开始，所以之后的状态各推送、各流式输出一次；
  已存下的终态不会再推送。早先版本存成 `input-required` 的任务（人工审核）会再跟随一次，以 `failed` 和它的结束原因结束。
  新的 A2A 任务在它的 OpenAFP 任务提交之后、SDK 存下第一个快照之前停下的（没有快照能显示它），也会被跟随：A2A 存储
  从提交之前到第一个快照为止保存新任务的消息和 context id，启动时把这条消息作为该任务的第一条消息重新放回去，任务于是
  得到快照（`submitted`，带 `openafp_task_id`），它的状态推送到它的推送配置。不会重新提交；保存的消息若没有提交过
  OpenAFP 任务，就删掉。v0.74.3 之前这样的任务没人跟随，它的 OpenAFP 任务运行时没有任何 A2A 客户端知道；在更早版本里
  这样停下的任务没有保存的消息，仍然如此。这样停下之后客户端再发一次消息，会到达这个任务（§1）。`openafp-maintenance
  a2a-db-check` 像检查任务和事件日志一样，统计并检查保存的消息，以及客户端消息成了哪个任务的记录
  （[OPERATIONS_READINESS_CN.md](OPERATIONS_READINESS_CN.md)）。
- `SubscribeToTask`/`tasks/resubscribe` 不再要求“当前进程仍有 active execution”。对执行在 tasks-service
  重启前已经结束的任务，官方 cluster mode 的 remote subscription 会直接返回持久化终态 Task 快照。
- OpenAFP 内核任务的终态（包括人工审核）和每次结果待定的变化在 A2A 事件流内生成官方 `TaskStatusUpdateEvent`；result 按官方
  `TaskArtifactUpdateEvent` 输出。push 通知继续由官方 SDK 的 `push.Sender.SendPush` 在每个已处理事件上发送，
  OpenAFP 不新增名为 `SendTaskPushNotification` 的私有 wire method。
- push 配置 CRUD 是 A2A 1.0 官方配置面；客户端创建配置后，服务端事件会被发送到配置 URL。
  生产发送器保持官方 SSRF 防护：默认拒绝 loopback/private/link-local/unspecified/multicast。
- 推送失败（错误状态码、超时、被 SSRF 防护拒绝的地址）只记日志、不重试（a2a-go v2.8 没有推送重试）。它不改变 A2A 任务的
  状态，A2A 任务始终跟随 OpenAFP 任务：以前 webhook 一时不可用就会把 A2A 任务判为 failed，而 OpenAFP 任务照常进行。
  下一次状态变化会带着完整状态推送；`GetTask` 和 resubscribe 给出当前状态。
- 任务的终态推送之后（或尝试推送之后），它的推送配置即被删除：配置里可能有客户端的凭据，而该任务不会再有推送。
  启动时也会删除已结束任务留下的推送配置。
- A2A 存储（任务库旁边的 `a2a-tasks.db`）给每个任务单独一份事件日志，订阅只重放它自己的任务。任务的执行正在写入事件时
  开始的订阅，先收到任务的历史，再收到这期间提交的事件，每个只收一次，按提交的顺序；历史读不出来时，订阅以这个错误结束，
  不再一直等着。v0.74.0 之前版本的存储
  （所有任务共用一份事件日志）在第一次启动时转换一次，分步进行，中途停下也不会坏：下次启动接着做完，不丢事件也不重复。
  更早的版本拒绝打开转换后的存储：可能回滚的话，跨过 v0.74.0 升级之前先把 `a2a-tasks.db` 复制到别处；A2A 是用 `openafp a2a on` 打开的还是在 `config.yaml` 里手动打开的都一样。任务服务转换时写一行日志（`converted the A2A store ... to one event log per task: N event(s) of M
  task(s) moved; ...`）。
- 保留期跟着任务库走：一个 A2A 任务的 OpenAFP 任务在任务库里一个都不剩、且它最后一次存储早于 `--before` 时，
  `openafp task purge-terminal` 连同它的快照、事件、映射和推送配置一起删除（响应里的 `removed_a2a_tasks`；先加
  `--dry-run` 可以看到同样的清理会删几个，`a2a_tasks`，超过一次运行能删的数量时也会说明：一次运行最多删 `--limit` 个
  A2A 任务）。之后
  `GetTask` 返回任务不存在；在那之前，OpenAFP 任务已经不在的任务显示存下的快照。仍有执行在写事件的任务留到它结束。

## 5.2 命令行客户端

`openafp a2a` 是 OpenAFP 网关 A2A 接口的客户端，默认连本节点的网关（节点的 `bin/openafp` 自己找到网关、证书和令牌）：

```bash
openafp a2a card                                  # 公开的 AgentCard
openafp a2a send "总结一下昨天的日志"               # 发一条消息，打印提交后的 Task
openafp a2a get <任务 ID>                         # 任务的状态和结果（A2A 的 id 或 openafp_task_id 都行）
```

`send` 支持 `--stdin`、`--context-id`、`--message-id`；每个命令都支持 `--gateway URL` 和 `--timeout SEC`。调用发往所指网关的 `/a2a/`，而不是 AgentCard 里列的地址。令牌取环境变量 `OPENAFP_A2A_TOKEN`，没有就取节点自己的 A2A 令牌（没有 A2A 令牌的节点用它的 `OPENAFP_TOKEN`），节点的令牌只发给节点自己的网关（设了 `OPENAFP_GATEWAY_CERT` 时，网关可能不是本节点的，就不读节点的令牌：请设 `OPENAFP_A2A_TOKEN`）。提交后的任务带 `openafp_task_id`（§6）：用 `openafp task approve <openafp_task_id>` 批准后，`openafp a2a get` 能看到它在执行和最终结果。

## 6. `openafp_task_id` metadata 约定

`openafp_task_id` 是字符串类型，值来自 OpenAFP 持久化任务 ID。它出现在：

- 入站首个 `Task` 的 `metadata`
- A2A `TaskStatusUpdateEvent` 的 `metadata`
- 状态更新消息的 `metadata`

客户端拿到该值后，可以用于 OpenAFP `/v1/tasks` API 查询任务详情，也可作为跨系统追踪关联字段。

### 6.1 任务生命周期扩展

AgentCard 在 `capabilities.extensions` 里声明一个 OpenAFP 扩展：

```json
{"uri": "openafp://a2a/extensions/task-lifecycle/v1", "required": false, "description": "OpenAFP task lifecycle: ..."}
```

它是只带数据的扩展，从不要求客户端支持：不认识它的客户端照常读标准状态和状态消息。这个 URI 是 OpenAFP 自己
`openafp://` 命名空间里的标识，不是要去访问的地址；有不兼容的改动时换新版本号。每个 A2A `Task`
（首个 Task，以及 `GetTask` / `ListTasks` 的结果）和报告 OpenAFP 任务状态的 `TaskStatusUpdateEvent` 的 `metadata` 里，在这个 URI 下带有：

| 字段 | 含义 |
|---|---|
| `ending` | 任务怎样结束，或者为什么还没结束（结果待定）；任务等待或运行时没有。字段：`reason_code`（OpenAFP 结束原因目录里的稳定代码，如 `completed`、`failed`、`not_started_by_deadline`、`cancelled`、`manual_review`、`outcome_pending_work`、`outcome_pending_delivery`）、`started`（`true`、`false` 或 `"unknown"`：要判断是不是 `false`，不要按真假判断）、`effects`（`none`、`none_proven`、`some`、`unknown`）、`retryable`（建议作为新任务重新发送；只有从没开始过的任务才会是 true）、`result_available`、`detail`（公开文字，最多 1 KiB） |
| `start_by` | 任务最晚可以开始的时间（RFC 3339，UTC） |
| `run_budget_seconds` | 执行从开始算起最多可以运行多久；只有一个期限的任务没有这一项 |
| `final_deadline` | 过了这个时间结果就没用了；只有一个期限的任务（这个版本里 A2A 提交的任务都是）就是那个期限，它同时也是 `start_by` |
| `min_run_seconds` | 任务设了最短运行时间时，开始执行至少需要剩下的时间 |

等待中的任务只带时间、不带结束原因：这个扩展从不透露节点是否还要批准它。

## 7. 验证检查

部署后可检查：

```bash
# AgentCard 公开可拉
curl -sf https://a2a.example.test/.well-known/agent-card.json > /dev/null

# /a2a/ 无凭证必须 401
curl -s -o /dev/null -w "%{http_code}\n" \
  -X POST https://a2a.example.test/a2a/ -d '{}'

# /a2a/ 正确 Bearer 必须非 401（JSON-RPC 错误仍属于协议响应）
curl -s -o /dev/null -w "%{http_code}\n" \
  -H "Authorization: Bearer $OPENAFP_A2A_TOKEN" \
  -X POST https://a2a.example.test/a2a/ -d '{}'

# REST 无凭证必须 401；带 Bearer 的非协议 body 应到达官方 handler 并返回 400
curl -s -o /dev/null -w "%{http_code}\n" \
  -X POST https://a2a.example.test/a2a/rest/message:send -d '{}'
curl -s -o /dev/null -w "%{http_code}\n" \
  -H "Authorization: Bearer $OPENAFP_A2A_TOKEN" \
  -X POST https://a2a.example.test/a2a/rest/message:send -d '{}'

# a2a.enabled=false 时 A2A 端点均 404（开了 server.auth 时要带令牌，不带是 401）
curl -s -o /dev/null -w "%{http_code}\n" -H "Authorization: Bearer $OPENAFP_TOKEN" https://a2a.example.test/a2a/
curl -s -o /dev/null -w "%{http_code}\n" -H "Authorization: Bearer $OPENAFP_TOKEN" https://a2a.example.test/.well-known/agent-card.json
curl -s -o /dev/null -w "%{http_code}\n" -H "Authorization: Bearer $OPENAFP_TOKEN" https://a2a.example.test/a2a/rest/
```

注意：`curl -d '{}'` 不是合法 A2A 请求，这里只验证 HTTP 鉴权/挂载状态；真实互操作请使用官方 SDK。
