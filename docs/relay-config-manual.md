# OpenAFP Relay Configuration Manual
> 中文版：[relay-config-manual_CN.md](relay-config-manual_CN.md)

## Overview

OpenAFP uses libp2p circuit relay v2 for NAT traversal. Nodes take one of two roles:

- **Relay server (Hop)**: has a public IP and provides relay service to nodes behind NAT
- **Relay client (Client)**: a node behind NAT that communicates with other nodes through a relay

The DCUtR (Direct Connection Upgrade through Relay) protocol punches holes over a relay connection to set up direct connections between nodes.

**Running a relay, or a network of your own, needs a self-host license from the OpenAFP project.** It is a file,
`self-host-license.json`, that lies beside `config.yaml` on every node of that network and names the Peer IDs of your
servers. Without it `relay.hop: true` has no effect, and neither have addresses of other servers in `bootstrap_peers` and
`relay.addrs`: the node says so in its log when it starts and uses the default lists below (with `disable_default_peers: true` none, so it finds only nodes on its LAN). An ordinary node needs no
license, and neither does a trial on one machine, where every node listens on loopback only and announces no other address. To get one, write to
openafp@gmail.com.

---

## Default bootstrap nodes and relays are published in DNS (since 2026-10-13)

The records are in the openafp.si zone since 2026-11-02 (before that, openafp.net).

Nodes whose `bootstrap_peers` and `relay.addrs` are empty use the default lists. Every node is configured this way: `openafp init` writes these two keys empty and `relay.min_reserve` as 0, and a hand-written list pins the node to those addresses. Only nodes of a network of your own (`disable_default_peers: true`, with a self-host license) keep their own lists. The only things each node decides for itself are its role (`relay.hop`) and its public addresses (`announce_addrs`). The default lists are published in DNS with libp2p's official dnsaddr (the way IPFS publishes its public bootstrap list):

| Name | TXT record queried | Contents |
|------|---------------|------|
| `/dnsaddr/bootstrap.openafp.si` | `_dnsaddr.bootstrap.openafp.si` | Bootstrap nodes |
| `/dnsaddr/bridge.openafp.si` | `_dnsaddr.bridge.openafp.si` | Bridge relays: reachable directly from every region |
| `/dnsaddr/relay.openafp.si` | `_dnsaddr.relay.openafp.si` | Regional relays: serve only one region |

Each TXT record holds one address, written as `dnsaddr=<multiaddr>/p2p/<Peer ID>`, for example `dnsaddr=/ip4/<relay IP>/tcp/51890/p2p/<peer ID>`; the same node gets one record for TCP and one for QUIC. Entries without `/p2p/<Peer ID>` are dropped. An entry may itself be `/dnsaddr/<another name>` (nested up to 3 levels).

The records are published in two levels, here with example names: each relay's addresses sit only under its own name, and the three purpose names hold only short records that point to them.

| TXT record | Contents |
|----------|------|
| `_dnsaddr.relay-1.openafp.si` | One relay: one TCP, one QUIC and one WebSocket record, all by IP (`/ip4/<relay IPv4>/tcp/51891/ws/p2p/<peer ID>` is the WebSocket one, for nodes behind an HTTP proxy) |
| `_dnsaddr.relay-2.openafp.si` | Another relay: the same three records by IP |
| `_dnsaddr.bootstrap.openafp.si` | `dnsaddr=/dnsaddr/relay-1.openafp.si` and `dnsaddr=/dnsaddr/relay-2.openafp.si` |
| `_dnsaddr.bridge.openafp.si` | `dnsaddr=/dnsaddr/relay-1.openafp.si` and `dnsaddr=/dnsaddr/relay-2.openafp.si` |
| `_dnsaddr.relay.openafp.si` | No records at present: there is no regional relay |

The two levels exist because 114.114.114.114 and 119.29.29.29 drop one of the records when the reply under one name exceeds about 400 bytes: previously the 4 full addresses under bootstrap totaled 422 bytes, and these two resolvers returned only 3 of them (which one was missing varied), while libp2p's official set of 4 short records (365 bytes) came back complete. With two levels, every reply stays below that size: a relay's own set of three records by IP is about 380 bytes, and each purpose name holds short pointers only.

**Adding a relay = deploying the machine (the hop template below) + creating its own set of records `_dnsaddr.<its name>` (one TCP and one QUIC) + adding one `dnsaddr=/dnsaddr/<its name>.openafp.si` under the matching purpose name**, with no code change and no release. Create its own set first, and add the record under the purpose name only after the set resolves; to remove a relay, delete in the reverse order.

How nodes use these lists:
- At startup a node does not wait for DNS. It first uses the list it found last time (`network-defaults.json` next to the configuration file, a private file), or, if there is none, the seeds built into this version (two relays, as bridges and bootstrap nodes, by IP over TCP, QUIC and WebSocket; no regional relay is built in), and starts connecting at once. DNS is queried in the background; when it answers, the node replaces the list, writes the cache and also connects to newly appearing bootstrap nodes. After that it queries again every hour (±10%). One refresh has a total time limit of 30 seconds. Each name allows at most 32 nested lookups, and the three names together at most 96 (they do not share one budget, so one name's records cannot crowd out the other two).
- A result is adopted only when it has at least one bootstrap node and at least one bridge; the regional list may be empty (even a missing record is fine). When the lookups fail, the node keeps using the list it has and logs only one line per stretch of failures.
- Each client reserves on at most N relays: N = `relay.min_reserve` (default 0 = 4). The candidates are the bridges (N chosen at random when there are more than N), topped up at random with regional relays when there are fewer than N; a client reserves on the candidates it can connect to and that accept the reservation. So as long as a bridge is reachable, accepts reservations and fits within the quota, the client attaches to a bridge; when there are more than N bridges, which ones it attaches to is random. Two clients are not guaranteed to attach to the same bridge, and they do not need to: bridges are directly reachable from every region.
- Additions and removals in DNS affect only the candidates supplied afterwards. While the quota is not full, a newly added bridge gets reserved; when the quota is full, no extra reservation is made. For a relay removed from DNS, existing reservations keep renewing as usual until a renewal fails or the connection drops; they are not withdrawn proactively.
- Whoever controls the openafp.si domain decides which bootstrap nodes and relays the nodes use. That affects whether nodes can connect and which metadata the relays can see (who talks to whom, when, and how much), but it grants no permission: streams forwarded by a relay are still end-to-end encrypted, and every call is still decided by `trust` and `outbound_delegation`. If both the addresses and the Peer IDs in the records are replaced, nodes will use that other node, so protect the domain account as an infrastructure credential.
- The two keys are judged separately: a key that is set uses the configuration, and a key that is empty uses the default list (for example, a node that sets only `bootstrap_peers` still gets its relay candidates from the default list). A node that sets both does not query DNS, and its log has no `[defaults]` line. `disable_default_peers: true` turns off all defaults. This is only for isolated networks and special cases: a node made by `openafp init` has both keys empty.

Checking on a node:
- Log `[defaults]`: whether the cache, the built-in seeds or DNS is in use. The numbers in `default peers from DNS: 2 bootstrap, 1 bridge, 1 regional` are node counts, not record counts. For the actual addresses, see `network-defaults.json` next to the configuration file.
- Log `[relay]`: the result of each reservation request and renewal, reservations ending, how many reservations are held right now (`holding N reservation(s) now`), and the relays its circuit addresses go through (advertised only while the node is not reachable directly). libp2p does not report which relay a reservation is on.
- `openafp relays`: `Reservations held: N` is the number of reservations autorelay holds right now. `status:active` only means directly connected and supporting the relay protocol; `relayed` means connected only through another relay (it cannot serve as this node's relay); addr is the address of the actual connection. `advertised:yes` means this node advertises a circuit address through this relay (only relays on which a reservation is held and that have a public address are advertised, and only while other nodes cannot reach this node directly: a node others reach directly shows `advertised:no` while it holds its reservations; `GET /v1/inspect/relays` gives `reserved` for those). Whether the node got a new reservation after a relay restart must in the end be confirmed with a circuit dial through that relay.

---

## Relay server (Hop) configuration

### Full configuration template

```yaml
network:
    # Listen addresses: must listen on both TCP and UDP QUIC
    listen_addrs:
        - /ip4/0.0.0.0/tcp/51890
        - /ip4/0.0.0.0/udp/51890/quic-v1

    # Announced addresses: the public IP must be configured explicitly (⚠️ key!)
    announce_addrs:
        - /ip4/<your public IPv4>/tcp/51890
        - /ip4/<your public IPv4>/udp/51890/quic-v1

    # Relay configuration
    relay:
        enabled: true
        hop: true                    # enable the relay service
        addrs: []                    # empty: use the default list published in DNS (the node itself is skipped in the list)

    # Bootstrap nodes: empty, use the default list published in DNS
    bootstrap_peers: []
```

After deployment, add TXT records for it in DNS (see "Default bootstrap nodes and relays are published in DNS" above): add it to `bridge.openafp.si` if it is directly reachable from every region, to `relay.openafp.si` if it serves only one region, and also to `bootstrap.openafp.si` if it doubles as a bootstrap node.

### Required settings

| Setting | Description | Consequence if missing |
|--------|------|-----------|
| `listen_addrs` includes UDP | Listen on the UDP QUIC port | The relay works only over TCP, and DCUtR lacks a UDP endpoint |
| **`announce_addrs` set to the public IP** | Tells the code your public address | **No circuit relay addresses are generated, and nobody on the network can relay through you** |
| `relay.enabled: true` plus `relay.hop: true` | Enables the relay service (write both explicitly: when `relay.enabled` is omitted from the configuration file it is `false`, and only the default configuration the gateway generates itself and `config.example.yaml` write `true`; when `enabled` is `false`, `hop: true` has no effect and the relay client does not run either) | Cannot provide relay service to other nodes |

### ⚠️ Key distinction

```
relay.addrs      →  used by the AutoRelay client: which relays this node uses outbound
announce_addrs   →  used by the Hop server: the public addresses this node announces
```

**Do not confuse the two.** A hop node can leave `relay.addrs` empty; if you hand-write a list, the node itself is skipped in it (since 2026-10-13; earlier versions dialed themselves for nothing).

### How the relay service starts

A node with `relay.enabled: true` and `relay.hop: true` starts one relay service (`relay.New`) as soon as the gateway starts and the libp2p host is built, and runs it until the node shuts down, regardless of AutoNAT's reachability verdict. This also holds when a cloud host's public IP is forwarded by the platform and the network interface has only an internal address. The code no longer uses libp2p's managed service `EnableRelayService`: that service starts a separate relay instance and takes over the entry point only when the node is judged publicly reachable, which voids the existing reservations, and when the node is judged non-public again it removes the entry point entirely. Note: as a result, relay nodes no longer export `libp2p_relaysvc_*` metrics. Missing metrics do not mean the relay is not working; verify a relay with a dial that knows only the circuit address.

### How the relay stops

On SIGINT/SIGTERM the gateway shuts down in order: first it stops the runtime delivery queue (waiting up to 4 seconds), then it closes the P2P node (waiting up to 5 seconds). Closing sends a close frame to every connected client, and clients that receive it abandon the old reservation at once. After the relay comes back, autorelay checks the static relay list at intervals of at least 30 seconds, and when reconnecting and reserving succeed, recovery takes about half a minute to a minute or two. That is the target under normal conditions, not an upper bound: a relay that refused is asked again a minute or two later. When the gateway exits without closing, a client that the new process connects back to right away may believe for a short while that the connection never dropped; it notices within about half a minute and reserves again by itself. A client that the restarted relay reaches first through another relay's circuit is connected directly as well within moments, and libp2p reserves on no relay it also reaches through a circuit: the client closes that relayed connection once it has carried no stream for 10 seconds, and reserves at autorelay's next ask, within about a minute (from v0.90.0; before, only when the circuit hit the relay's duration limit, an hour with the settings below).
- Stop the node with `openafp stop` on every system: it asks each launcher to stop and waits; the launcher hands the stop to the gateway (a SIGTERM, and on Windows a named stop event the gateway watches), so the shutdown above runs. `openafp stop --force` ends the programs without waiting for it, which is the effect of a crash. A gateway started by hand uses Ctrl-C or `kill -TERM <pid>`; do not use `kill -9`. Closing a console, logging off or shutting down the machine gives only a very short cleanup window and does not guarantee a complete close.
- When a relay crashes, is force-killed or loses power, or when the close frame is lost or closing times out, clients notice within about half a minute and then reserve again by themselves.

### Limits for relayed connections (`relay.limits`)

A hop relay limits every relayed connection and every client. With libp2p's defaults a relayed connection lasts at most 2 minutes and carries at most 128 KiB in each direction; the relay holds at most 128 reservations, 8 per IP address and 32 per ASN; and each peer has at most 16 circuits at a time. Nodes that can reach each other directly use the relay only briefly (hole punching takes over), so the defaults suit them. A node that can only be reached through the relay, for example an agent in a hosted VM whose only way out is an HTTP proxy, never gets a direct connection. All its traffic runs under these limits: a longer exchange or a larger result is cut off, and many such nodes behind one proxy address share that address's 8 reservations.

```yaml
network:
    relay:
        enabled: true
        hop: true
        limits:                              # every field is optional; 0 or omitted = libp2p default
            circuit_duration_seconds: 3600   # per relayed connection; default 120
            circuit_data_bytes: 67108864     # per direction (64 MiB); default 131072
            max_reservations_per_ip: 64      # default 8
            # max_reservations: 128          # in total; default 128
            # max_reservations_per_asn: 32   # default 32
            # max_circuits: 16               # circuits per peer; default 16
```

- Use finite values. Unlimited circuits would no longer be marked limited, and DHT and other traffic would then flow through the relay and use its bandwidth.
- The reservation lease (1 hour) is not configurable (see "How the relay stops").
- The connection count: when a node holds more than `network.max_connections` connections (0 = 128), it closes its least valuable peers until five sixths are left (106 of 128). On a hop relay, peers holding a reservation are protected and never closed this way, so when you raise `max_reservations` close to or above `max_connections`, raise `max_connections` with it. The node refuses new connections only at twice `max_connections` or more, so it closes idle ones first (before v0.97.2 a relay with 1 GiB of memory refused new inbound connections from about 64 on).
- The gateway logs the values in effect when it starts (`[relay] Circuit v2 relay hop service started: …`). They are a `network` setting: restart the gateway after changing them. A negative value is refused (`openafp config-check --full` and at startup).
- Separately, libp2p's resource manager accepts at most 8 concurrent connections from one IPv4 address; this is not configurable yet, and nodes behind one proxy address share them.

### Usage records

A hop relay whose gateway runs with a node directory records how much each node it carries uses it, for capacity
planning; it limits nothing. Per node (Peer ID) that asked the relay for a reservation or a circuit that day (UTC): the
bytes in and out (counted per stream; on a relay nearly all of such a peer's traffic is relayed), and the reservations and
circuits it asked for (`reservations`, `circuits`, refused ones included). For the whole relay: the relayed bytes in and
out (the hop and stop protocols), and the bytes of peers that only connected (`other_bytes_*`). No address and no content.
Bytes are dated by the sample that counts them, every 10 minutes, so traffic just before midnight (UTC) can count in the next
day. A day lists at most 20,000 nodes; the use of any beyond that is added to the day's totals (`unlisted_*`). The files are
`<node>/usage/relay-<YYYY-MM-DD>.json`: every 10 minutes and when the gateway stops what was counted is added into the file,
so a restart that stops cleanly (even one that overlaps the old process) loses nothing, and a crash at most the last 10
minutes; every day file is kept (until 2026-12-21 they were removed after 14 days; remove old ones yourself when the disk needs it). Half an hour after a day ends a
line without any ID is added to
`<node>/usage/relay-summary.jsonl` (the day's totals, the median, the 90th percentile and the largest across the nodes, and
the same over each node's 14-day total), which is kept; a day of those 14 whose file is there but cannot be read holds the
line back for up to a day, after which it is written without that day and names it (`unread_days`). `openafp usage --kind relay [--days N] [--json]` on the relay shows
them (`--days` goes back as far as the files do). If the folder cannot be made the relay runs without records and logs `[relay] usage records are off: …`; a write
that fails later is logged as `[relay] usage records: …` and what it could not write is kept for the next one.

### WebSocket for nodes behind an HTTP proxy

A node whose only way out is an HTTP proxy (UDP blocked, raw TCP intercepted, as in some hosted agent VMs) can still reach a relay: over WebSocket, through the proxy's CONNECT tunnel. No code change is needed on either side.

- **On the relay**: listen on and announce a WebSocket address on a port of its own, for example `/ip4/0.0.0.0/tcp/51891/ws` in `listen_addrs` and `/ip4/<public IPv4>/tcp/51891/ws` in `announce_addrs`, and open that TCP port in the host firewall and any cloud security group. Do not put it on the TCP port (51890): the two listeners cannot share a port, and a dialer that knows a plain TCP address on the same IP and port drops the WebSocket one. When `listen_addrs` was empty (the defaults), write the default addresses too: a non-empty list replaces them.
- **On the node**: set both `HTTP_PROXY` and `HTTPS_PROXY` in the gateway's environment (a plain `ws` dial uses `HTTP_PROXY`). Name the relay's WebSocket address by its IP, for example `/ip4/<relay IPv4>/tcp/51891/ws/p2p/<relay Peer ID>`. A plain `ws` dial resolves a DNS name locally and asks the proxy to CONNECT to that IP, and some hosted VMs answer DNS with placeholder addresses that the proxy cannot tunnel to.
- **Checking the tunnel**: a proxy may answer `200` to any CONNECT, even to a closed port or a placeholder address, so only a reply from the far end proves the tunnel. A libp2p TCP listener speaks first: `curl -sv --max-time 10 -p -x "$HTTPS_PROXY" telnet://<relay IPv4>:51890 </dev/null | od -c` shows `/multistream/1.0.0` when the tunnel reaches it. The WebSocket listener does not speak first; `curl -sv --max-time 10 -p -x "$HTTPS_PROXY" http://<relay IPv4>:51891/` gets the relay's HTTP answer (`404 page not found`) when the tunnel reaches it.
- Plain `ws` is enough: the libp2p connection inside it is encrypted end to end (TLS 1.3 with a hybrid post-quantum key exchange; Noise with a node up to v0.93.0), and the relay only forwards. TLS (`wss`) needs a certificate on the relay and is not supported yet.
- Such a node is reachable only through the relay, so raise the relay's limits (above). Leave the bootstrap and relay lists empty (every node takes them from DNS); publish the WebSocket address in the relay's dnsaddr record, in the `/ip4/` form, as the default bridge's is. A node whose DNS cannot answer the dnsaddr lookups falls back to the built-in list of its release, which holds the default bridge's WebSocket address too; for a relay of your own (with a self-host license), set `network.disable_default_peers: true` with its address in both lists. See [Hosted agents](HOSTED_AGENTS.md).

---

## Relay client (Client) configuration

### Full configuration template

```yaml
network:
    # Listen addresses: NAT nodes also need TCP + UDP (51890 is the default port; a node made by
    # openafp init has a port of its own, which openafp ports shows as network.port)
    listen_addrs:
        - /ip4/0.0.0.0/tcp/51890
        - /ip4/0.0.0.0/udp/51890/quic-v1

    # Leave empty on a client behind NAT that cannot be reached from outside;
    # when a cloud server's public IP is forwarded by the platform (it is not on the network interface) and the port is reachable from outside, fill in the public address, see the notes below
    announce_addrs: []

    # Relay configuration
    relay:
        enabled: true
        hop: false                   # do not provide relay service
        addrs: []                    # empty: use the default list published in DNS (bridges + regional)
        min_reserve: 0               # 0 = at most 4: bridges first, topped up with regional relays

    bootstrap_peers: []              # empty: use the default list published in DNS
```

### Additional notes

- Client configuration is the simplest: listen on UDP, and leave the relay and bootstrap lists empty so the default lists are used (a node made by `openafp init` has them empty; do not hand-write them, and to change relays, change the DNS records)
- On a client behind NAT, leave `announce_addrs` empty; the code obtains circuit addresses automatically through AutoRelay
- When a cloud server's public IP is forwarded by the platform and the network interface has only an internal address, leaving the field empty publishes only the internal address, and other nodes usually have to find the server through a relay (unless they have its public address from elsewhere, for example in bootstrap). If the port is reachable from outside, fill in the public address in `announce_addrs`. Confirm TCP and UDP separately: if you confirmed only TCP, fill in only `/ip4/<public IP>/tcp/51890`, and add `/ip4/<public IP>/udp/51890/quic-v1` once you have confirmed UDP. Nodes that can reach it directly then need no detour through a relay; circuit reservations are kept as usual (clients always use private reachability), and nodes that cannot connect directly still go through a relay.
- `ForceReachabilityPrivate` + `AutoNATv2` + `HolePunching` are enabled by default in code

---

## Conditions for DCUtR hole punching to work

Hole punching needs only the two peers and one relay between them; no minimum number of other peers has to be online.

1. The two peers are connected through a relay: the peer being dialled holds a reservation on a relay hop node, and that hop node
   configures `announce_addrs` (its public IP) correctly, so the peer gets a usable relay address.
2. Each peer knows at least one public address of its own: one it listens on directly, one from `announce_addrs` or a NAT port
   mapping, or one another peer observed through Identify (the peer's own connection to the relay is enough for that). A peer
   with no public address refuses or aborts the hole punch.
3. The two peers have a transport in common among those addresses: TCP (both sides dial at once, a simultaneous open) or QUIC over
   UDP. Either works; the default `listen_addrs` listen on both, which gives each attempt more address pairs to try.
4. The NATs on both sides let the punched connection through: each keeps the same external port for the new connection that it
   used toward the relay. A symmetric NAT (a new external port for every destination), some carrier-grade NATs and firewalls that
   drop unsolicited packets usually defeat it, and the connection then stays on the relay.

No configuration guarantees that every NAT combination can be punched; a connection that stays relayed still works.

---

## Common errors

| Symptom | Root cause | Fix |
|------|------|------|
| The client gets no relay address | The hop node's `announce_addrs` is empty, or the client holds no reservation | Configure the hop node's public IP; check for `Relay reservation confirmed` (Verification below) |
| The debug log shows `rejecting hole punch request, as we don't have any public addresses`, `aborting hole punch initiation as we have no public address` or `didn't receive any public addresses in CONNECT` | One of the peers knows no public address of its own yet | Wait until it is connected to the relay (the relay observes its address); on a node with a public IP or a forwarded port, configure `announce_addrs` |
| `holepunchConnect` lists only TCP addresses | Only TCP addresses were observed or announced | Not an error: TCP hole punching uses a simultaneous open. To offer QUIC as well, keep the `/udp/<P2P port>/quic-v1` listen addresses on both peers and let UDP through their firewalls |
| Hole punching times out again and again | The NATs do not keep the external port (symmetric NAT), a firewall drops the packets, or the two peers offer no address of a common transport | Compare the address lists the two peers offer; when they share a transport, the NAT or the firewall is the limit and the connection stays on the relay |

---

## Verification

```bash
# 1. Confirm that the relay reservation succeeded
grep "Relay reservation confirmed" logs/gateway-*.log

# 2. Confirm that circuit addresses were generated (hop node)
grep "p2p-circuit" logs/gateway-*.log

# Steps 3 and 4 start a gateway by hand in the foreground (GETTING_STARTED.md, "A gateway started by hand").
# Next to an installed node, stop the node first (openafp stop), so two gateways never run with the same
# key and ports, and start it again when you are done (openafp start).

# 3. See which addresses DCUtR tries
GOLOG_LOG_LEVEL="p2p-holepunch=debug" ./openafp-gateway --debug 2>&1 | grep holepunchConnect
# addrs=[...] lists the other peer's public addresses: TCP (/tcp/<port>), QUIC (/udp/<port>/quic-v1) or both all work
# no holepunchConnect line at all: look for the "public address" messages in the table above

# 4. Confirm that hole punching succeeded
GOLOG_LOG_LEVEL="p2p-holepunch=debug" ./openafp-gateway --debug 2>&1 | grep "hole punch successful"
```

---

## Versions

This page describes the current version.
