# OpenAFP Relay 配置说明书
> English: [relay-config-manual.md](relay-config-manual.md)

## 概述

OpenAFP 使用 libp2p circuit relay v2 实现 NAT 穿透。节点分为两种角色：

- **中继服务端（Hop）**：有公网 IP，为 NAT 后节点提供中继服务
- **中继客户端（Client）**：NAT 后节点，通过 relay 与其它节点通信

DCUtR（Direct Connection Upgrade through Relay）协议在 relay 连接基础上打洞，建立节点间直连。

**自己运行中继，或者自己另建一个网络，需要 OpenAFP 项目签发的自架许可。** 它是一个文件 `self-host-license.json`，放在那个
网络里每个节点的 `config.yaml` 旁边，写明你的服务器的 Peer ID。没有它，`relay.hop: true` 不起作用，`bootstrap_peers` 和
`relay.addrs` 里其他服务器的地址也不起作用：节点启动时在日志里说明，并用下面的默认名单（设了 `disable_default_peers: true` 就一个也不用，只找得到局域网里的节点）。普通节点不需要许可；在一台电脑上试用、
所有节点都只监听 loopback、也不公布别的地址时也不需要。要许可请写信到 openafp@gmail.com。

---

## 默认开机节点和中继由 DNS 发布（2026-10-13 起）

2026-11-02 起记录放在 openafp.si 域名下（之前是 openafp.net）。

`bootstrap_peers`、`relay.addrs` 留空的节点用默认名单。所有节点统一这样配：`openafp init` 把这两项写成空、`relay.min_reserve` 写成 0，手写的名单会把节点固定在那些地址上；只有自己另建的网络里的节点（`disable_default_peers: true`，有自架许可）保留自己的名单。各节点自己定的只有角色（`relay.hop`）和公网地址（`announce_addrs`）。默认名单发布在 DNS 里，用的是 libp2p 官方的 dnsaddr（IPFS 的公共开机名单就是这样发布的）：

| 名字 | 查的 TXT 记录 | 内容 |
|------|---------------|------|
| `/dnsaddr/bootstrap.openafp.si` | `_dnsaddr.bootstrap.openafp.si` | 开机节点 |
| `/dnsaddr/bridge.openafp.si` | `_dnsaddr.bridge.openafp.si` | 桥梁中继：各地区都能直连 |
| `/dnsaddr/relay.openafp.si` | `_dnsaddr.relay.openafp.si` | 区域中继：只服务一个地区 |

每条 TXT 记录一个地址，写成 `dnsaddr=<multiaddr>/p2p/<Peer ID>`，例如 `dnsaddr=/ip4/<relay IP>/tcp/51890/p2p/<peer ID>`；同一节点的 TCP、QUIC 各写一条。不带 `/p2p/<Peer ID>` 的条目被丢弃；条目本身也可以是 `/dnsaddr/<另一个名字>`（最多嵌套 3 层）。

记录分两层发布，这里用示例名字：每台中继的地址只放在它自己的名字下，三个用途名只放指向它的短记录。

| TXT 记录 | 内容 |
|----------|------|
| `_dnsaddr.relay-1.openafp.si` | 一台中继：TCP、QUIC、WebSocket 各一条，都用 IP 写（WebSocket 那条是 `/ip4/<中继 IPv4>/tcp/51891/ws/p2p/<Peer ID>`，给经 HTTP 代理出网的节点） |
| `_dnsaddr.relay-2.openafp.si` | 另一台中继：同样三条，用 IP 写 |
| `_dnsaddr.bootstrap.openafp.si` | `dnsaddr=/dnsaddr/relay-1.openafp.si` 和 `dnsaddr=/dnsaddr/relay-2.openafp.si` |
| `_dnsaddr.bridge.openafp.si` | `dnsaddr=/dnsaddr/relay-1.openafp.si` 和 `dnsaddr=/dnsaddr/relay-2.openafp.si` |
| `_dnsaddr.relay.openafp.si` | 目前没有记录：现在没有区域中继 |

这样分层是因为一个名字下的回复超过约 400 字节时，114.114.114.114 和 119.29.29.29 会丢掉其中一条：以前 bootstrap 下 4 条完整地址共 422 字节，这两个解析器只给 3 条（缺哪条不固定），而 libp2p 官方那组 4 条短记录（365 字节）给全。分层后每个回复都在这个大小以下：一个中继自己那组三条 IP 记录约 380 字节，三个用途名字下只放短指针。

**加一台中继 = 部署这台机器（下面的 hop 模板）+ 给它建一组自己的记录 `_dnsaddr.<它的名字>`（TCP、QUIC 各一条）+ 在对应用途名下加一条 `dnsaddr=/dnsaddr/<它的名字>.openafp.si`**，不改代码、不发版本。先建它自己的那组、查得到之后再加用途名下的那条；删中继就反过来删。

节点怎么用这些名单：
- 开机时不等 DNS：先用上次查到的名单（配置文件旁的 `network-defaults.json`，私有文件），没有就用本版本内置的种子（两台中继，作桥梁和开机节点；按 IP，TCP、QUIC、WebSocket 各一套；不内置区域中继），马上开始连接；DNS 在后台查，查到后替换名单、写缓存，并补连新出现的开机节点；之后每小时（±10%）再查一次。一次刷新总时限 30 秒；每个名字的嵌套查询最多 32 次，三个名字合计最多 96 次（不共用一份额度，免得一个名字的记录把另外两个挤掉）。
- 结果只在开机节点和桥梁各至少有一条时才采用；区域名单可以为空（记录不存在也行）。查不到时继续用手上的名单，同一段失败只记一行日志。
- 每个客户端最多预约 N 个中继：N = `relay.min_reserve`（默认 0 = 4）。候选 = 桥梁（多于 N 时随机取 N 个），不足 N 时用区域中继随机补；客户端在连得上、并且中继接受预约的候选上预约。所以只要有桥梁连得上、接受预约，并且在名额内，客户端就会挂上桥梁；桥梁多于 N 时挂哪几个是随机的。不保证两个客户端挂同一个桥梁，也不需要：桥梁各地区都能直连。
- DNS 增删只影响之后补给的候选：名额没满时新加的桥梁会被预约上；名额满了不会多挂；从 DNS 删掉的中继，已有预约照常续约，直到续约失败或断开，不会被主动撤掉。
- 谁管 openafp.si 这个域，谁就决定节点用哪些开机节点和中继：这影响能不能连通、中继能看到哪些元数据（谁和谁、何时、多少），不授予任何权限——中继转发的流仍是端到端加密的，每次调用照样由 `trust` 和 `outbound_delegation` 决定。把记录同时换成别的地址和 Peer ID，节点就会去用那个节点，所以域名账号要当作基础设施凭据保管。
- 两项分开判断：写了的那一项用配置，留空的那一项用默认名单（例如只写了 `bootstrap_peers` 的节点，中继候选仍来自默认名单）；两项都写了的节点不查 DNS，日志里也没有 `[defaults]` 行。`disable_default_peers: true` 关掉全部默认。这只用于隔离网络和特殊情况：`openafp init` 建的节点两项都是留空的。

在节点上看：
- 日志 `[defaults]`：用的是缓存、内置种子还是 DNS；`default peers from DNS: 2 bootstrap, 1 bridge, 1 regional` 里的数字是节点数，不是记录条数。具体地址看配置文件旁的 `network-defaults.json`。
- 日志 `[relay]`：每次预约请求和续约的结果、预约结束、当前持有几个预约（`holding N reservation(s) now`）、电路地址经哪些中继（只在别人不能直接连到本节点时才对外广播）。libp2p 不报告预约在哪个中继上。
- `openafp relays`：`Reservations held: N` 是 autorelay 当前持有的预约个数；`status:active` 只表示直接连着且支持中继协议，`relayed` 表示只经别的中继连着（当不了本节点的中继），addr 是实际连接的地址；`advertised:yes` 表示本节点对外广播了经这个中继的电路地址（只有持有预约、有公网地址的中继才会广播，而且只在别的节点直连不到本节点时才广播：别人能直连的节点持有预约时也显示 `advertised:no`，`GET /v1/inspect/relays` 的 `reserved` 才说明有没有预约）。中继重启后有没有拿到新预约，最终要用经它的电路拨号来确认。

---

## 中继服务端（Hop）配置

### 完整配置模板

```yaml
network:
    # 监听地址：必须同时监听 TCP 和 UDP QUIC
    listen_addrs:
        - /ip4/0.0.0.0/tcp/51890
        - /ip4/0.0.0.0/udp/51890/quic-v1

    # 对外宣告地址：必须显式配置公网 IP（⚠️ 关键！）
    announce_addrs:
        - /ip4/<你的公网IPv4>/tcp/51890
        - /ip4/<你的公网IPv4>/udp/51890/quic-v1

    # 中继配置
    relay:
        enabled: true
        hop: true                    # 开启中继服务
        addrs: []                    # 留空：用 DNS 发布的默认名单（名单里的自己会被跳过）

    # 开机节点：留空，用 DNS 发布的默认名单
    bootstrap_peers: []
```

部署好后，在 DNS 里给它加 TXT 记录（见上面"默认开机节点和中继由 DNS 发布"）：各地区都能直连的加到 `bridge.openafp.si`，只服务一个地区的加到 `relay.openafp.si`，也作开机节点的再加到 `bootstrap.openafp.si`。

### 必须配置项说明

| 配置项 | 说明 | 不配的后果 |
|--------|------|-----------|
| `listen_addrs` 含 UDP | 监听 UDP QUIC 端口 | relay 只能走 TCP，DCUtR 缺 UDP 端点 |
| **`announce_addrs` 配公网 IP** | 告诉代码你的公网地址 | **circuit relay 地址不生成，全网无法通过你中继** |
| `relay.enabled: true` 加 `relay.hop: true` | 开启中继服务（两项都要显式写上；配置文件里省略 `relay.enabled` 就是 `false`，只有网关自己生成的默认配置和 `config.example.yaml` 写了 `true`；`enabled` 为 `false` 时 `hop: true` 不起作用，中继客户端也不运行） | 无法为其他节点提供中继 |

### ⚠️ 关键区分

```
relay.addrs      →  AutoRelay 客户端用：本节点走哪些 relay 出站
announce_addrs   →  Hop 服务端用：本节点对外宣告的公网地址
```

**两者不可混淆。** hop 节点的 `relay.addrs` 留空即可；如果手写了名单，名单里的自己会被跳过（2026-10-13 起；以前会白拨自己）。

### 中继服务怎么启动

`relay.enabled: true` 且 `relay.hop: true` 的节点在网关启动、libp2p host 建好后立即开启一套中继服务（`relay.New`），一直运行到节点关闭，不看 AutoNAT 的可达性判定；云主机的公网 IP 由平台转发、网卡上只有内网地址时也一样。代码里不再使用 libp2p 的托管服务 `EnableRelayService`：它只在节点被判为公网可达时另起一个中继实例并接管入口，已有预约随之失效，判回非公网时还会把入口整个撤掉。注意：这样一来中继节点不再导出 `libp2p_relaysvc_*` 指标，指标消失不代表中继没在工作，验证中继要用只知道电路地址的拨号。

### 中继怎么停

网关收到 SIGINT/SIGTERM 后按顺序停机：先停运行时投递队列（最多等 4 秒），再关闭 P2P 节点（最多等 5 秒）。关闭会给每个连着的客户端发关闭报文，收到的客户端立即放弃旧预约；中继起来后 autorelay 查静态中继列表至少间隔 30 秒，重新连接并预约成功时约半分钟到一两分钟恢复。这是正常条件下的目标，不是上限：拒绝了预约的中继，一两分钟后会再问一次。不关闭就退出时，被新进程马上连回的客户端可能短时间内以为没断；约半分钟内它会发现，然后自己重新预约。重启的中继先经另一台中继的电路连上客户端时，客户端很快也会直连它；libp2p 不在同时经电路连着的中继上预约，所以客户端在那条经转接的连接 10 秒没有任何流后关掉它，autorelay 下一次找候选时（约一分钟内）就预约（v0.90.0 起；以前要等那条电路到中继的时长上限，按下面的设置是一小时）。
- 所有系统上都用 `openafp stop` 停节点：它请每个 launcher 停下并等待；launcher 把停止转给网关（SIGTERM，Windows 上是网关监听的一个命名停止事件），所以上面的关闭流程会执行。`openafp stop --force` 不等它就结束程序，效果等同崩溃。手动启动的网关用 Ctrl-C 或 `kill -TERM <pid>`；不要用 `kill -9`。关闭控制台、注销、关机只给很短的清理机会，不保证关完。
- 中继崩溃、被强杀、断电，或关闭报文丢失、关闭超时时，客户端约半分钟内发现，然后自己重新预约。

### 中继转发的上限（`relay.limits`）

中继给每条经它转发的连接、每个客户端都设了上限。libp2p 的默认值是：一条转发连接最多 2 分钟、每个方向最多 128 KiB；中继最多容纳 128 个预约，每个 IP 地址 8 个、每个 ASN 32 个；每个节点同时最多 16 条电路。能互相直连的节点只是短暂借用中继（之后打洞接手），默认值对它们够用。只能经中继到达的节点（例如跑在托管虚拟机里、只能经 HTTP 代理出网的 Agent）永远拿不到直连，所有通信都受这些上限约束：长一点的往来或大一点的结果会被中途掐断，同一个代理地址后面的许多这类节点还要分这个地址的 8 个预约。

```yaml
network:
    relay:
        enabled: true
        hop: true
        limits:                              # 每项都可省略；0 或不写 = libp2p 默认值
            circuit_duration_seconds: 3600   # 每条转发连接；默认 120
            circuit_data_bytes: 67108864     # 每个方向（64 MiB）；默认 131072
            max_reservations_per_ip: 64      # 默认 8
            # max_reservations: 128          # 总数；默认 128
            # max_reservations_per_asn: 32   # 默认 32
            # max_circuits: 16               # 每个节点的电路数；默认 16
```

- 用有限的值。不设上限的电路不再被标为"受限"，DHT 等流量就会改走中继，占它的带宽。
- 预约租期（1 小时）不可配置（见"中继怎么停"）。
- 连接数：节点的连接超过 `network.max_connections`（0 = 128）时，会关闭价值最低的连接，直到剩下上限的六分之五（128 个里留 106 个）。在中继节点上，持有预约的节点受保护，不会这样被关掉；所以把 `max_reservations` 调到接近或超过 `max_connections` 时，要一起调高 `max_connections`。到 `max_connections` 的两倍或更多，节点才拒绝新连接，所以会先关闭空闲的（v0.97.2 以前，1 GiB 内存的中继大约到 64 条就拒绝新连进来的）。
- 网关启动时会在日志里写出实际生效的值（`[relay] Circuit v2 relay hop service started: …`）。它们属于 `network` 配置，改完要重启网关。负数会被拒绝（`openafp config-check --full` 和启动时都查）。
- 另外，libp2p 的资源管理器对同一个 IPv4 地址最多接受 8 条并发连接，目前不可配置，同一个代理地址后面的节点共用这 8 条。

### 用量记录

网关带着节点目录运行的中继（hop）会记录它转送的每个节点用了多少，用来规划容量；不限制任何人。按当天（UTC）向中继要过预约或转送连线的节点（Peer ID）记：
收发字节数（按数据流计数；在中继上，这种对端的流量几乎都是转送的），以及它要求的预约数和转送连线数（`reservations`、`circuits`，
被拒绝的也算）；整个中继另记转送的收发字节总数（hop 和 stop 两个协议），以及只是连上来的对端的字节数（`other_bytes_*`）。不记地址，不记内容。字节数按每 10 分钟一次的取样计入，
所以午夜（UTC）前一刻的流量可能算进第二天。一天最多列 20,000 个节点，超出的用量加进当天总数（`unlisted_*`）。文件是
`<node>/usage/relay-<YYYY-MM-DD>.json`：每 10 分钟和网关停止时把计到的加进文件，所以正常停止的重启（即使和旧进程重叠）不丢数据，崩溃最多丢最后 10 分钟；每天的文件都永久保留（2026-12-21 以前保留 14 天；磁盘需要时自己删旧的）。
每过完一天半小时后，
`<node>/usage/relay-summary.jsonl` 加一行不含任何 ID 的汇总（当天的总量，各节点的中位数、第 90 百分位和最大值，以及每个节点 14 天
合计的同样数字），一直保留；这 14 天里有哪天的文件在但读不出来，这一行最多等一天，之后不算那天写入，并写明是哪天（`unread_days`）。在中继上用 `openafp usage --kind relay [--days N] [--json]` 查看（`--days` 能往回看到最早的文件）。文件夹建不起来时，中继照常运行、不记录，并记一行日志
`[relay] usage records are off: …`；之后写入失败时记 `[relay] usage records: …`，没写进去的留到下一次。

### HTTP 代理后面的节点用 WebSocket

只能经 HTTP 代理出网的节点（UDP 被禁、裸 TCP 被拦截，一些托管 Agent 的虚拟机就是这样）仍然能连上中继：经代理的 CONNECT 隧道走 WebSocket。两边都不用改代码。

- **中继这边**：在一个单独的端口上监听并公布 WebSocket 地址，例如 `listen_addrs` 里加 `/ip4/0.0.0.0/tcp/51891/ws`、`announce_addrs` 里加 `/ip4/<公网 IPv4>/tcp/51891/ws`，并在本机防火墙和云安全组里放开这个 TCP 端口。不要放在 TCP 端口（51890）上：两个监听不能共用一个端口，而且拨号方只要知道同一个 IP 和端口上有普通 TCP 地址，就会丢掉 WebSocket 地址。原来 `listen_addrs` 为空（用默认值）的，要把默认地址一起写上：非空的列表会取代默认值。
- **节点这边**：网关的环境里 `HTTP_PROXY` 和 `HTTPS_PROXY` 两个都要设（普通 `ws` 拨号用的是 `HTTP_PROXY`）。中继的 WebSocket 地址用 IP 写，例如 `/ip4/<中继 IPv4>/tcp/51891/ws/p2p/<中继 Peer ID>`。普通 `ws` 拨号会先在本地把域名解析成 IP，再让代理 CONNECT 到这个 IP；有些托管虚拟机的 DNS 返回的是代理接不通的占位地址。
- **怎么确认隧道真通**：代理可能对任何 CONNECT 都回 `200`，连关闭的端口、占位地址也一样，只有远端真的回了东西才算数。libp2p 的 TCP 监听会先开口：`curl -sv --max-time 10 -p -x "$HTTPS_PROXY" telnet://<中继 IPv4>:51890 </dev/null | od -c` 能看到 `/multistream/1.0.0`，就说明隧道接到了中继。WebSocket 监听不先开口；`curl -sv --max-time 10 -p -x "$HTTPS_PROXY" http://<中继 IPv4>:51891/` 收到中继的 HTTP 回应（`404 page not found`），就说明隧道接到了。
- 普通 `ws` 就够了：里面的 libp2p 连接本身端到端加密（TLS 1.3，密钥交换是混合后量子的；对方是 v0.93.0 或更早的节点时用 Noise），中继只转发。TLS（`wss`）需要中继上有证书，目前还不支持。
- 这类节点只能经中继到达，所以要调高中继的上限（见上一节）。引导和中继名单留空（所有节点统一从 DNS 取）；把 WebSocket 地址以 `/ip4/` 的写法发布到中继的 dnsaddr 记录里，默认的桥接中继已经这样发布。DNS 答不了 dnsaddr 查询的节点会退回本发布版内置的列表，里面也有默认桥接中继的 WebSocket 地址；用自己的中继时（要有自架许可），设 `network.disable_default_peers: true` 并把它的地址写进两个名单。见[托管 Agent](HOSTED_AGENTS_CN.md)。

---

## 中继客户端（Client）配置

### 完整配置模板

```yaml
network:
    # 监听地址：NAT 节点同样需要 TCP + UDP（默认端口 51890；openafp init 建的节点有自己的端口，
    # openafp ports 里的 network.port）
    listen_addrs:
        - /ip4/0.0.0.0/tcp/51890
        - /ip4/0.0.0.0/udp/51890/quic-v1

    # 在 NAT 后面、外面连不进来的客户端留空；
    # 云服务器公网 IP 由平台转发（网卡上没有）且端口能从外面连进来时，填公网地址，见下方说明
    announce_addrs: []

    # 中继配置
    relay:
        enabled: true
        hop: false                   # 不提供中继服务
        addrs: []                    # 留空：用 DNS 发布的默认名单（桥梁 + 区域）
        min_reserve: 0               # 0 = 最多 4 个：桥梁优先，不足用区域中继补

    bootstrap_peers: []              # 留空：用 DNS 发布的默认名单
```

### 额外说明

- 客户端配置最简单：监听 UDP，中继和开机名单留空用默认名单（`openafp init` 建的节点就是留空的，不要手写；要换中继改 DNS 记录）
- 在 NAT 后面的客户端 `announce_addrs` 留空，代码会自动通过 AutoRelay 获取 circuit 地址
- 云服务器的公网 IP 由平台转发、网卡上只有内网地址时，留空就只会公布内网地址，别的节点一般要经中继找到它（除非对方另有它的公网地址，例如写在 bootstrap 里）。如果端口能从外面连进来，在 `announce_addrs` 填公网地址：TCP 和 UDP 要分别确认，只确认了 TCP 就只填 `/ip4/<公网IP>/tcp/51890`，确认了 UDP 再加 `/ip4/<公网IP>/udp/51890/quic-v1`。能直连它的节点就不必绕中继；电路预约照常保留（客户端固定按私网可达性处理），直连不通的节点仍走中继。
- `ForceReachabilityPrivate` + `AutoNATv2` + `HolePunching` 由代码默认启用

---

## DCUtR 打洞生效条件

打洞只需要两个 Peer 和它们之间的一个中继，不要求另外有多少个 Peer 在线。

1. 两个 Peer 经中继相连：被拨打的一方在某个 relay hop 节点上持有预约，且该 hop 节点正确配置了
   `announce_addrs`（公网 IP），这样它才拿得到可用的中继地址。
2. 每个 Peer 都知道自己至少一个公网地址：直接监听的地址、`announce_addrs` 或 NAT 端口映射给出的地址，
   或者别的 Peer 通过 Identify 观测到的地址（它自己连中继的那条连接就足以被观测到）。没有公网地址的
   Peer 会拒绝或放弃打洞。
3. 两个 Peer 在这些地址里有共同的传输：TCP（双方同时拨号，即 simultaneous open）或基于 UDP 的 QUIC，
   两者都可以；默认 `listen_addrs` 同时监听两种，每次尝试可用的地址组合更多。
4. 双方的 NAT 放行打出来的连接：新连接沿用它连中继时的同一个外部端口。对称型 NAT（每个目的地换一个
   外部端口）、部分运营商级 NAT，以及丢弃主动来包的防火墙通常会让打洞失败，连接就留在中继上。

没有哪种配置能保证所有 NAT 组合都打得通；留在中继上的连接照样可用。

---

## 常见错误对照表

| 现象 | 根因 | 修复 |
|------|------|------|
| 客户端拿不到 relay 地址 | hop 节点 `announce_addrs` 为空，或客户端没有预约 | 配 hop 节点的公网 IP；按下面“验证”查 `Relay reservation confirmed` |
| debug 日志出现 `rejecting hole punch request, as we don't have any public addresses`、`aborting hole punch initiation as we have no public address` 或 `didn't receive any public addresses in CONNECT` | 有一方还不知道自己的公网地址 | 等它连上中继（中继会观测到它的地址）；有公网 IP 或端口转发的节点配置 `announce_addrs` |
| `holepunchConnect` 只列出 TCP 地址 | 只观测到或只公布了 TCP 地址 | 不算错误：TCP 打洞靠 simultaneous open。想同时提供 QUIC，两端都保留 `/udp/<P2P 端口>/quic-v1` 监听地址，并在防火墙放行 UDP |
| 打洞反复超时 | NAT 不保持外部端口（对称型 NAT）、防火墙丢包，或双方提供的地址没有共同传输 | 对比双方提供的地址列表；有共同传输时，限制就在 NAT 或防火墙，连接会留在中继上 |

---

## 验证

```bash
# 1. 确认中继预约成功
grep "Relay reservation confirmed" logs/gateway-*.log

# 2. 确认 circuit 地址已生成（hop 节点）
grep "p2p-circuit" logs/gateway-*.log

# 第 3、4 步在前台手动启动一个网关（GETTING_STARTED_CN.md 的“手动启动的网关”）。
# 已安装节点的机器上，先停节点（openafp stop），免得两个网关用同一把密钥和同样的端口，做完再启动它（openafp start）。

# 3. 查看 DCUtR 尝试哪些地址
GOLOG_LOG_LEVEL="p2p-holepunch=debug" ./openafp-gateway --debug 2>&1 | grep holepunchConnect
# addrs=[...] 列出对方的公网地址：TCP（/tcp/<端口>）、QUIC（/udp/<端口>/quic-v1）或两者都有，都可以
# 完全没有 holepunchConnect 行：按上表查“public address”相关的日志

# 4. 确认打洞成功
GOLOG_LOG_LEVEL="p2p-holepunch=debug" ./openafp-gateway --debug 2>&1 | grep "hole punch successful"
```

---

## 版本

本页描述当前版本。
