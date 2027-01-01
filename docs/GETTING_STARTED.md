# OpenAFP Getting Started Guide
> 中文版：[GETTING_STARTED_CN.md](GETTING_STARTED_CN.md)

This guide helps you start OpenAFP on a new machine, get its PeerID, add trusted nodes, and verify P2P connectivity.

## 1. Preparation

- Use an OpenAFP release (the install line in [QUICKSTART](QUICKSTART.md) gets one).
- An ordinary node needs outbound internet access. If you want other nodes to connect to you, you also need firewall rules and NAT forwarding for the P2P port.
- Never commit `config.yaml`, `libp2p-priv-key` or any private key to a repository, a chat log or a public file share.

**An installed node.** The install line ([QUICKSTART](QUICKSTART.md)) makes the node with `openafp init`, starts it and
checks it: `openafp start`, `openafp stop`, `openafp status [--check]` run it from then on. `openafp init` picks the
node's own ports, at random in 16384-49151, so two nodes never collide; `openafp ports` prints them (`openafp ports
auto` picks new ones). The commands below write `<gateway port>` (`$PORT` in shell lines) for the gateway's HTTP API
port, `server.port` in that list. 51888 (HTTP API) and 51890 (P2P) appear only as the defaults of a configuration written
by hand, as the rest of this guide describes.

**A gateway started by hand** (a configuration of your own): the start command is below. The file given with `--config` must already exist: the gateway never creates it, and exits with the reason when the file is missing. Only when you start without `--config` does it create a default `config.yaml` in the current directory (you can copy `config.example.yaml` from the release and edit it).

```bash
openafp-gateway --config ./config.yaml
```

A relative `--config` path is resolved against the gateway process's working directory at startup. The startup log line
`Configuration watcher started for ...` shows the absolute path actually watched, so you can confirm that the gateway reads the file you expect.

## 2. Private key and PeerID

On first start, OpenAFP generates an Ed25519 node private key automatically. The default path is `./libp2p-priv-key` in the working directory; you can set another path with `network.priv_key_path`.

The private key determines the node's identity: keep the same key and the PeerID stays the same; deleting or replacing the key creates a new PeerID, and the nodes you work with must update their allowlists.

After the gateway starts, view this node's identity:

```bash
openafp self
```

By default the CLI connects to the gateway in the node's `cli.json` (written by `openafp init`, https); without it, the default is
`http://127.0.0.1:51888`. When the gateway has `server.auth` enabled, the node's own `<node>/bin/openafp` (or an `openafp` with
`OPENAFP_NODE=<node>` set) reads the token itself from the node's private file `<node>/env/openafp.env`, and sends it only to the
node's own gateway named in `cli.json`. A CLI running elsewhere needs `OPENAFP_TOKEN` or `OPENAFP_TOKEN_FILE` (when set, that one wins).
The CLI never prints the token and never sends it over plaintext HTTP (for a plaintext loopback gateway used in development, you can add `--insecure-http` to a single call).
A request to the gateway without a token gets 401 `Unauthorized - missing token`; a wrong token gets `Unauthorized - invalid token or IP`. Without the CLI, you can use
`curl --cacert <node>/tls/gateway-trust.pem -H "Authorization: Bearer $OPENAFP_TOKEN" https://127.0.0.1:<gateway port>/v1/inspect/self`
for the same diagnosis (use the node certificate, not `-k`).

Send the PeerID from the output to the administrators of the nodes you will work with. Share only the PeerID and public listen addresses, never the private key file.

## 3. Minimal configuration

Below is the recommended starting point for an ordinary NAT or home-network node. An empty `bootstrap_peers` automatically uses the OpenAFP built-in bootstrap nodes, so you usually do not need to fill it in; keep `announce_addrs` empty on an ordinary NAT node.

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

Field reference:

| Setting | Purpose | Recommendation for new users |
|---|---|---|
| `server.host` / `server.port` | Listen address and port of the local HTTP API | Keep the host `127.0.0.1` unless you really need to serve the HTTP API externally; left out or empty, it is `127.0.0.1`. Left out, the port is 51888; a node made by `openafp init` has a port of its own (`openafp ports`). |
| `network.listen_addrs` | libp2p TCP and UDP/QUIC listen addresses | Keep both TCP and UDP; without UDP, QUIC, relay and DCUtR suffer. |
| `network.port` | libp2p port of the default listen addresses (TCP and UDP/QUIC, IPv4 and IPv6) | Left out, it is 51890; a node made by `openafp init` has a port of its own (`openafp ports`). A second node on the same machine needs a port of its own: set it here and leave `listen_addrs` out, because a `listen_addrs` list replaces the default addresses and this port with them (`openafp config-check ./config.yaml --full` and the gateway log warn when it does). |
| `network.announce_addrs` | Public addresses announced to the network | Leave empty on an ordinary NAT node; a public relay node must list its real public addresses. Also fill it in when a cloud server's public IP is forwarded by the platform (it is not on the network interface) and the port is reachable from outside; otherwise only internal addresses are published and others usually have to find it through a relay (see `relay-config-manual.md`). |
| `network.bootstrap_peers` | Initial bootstrap nodes | Leave empty to use the default list published in DNS (`relay-config-manual.md`); a node made by `openafp init` keeps it and `relay.addrs` empty. Write your own only on a network of your own, with a self-host license (`relay-config-manual.md`). |
| `network.disable_default_peers` | Do not use the built-in default nodes | Default `false`. When set to `true` and `bootstrap_peers` and `relay.addrs` are empty, the node no longer falls back to the built-in bootstrap/relay nodes; it connects only to LAN mDNS and to the configured servers a self-host license names. Use it for isolated networks that want P2P but must not connect to public infrastructure. |
| `network.relay` | Relay client or hop server configuration | Ordinary nodes use `enabled: true`, `hop: false`. |
| `trust` | Authorization allowlist for P2P calls | Deny by default, then add trusted PeerIDs one by one. |
| `outbound_delegation` | What this node may send, to whom | Deny by default; `openafp peer add NAME p2p://<peer id> --allow-send CAP` adds an exact grant. With `allow: []` the node only receives, and `openafp config-check` passes it only with `--allow-no-outbound` (section 4). |

> `agent.local.enabled` has been removed. Low-risk built-in capabilities are registered by default; `system/exec`,
> `system/shell` and `pull.file` are registered only after `builtin_capabilities` configures explicit command or absolute
> path boundaries. A remote node must also pass the receiver's `trust.peers[].allow`; both layers are required.

### Optional: declare script capabilities with a schema

You can write script capabilities directly into `config.yaml`. `input_schema` and `output_schema` are optional, so older configurations stay compatible; when callers need to discover the structure of parameters and return values, use JSON Schema Draft 2020-12:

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

Each schema can be at most 65,536 bytes once encoded. Only fragment `$ref`s within the same document are allowed; external `$ref`s such as URLs or files are not. When the configuration watcher's validation fails, it keeps the previous valid capabilities. For the full constraints, see the [capability list](CAPABILITIES.md#script-capabilities).

## 4. Configure trusted nodes

To work together, two nodes exchange PeerIDs, and the **receiver's** configuration authorizes the caller. For example, to allow one trusted node to call the hostname and notification capabilities:

```yaml
trust:
  default: deny
  peers:
    - peer: "12D3KooWReplaceWithPeerID"
      allow:
        - system/hostname
        - system/notify
```

`allow: ["*"]` means the peer may call every registered capability on this node except `system/exec`, `system/shell` and `pull.file` (those three must be listed one by one in `allow`). Grant it only to fully trusted nodes. After you edit and save the configuration file, the gateway's configuration watcher updates the trust rules automatically after a debounce of about 0.5 seconds, without a restart; both direct saves and the atomic-replace saves of common editors are supported. If the configuration is invalid, the log reports the parse error and the previous valid rules stay in use.

Inbound `trust`, inbound tasks `tasks.accept_from`, outbound `outbound_delegation` and the local high-risk
capability boundaries do not inherit from each other. Each node's owner decides the exact grants for that node's purpose; `openafp init`
writes `outbound_delegation.default: deny`, and `openafp config-check` checks the result. A node that sends actively also needs an exact outbound
grant (`openafp peer add NAME p2p://<peer id> --allow-send CAP[,CAP]` writes it; a team's rules are written by `openafp team create` and `team join`); a node that only receives keeps `allow: []`, and `openafp config-check <node>/config.yaml --allow-no-outbound` accepts it
for that one run (the flag records nothing; give it on every check). A configuration without the `outbound_delegation` section, or with a
default other than `deny`, fails the check either way.

### Hot-reload boundaries of the configuration

The configuration watcher only promises hot reload for fields that are wired into running components. Other fields stay in the configuration file, and the log states clearly that a restart is needed; the running configuration never falsely reports the new value.

| Configuration section | Behavior after a change |
|---|---|
| `trust` | Takes effect automatically (about 0.5 seconds of debounce), no restart. MCP data plane: new sessions are set up with the new trust; an already open session (at most 10 minutes) keeps its tool list, but every call is checked against the new trust |
| `circuit_breaker` | Takes effect immediately, and applies to nodes discovered or registered later |
| `load_balance` | Takes effect immediately |
| `observability.tracing`, `observability.audit_log` | Takes effect immediately |
| `capabilities` | Hot-reloaded atomically after validation passes, and capability discovery is updated |
| `server`, `network`, `database` | Restart required |
| `outbound_delegation` | Restart required: the gateway and the tasks service each read it when they start, so restart both (a task sent after only the gateway restarted is refused as `outbound delegation denied`) |
| `tasks` (including `accept_from`) | Restart the tasks service and the gateway |
| `observability.metrics` | Restart required |
| Top-level static `agents` | Restart required; incomplete incremental additions are not applied |
| `agent_registry` | Restart required. The agents themselves (`openafp agent add`, `grant`, `disable`, `remove`) apply without a restart |

For example, after you change the relay addresses or `network.relay.min_reserve`, you see:

```text
[config] Hot-reloadable settings applied; restart required for: network
```

A saved file the gateway would not start with is not applied at all, whichever section the problem is in: the reload
runs the checks a start runs on the file (the task tokens, which come from the environment, are the one exception). The
log then says `Config not reloaded, the gateway would not start with it: <reason>; the gateway keeps running with the
previous configuration, but its next start would fail on this file`. Fix the file and save it again;
`openafp config-check <file> --full` shows the problem again.

## 5. Security model of HTTP and P2P

- Calls to `/afp` from the local loopback address (`127.0.0.1`, `::1`): without `server.auth`, you can use JSON-RPC directly; with `server.auth` enabled (every node made by `openafp init` has it on), you must send the gateway token (`Authorization: Bearer $OPENAFP_TOKEN`) to count as the node itself. Without it, the call is treated as an unsigned caller, and `invoke` and `register` are refused (`-32099`).
- Remote HTTP write operations (such as `invoke`, `register`) must carry a signature made with the node's private key; OpenAFP nodes and SDKs handle signing automatically, and a plain `curl` cannot forge it.
- P2P calls are checked against the receiver's `trust.peers` and `allow`. The simplest way to work together is for both sides to add each other to their allowlists.
- P2P calls between peers do not use an HTTP token; the other side authorizes you by your PeerID and its `trust.peers`. Do not treat the PeerID as a secret or a token. With `server.auth` enabled, local calls to your own gateway (including an `invoke` sent to a P2P node) and the HTTP management API all need the gateway token.

Local acceptance example:

```bash
openafp capabilities
openafp invoke system/hostname
```

When you call a specific P2P node, you still send the request to **your own** localhost gateway, and put the other node's PeerID in
`agent_id`. Do not send the request directly to the other node's public HTTP address:

```bash
openafp capabilities --to p2p://<peer-PeerID>
openafp invoke system/hostname --to p2p://<peer-PeerID>
```

The local gateway routes the request into the P2P network. The other node must already be discovered and reachable, and must authorize your PeerID and the `system/hostname` capability in its
`trust.peers`; otherwise the call is refused.

## 6. Firewall and ports

| Port | Protocol | When to open | Purpose |
|---|---|---|---|
| P2P port (`network.port`) | TCP | When you need to accept libp2p connections | libp2p TCP transport. |
| P2P port (`network.port`) | UDP | Recommended together with TCP | QUIC, relay and DCUtR. |
| Gateway port (`server.port`) | TCP | Only when you really need an external HTTP API | Gateway HTTP API; ordinary nodes keep it local-only. |

The ports are the node's own: `openafp ports` prints them (a configuration written by hand defaults to 51890 and 51888). If the machine is behind a router/NAT, forward TCP and UDP of the P2P port on the router to this machine to raise the chance of direct connections. Even without port mapping, you can still connect through a relay when relay is enabled.

Each node on a machine has a P2P port of its own; a router forward reaches one node's port.

## 7. Public relay node

A machine with a fixed public IP can act as a relay hop when a self-host license names its node ([relay-config-manual.md](relay-config-manual.md)). The key differences from an ordinary node are:

```yaml
network:
  listen_addrs:
    - /ip4/0.0.0.0/tcp/51890
    - /ip4/0.0.0.0/udp/51890/quic-v1
  announce_addrs:
    - /ip4/<public IPv4>/tcp/51890
    - /ip4/<public IPv4>/udp/51890/quic-v1
  relay:
    enabled: true
    hop: true
```

A public relay must configure real `announce_addrs`, listen on both TCP and UDP, and open the matching ports. For the full relay template and troubleshooting steps, see the [relay configuration guide](relay-config-manual.md).

## 8. Verification after startup

Check identity, connections and relay status in order (set `PORT` to the node's gateway port, `server.port` in `openafp ports`):

```bash
openafp self
openafp peers
openafp relays
openafp dht
openafp capabilities
curl --cacert ~/.openafp/tls/gateway-trust.pem https://127.0.0.1:$PORT/health
```

To bypass the CLI and look at the raw HTTP responses, you can use:

```bash
curl -s --cacert ~/.openafp/tls/gateway-trust.pem -H "Authorization: Bearer $OPENAFP_TOKEN" https://127.0.0.1:$PORT/v1/inspect/self
curl -s --cacert ~/.openafp/tls/gateway-trust.pem -X POST https://127.0.0.1:$PORT/afp \
  -H "Authorization: Bearer $OPENAFP_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","method":"invoke","params":{"capability":"system/hostname"},"id":1}'
```

How to read the results:

- `self` shows the PeerID and addresses: the node identity loaded correctly.
- Trusted nodes appear in `peers`: P2P connections are established.
- `Reservations held: N` in `relays` is greater than 0: the NAT node holds a reservation on a relay and is reachable through it. `status:active` under `Connected relays` only means a direct connection to a relay that supports the relay protocol; it is not a reservation.
- `/health` returns `status: ok`: the HTTP gateway is running normally; `p2p` is the state of the P2P node (`starting`, `up`). When it returns `status: degraded` and `p2p` is `failed: …`, the P2P node did not start: the gateway serves only local endpoints and cannot reach any peer. Check the gateway log and restart the gateway (`openafp status` shows the gateway as not ready in the same case).

## 9. Common questions

**The PeerID changed**: check whether `network.priv_key_path` changed or the private key file was deleted. The PeerID comes back only after you restore the original private key.

**The gateway does not start: "node key file … holds no usable private key"**: the key file the message names is empty or cut short, most likely by a first start that was interrupted while an older version created it (the key is now written whole or not at all; on a file system without hard links, such as FAT32, exFAT or a VirtualBox shared folder, it is written in place and flushed, so only a crash during that first write can still cut it short). If the node never ran with that key, delete the file and start again: a new key and a new PeerID are created. Otherwise restore the key from a backup to keep the PeerID.

**The node is online but calls are refused**: ask the receiver to confirm that your PeerID is in its `trust.peers` and that `allow` includes the target capability.

**Only relay works, no direct connection**: confirm that both sides listen on UDP on their P2P port, that the firewall and router allow UDP, and that the public relay's `announce_addrs` are real public addresses. On Windows, check first whether Windows Firewall blocks the gateway by program path (for the reason and the command to run as administrator, see section 3 of the [networking troubleshooting notes](NETWORKING_PITFALLS.md)). When the log shows a hole-punch failure with `dial refused because of black hole`, libp2p itself refused to dial and no packet was sent; restart the gateway after you fix the firewall or change networks (section 4).

**A targeted P2P call shows agent not found**: first check `GET /v1/inspect/peers`, the DHT and capability registration; being online in a health check does not mean the node has been discovered locally or has registered capabilities.

Further reading: [capability list](CAPABILITIES.md), [API reference](API.md), [relay configuration guide](relay-config-manual.md) and [networking troubleshooting notes](NETWORKING_PITFALLS.md).
