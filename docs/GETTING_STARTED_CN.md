# OpenAFP 新用户配置指南
> English: [GETTING_STARTED.md](GETTING_STARTED.md)

本指南帮助你在一台新机器上启动 OpenAFP、取得 PeerID、加入可信节点，并验证 P2P 连接。

## 1. 准备

- 使用 OpenAFP 发布版（[QUICKSTART](QUICKSTART_CN.md) 的安装命令会下载它）。
- 普通节点需要能出站访问互联网；若希望其他节点主动连接自己，还需要为 P2P 端口配置防火墙和 NAT 转发。
- 不要把 `config.yaml`、`libp2p-priv-key` 或任何私钥提交到仓库、聊天记录或公开网盘。

**安装好的节点。** 安装命令（[QUICKSTART](QUICKSTART_CN.md)）用 `openafp init` 建立节点、启动并检查它；之后用 `openafp start`、
`openafp stop`、`openafp status [--check]` 管理。`openafp init` 会在 16384-49151 之间随机挑选节点自己的端口，两个节点不会撞车；
`openafp ports` 列出它们（`openafp ports auto` 重新挑选）。下面的命令把网关 HTTP API 的端口写成 `<网关端口>`（shell 里写 `$PORT`），
即该列表里的 `server.port`。51888（HTTP API）和 51890（P2P）只作为手写配置的默认值出现，本指南其余部分讲的就是手写配置。

**手动启动的网关**（用你自己的配置）：启动命令如下。`--config` 指定的文件必须已经存在：网关从不创建它，文件不存在时直接退出并说明原因；只有不带 `--config` 启动时，才会在当前目录生成默认的 `config.yaml`（可从发布包里的 `config.example.yaml` 复制一份再改）。

```bash
openafp-gateway --config ./config.yaml
```

`--config` 的相对路径会在启动时按网关进程的工作目录解析。启动日志中的
`Configuration watcher started for ...` 会显示实际监视的绝对路径，可用来确认网关读取的是预期文件。

## 2. 私钥与 PeerID

第一次启动时，OpenAFP 会自动生成 Ed25519 节点私钥。默认路径是工作目录中的 `./libp2p-priv-key`；也可以用 `network.priv_key_path` 指定其他路径。

私钥决定节点身份：保留同一私钥，PeerID 就保持不变；删除或替换私钥会生成新的 PeerID，需要让协作节点更新白名单。

网关启动后查看本机身份：

```bash
openafp self
```

CLI 默认连接节点 `cli.json` 里的网关（`openafp init` 写入，https），没有时为
`http://127.0.0.1:51888`。网关启用了 `server.auth` 时，节点自己的 `<节点>/bin/openafp`（或设了
`OPENAFP_NODE=<节点>` 的 `openafp`）自己从节点的私有文件 `<节点>/env/openafp.env` 读令牌，只发给
`cli.json` 指定的本节点网关；别处运行的 CLI 要设 `OPENAFP_TOKEN` 或 `OPENAFP_TOKEN_FILE`（设了就以它为准）。
CLI 不会打印令牌，也不会把令牌经明文 HTTP 发送（开发用的明文回环网关可以对单次调用加 `--insecure-http`）。
不带令牌请求网关得到 401 `Unauthorized - missing token`，令牌不对是 `Unauthorized - invalid token or IP`。没有 CLI 时可用
`curl --cacert <节点>/tls/gateway-trust.pem -H "Authorization: Bearer $OPENAFP_TOKEN" https://127.0.0.1:<网关端口>/v1/inspect/self`
进行等价诊断（用节点证书，不要 `-k`）。

把输出中的 PeerID 发送给需要与你协作的节点管理员；只分享 PeerID 和公开监听地址，绝不分享私钥文件。

## 3. 最小配置

下面是普通 NAT/家庭网络节点的推荐起点。空的 `bootstrap_peers` 会自动使用 OpenAFP 内置引导节点，因此通常无需手填；`announce_addrs` 对普通 NAT 节点保持为空。

```yaml
server:
  host: "127.0.0.1"
  port: 51888

network:
  mode: auto
  priv_key_path: "./libp2p-priv-key"
  listen_addrs:
    - /ip4/0.0.0.0/tcp/51890
    - /ip4/0.0.0.0/udp/51890/quic-v1
  announce_addrs: []
  bootstrap_peers: []
  enable_mdns: true
  relay:
    enabled: true
    hop: false

trust:
  default: deny
  peers: []

outbound_delegation:
  default: deny
  allow: []
```

字段说明：

| 配置 | 作用 | 新用户建议 |
|---|---|---|
| `server.host` / `server.port` | 本机 HTTP API 监听地址和端口 | 主机保持 `127.0.0.1`，除非确实需要对外提供 HTTP API；不写或留空就是 `127.0.0.1`。端口不写即 51888；`openafp init` 建的节点有自己的端口（`openafp ports`）。 |
| `network.listen_addrs` | libp2p TCP 与 UDP/QUIC 监听地址 | 同时保留 TCP 和 UDP；缺少 UDP 会影响 QUIC、relay 和 DCUtR。 |
| `network.port` | 默认监听地址（TCP 与 UDP/QUIC，IPv4 与 IPv6）用的 libp2p 端口 | 不写即 51890；`openafp init` 建的节点有自己的端口（`openafp ports`）。同一台机器上的第二个节点要有自己的端口：在这里设置，并且不写 `listen_addrs`，因为 `listen_addrs` 列表会取代默认地址，连同这个端口（这种情况 `openafp config-check ./config.yaml --full` 和网关日志会给出警告）。 |
| `network.announce_addrs` | 向网络宣告的公网地址 | NAT 普通节点留空；公网中继节点必须填写真实公网地址。云服务器公网 IP 由平台转发（网卡上没有）且端口能从外面连进来时也要填，否则只公布内网地址、别人一般要经中继找到它（见 `relay-config-manual_CN.md`）。 |
| `network.bootstrap_peers` | 初始引导节点 | 留空，用 DNS 发布的默认名单（`relay-config-manual_CN.md`）；`openafp init` 装出的节点把它和 `relay.addrs` 留空。只有自己另建的网络、有自架许可时才自己写（`relay-config-manual_CN.md`）。 |
| `network.disable_default_peers` | 不使用内置默认节点 | 默认 `false`。设为 `true` 后，`bootstrap_peers` 和 `relay.addrs` 为空时不再回落到内置引导/中继节点；节点只连局域网 mDNS 和自架许可写明的、配置里的服务器。用于要 P2P、但不能连公共基础设施的隔离网络。 |
| `network.relay` | relay 客户端或 hop 服务端配置 | 普通节点使用 `enabled: true`、`hop: false`。 |
| `trust` | P2P 调用授权白名单 | 默认拒绝，再逐个添加可信 PeerID。 |
| `outbound_delegation` | 本节点可以发什么、发给谁 | 默认拒绝；`openafp peer add NAME p2p://<peer id> --allow-send CAP` 添加一条精确授权。`allow: []` 表示只收不发，`openafp config-check` 要加 `--allow-no-outbound` 才通过（第 4 节）。 |

> `agent.local.enabled` 已移除。低风险内置能力默认注册；`system/exec`、
> `system/shell`、`pull.file` 只有在 `builtin_capabilities` 中配置了明确的命令或绝对
> 路径边界后才注册。远程节点还必须通过接收方的 `trust.peers[].allow`，两层缺一不可。

### 可选：声明带 Schema 的脚本能力

脚本能力可以直接写入 `config.yaml`。`input_schema` 和 `output_schema` 可省略，因此旧配置保持兼容；需要让调用方发现参数和返回值结构时，可使用 JSON Schema Draft 2020-12：

```yaml
capabilities:
  - name: my/hello
    script: scripts/hello.sh
    timeout: 30
    input_schema:
      $schema: https://json-schema.org/draft/2020-12/schema
      type: object
      properties:
        name: {type: string}
      additionalProperties: false
    output_schema:
      $schema: https://json-schema.org/draft/2020-12/schema
      type: object
      properties:
        output: {type: string}
      additionalProperties: false
```

每份 Schema 编码后最多 65,536 字节，只允许同一文档内的片段 `$ref`，不允许 URL 或文件等外部 `$ref`。配置监视器校验失败时会保留上一版有效能力。完整约束见 [能力清单](CAPABILITIES_CN.md#脚本能力)。

## 4. 配置可信节点

双方协作时，需要交换 PeerID，并在**接收方**的配置里授权调用方。例如，允许一个可信节点调用主机名和通知能力：

```yaml
trust:
  default: deny
  peers:
    - peer: "12D3KooWReplaceWithPeerID"
      allow:
        - system/hostname
        - system/notify
```

`allow: ["*"]` 表示该 Peer 可以调用本节点除 `system/exec`、`system/shell`、`pull.file` 以外的所有已注册能力（这三项要在 `allow` 里逐项写出），只应授予完全可信的节点。配置文件修改并保存后，网关的配置监视器会在约 0.5 秒防抖后自动更新 trust 规则，无需重启；直接保存和常见编辑器的原子替换保存方式均受支持。若配置无效，日志会报告解析错误并继续使用上一份有效规则。

入站 `trust`、入站任务 `tasks.accept_from`、出站 `outbound_delegation` 和本地高风险
能力边界互不继承。每个节点负责人按该节点用途决定精确授权；`openafp init` 会写入
`outbound_delegation.default: deny`，`openafp config-check` 检查结果。主动发送节点还必须有精确出站 grant（`openafp peer add NAME p2p://<peer id> --allow-send CAP[,CAP]` 会写；团队的规则由 `openafp team create` 和 `team join` 写）；明确的
纯接收节点保持 `allow: []`，`openafp config-check <节点>/config.yaml --allow-no-outbound` 只让这一次检查通过
（这个参数什么也不记录，每次检查都要带上）。没有 `outbound_delegation` 段、或 default 不是 `deny` 的配置，带不带都通不过。

### 配置热加载边界

配置监视器只承诺热加载已经接入运行组件的字段。其他字段会保留在配置文件中，并在日志中明确提示重启；运行态配置不会假报为新值。

| 配置部分 | 修改后的行为 |
|---|---|
| `trust` | 自动生效（约 0.5 秒防抖），无需重启。MCP 数据面：新会话按新信任建立；已打开的会话（最长 10 分钟）工具清单不变，但每次调用都按新信任检查 |
| `circuit_breaker` | 立即生效，并用于之后才发现或注册的节点 |
| `load_balance` | 立即生效 |
| `observability.tracing`、`observability.audit_log` | 立即生效 |
| `capabilities` | 校验通过后原子热加载，并同步能力发现 |
| `server`、`network`、`database` | 需要重启 |
| `outbound_delegation` | 需要重启：网关和任务服务各自在启动时读取，两个都要重启（只重启网关的话，发任务会被拒，报 `outbound delegation denied`） |
| `tasks`（包括 `accept_from`） | 重启任务服务和网关 |
| `observability.metrics` | 需要重启 |
| 顶层静态 `agents` | 需要重启；不执行不完整的增量添加 |
| `agent_registry` | 需要重启。Agent 本身的增删改（`openafp agent add`、`grant`、`disable`、`remove`）无需重启即生效 |

例如修改 relay 地址或 `network.relay.min_reserve` 后会看到：

```text
[config] Hot-reloadable settings applied; restart required for: network
```

保存的文件如果网关拿它启动不了，就整份不应用，不管问题在哪一节：热加载会对文件做启动时做的那些检查（任务令牌来自环境变量，
是唯一的例外）。日志这时写 `Config not reloaded, the gateway would not start with it: <原因>; the gateway keeps running with the
previous configuration, but its next start would fail on this file`。改好文件再保存；`openafp config-check <文件> --full`
可以再看一次问题。

## 5. HTTP 与 P2P 的安全模型

- 本机回环地址（`127.0.0.1`、`::1`）调用 `/afp`：没开 `server.auth` 时可直接使用 JSON-RPC；开了 `server.auth`（`openafp init` 装的节点都开着）时，要带网关令牌（`Authorization: Bearer $OPENAFP_TOKEN`）才算本节点自己，不带时按未签名调用方处理，`invoke`、`register` 被拒绝（`-32099`）。
- 远程 HTTP 写操作（如 `invoke`、`register`）必须携带由节点私钥生成的签名；OpenAFP 节点和 SDK 会自动处理签名，不能用普通 `curl` 伪造。
- P2P 调用会按接收方 `trust.peers` 和 `allow` 校验。最简单的协作方式是双方互相加入白名单。
- 对端之间的 P2P 调用不用 HTTP token，对方按你的 PeerID 和 `trust.peers` 授权；不要把 PeerID 当作秘密或 token。启用 `server.auth` 时，本机调用自己的网关（包括发往 P2P 节点的 `invoke`）和 HTTP 管理接口都要带网关令牌。

本机验收示例：

```bash
openafp capabilities
openafp invoke system/hostname
```

调用指定 P2P 节点时，仍然请求**自己的** localhost 网关；将对方的 PeerID 填入
`agent_id`。不要把请求直接发到对方的公网 HTTP 地址：

```bash
openafp capabilities --to p2p://<对方PeerID>
openafp invoke system/hostname --to p2p://<对方PeerID>
```

本机网关会将该请求路由到 P2P 网络。对方必须已发现且可连接，并在其
`trust.peers` 中授权你的 PeerID 和 `system/hostname` 能力；否则调用会被拒绝。

## 6. 防火墙与端口

| 端口 | 协议 | 何时开放 | 用途 |
|---|---|---|---|
| P2P 端口（`network.port`） | TCP | 需要接受 libp2p 连接时 | libp2p TCP 传输。 |
| P2P 端口（`network.port`） | UDP | 建议与 TCP 一并开放 | QUIC、relay 和 DCUtR。 |
| 网关端口（`server.port`） | TCP | 仅在确有对外 HTTP API 需求时 | 网关 HTTP API；普通节点保持仅本机访问。 |

端口是节点自己的：用 `openafp ports` 查看（手写配置默认 51890 和 51888）。如果机器位于路由器/NAT 后，需要在路由器将 P2P 端口的 TCP 和 UDP 转发给该机器，才能提高直连成功率。即使没有端口映射，启用 relay 后仍可通过中继连接。

同一台机器上的每个节点都有自己的 P2P 端口；一条路由器转发只对应一个节点的端口。

## 7. 公网中继节点

有固定公网 IP 的机器，自架许可里写明它的节点时，可以作为 relay hop（[relay-config-manual_CN.md](relay-config-manual_CN.md)）。与普通节点的关键区别是：

```yaml
network:
  listen_addrs:
    - /ip4/0.0.0.0/tcp/51890
    - /ip4/0.0.0.0/udp/51890/quic-v1
  announce_addrs:
    - /ip4/<公网 IPv4>/tcp/51890
    - /ip4/<公网 IPv4>/udp/51890/quic-v1
  relay:
    enabled: true
    hop: true
```

公网 relay 必须同时配置真实的 `announce_addrs`、TCP 和 UDP 监听，并开放相应端口。完整 relay 模板与排错步骤见 [中继配置说明](relay-config-manual_CN.md)。

## 8. 启动后验证

依次检查身份、连接和中继状态（先把 `PORT` 设成节点的网关端口，即 `openafp ports` 里的 `server.port`）：

```bash
openafp self
openafp peers
openafp relays
openafp dht
openafp capabilities
curl --cacert ~/.openafp/tls/gateway-trust.pem https://127.0.0.1:$PORT/health
```

需要绕过 CLI 排查 HTTP 原始响应时，可直接使用：

```bash
curl -s --cacert ~/.openafp/tls/gateway-trust.pem -H "Authorization: Bearer $OPENAFP_TOKEN" https://127.0.0.1:$PORT/v1/inspect/self
curl -s --cacert ~/.openafp/tls/gateway-trust.pem -X POST https://127.0.0.1:$PORT/afp \
  -H "Authorization: Bearer $OPENAFP_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","method":"invoke","params":{"capability":"system/hostname"},"id":1}'
```

常见判断：

- `self` 能显示 PeerID 和地址：节点身份已正常加载。
- `peers` 出现可信节点：已建立 P2P 连接。
- `relays` 的 `Reservations held: N` 大于 0：NAT 节点已在中继上预约，获得 relay 可达性。`Connected relays` 里的 `status:active` 只表示直接连着中继且支持中继协议，不是预约。
- `/health` 返回 `status: ok`：HTTP 网关正常运行；`p2p` 是 P2P 节点的状态（`starting`、`up`）。返回 `status: degraded` 且 `p2p` 为 `failed: …` 时，P2P 节点没有启动：网关只提供本机接口、连不到任何对端，要看网关日志并重启网关（这时 `openafp status` 会把网关显示为未就绪）。

## 9. 常见问题

**PeerID 变了**：检查 `network.priv_key_path` 是否改变，或私钥文件是否被删除。恢复原私钥后 PeerID 才会恢复。

**网关起不来，报 "node key file … holds no usable private key"**：消息里点名的私钥文件是空的或不完整，多半是旧版本首次启动生成私钥时被中断（现在私钥要么完整写下，要么根本不写；在不支持硬链接的文件系统上，例如 FAT32、exFAT、VirtualBox 共享文件夹，私钥直接写在原处并刷盘，只有首次写入时崩溃才可能写不完整）。这个节点从没用这个私钥运行过的话，删掉文件再启动，会生成新私钥和新的 PeerID；否则从备份恢复私钥，PeerID 才能保持不变。

**节点在线但调用被拒绝**：让接收方确认你的 PeerID 位于其 `trust.peers` 中，并且 `allow` 包含目标能力。

**只能 relay，无法直连**：确认双方都在自己的 P2P 端口上监听 UDP，防火墙与路由器允许 UDP，且公网 relay 的 `announce_addrs` 为真实公网地址。Windows 上先看 Windows 防火墙是不是按程序路径拦截了网关（原因和要以管理员身份运行的命令见[网络排错记录](NETWORKING_PITFALLS_CN.md)第 3 节）。日志里打洞失败写着 `dial refused because of black hole` 时，是 libp2p 自己拒绝拨号、包没发出去，修好防火墙或换了网络后重启网关即可（第 4 节）。

**定向 P2P 调用显示 agent not found**：先检查 `GET /v1/inspect/peers`、DHT 和能力注册；健康检查在线不等于该节点已被本地发现或已注册能力。

进一步参考：[能力清单](CAPABILITIES_CN.md)、[API 文档](API_CN.md)、[中继配置说明](relay-config-manual_CN.md) 和 [网络排错记录](NETWORKING_PITFALLS_CN.md)。
