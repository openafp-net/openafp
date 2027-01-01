# Networking Troubleshooting
> 中文版：[NETWORKING_PITFALLS_CN.md](NETWORKING_PITFALLS_CN.md)

What commonly keeps two nodes from reaching each other, or keeps them on a relay, and what to do. Start with `openafp status --check`: it names the layer that fails. How to tell a network fault from a refused permission is in [Layered troubleshooting](PEER_TROUBLESHOOTING.md).

## 1. One side sees a direct connection, the other a relayed one

This is normal. A node that has no public address, or sits behind a router that maps no port to it, can dial out but cannot be dialed: it reaches a public node directly, and is itself reached through a relay until a hole punch succeeds. Messages and tasks work over either connection. The same line can have a public address one day and a private one the next, because the carrier hands them out.

## 2. A public address, but the port cannot be reached

**Symptom**: the node has a public address, and other nodes still cannot connect to it directly.

**Cause**: a firewall between the networks, or the security group of a cloud server, does not let the P2P port in.

**What happens**: an ordinary node (not a relay) always reserves a place on a relay, whatever its address looks like, so it stays reachable. There is nothing to set for this in `config.yaml`. About 30 to 40 seconds after a start, `openafp relays` shows the relay it is reserved on, and `openafp self` lists an address with `/p2p-circuit`.

**To get direct connections**: open the P2P port that `openafp ports` shows, for TCP and UDP, in the firewall and in the cloud server's security group. A relay must have its port open and its public address in `announce_addrs` ([relay configuration manual](relay-config-manual.md)).

## 3. Windows Firewall blocks the gateway, and hole punching fails silently

**Symptom**: a Windows node reaches other nodes only through relays. Messages and tasks work. The log says `hole punch failed`.

**Cause**: Windows Firewall goes by a program's path. When the gateway first listens, Windows asks; if nobody answers, or the answer is no, it writes a pair of inbound Block rules for that path, and such a rule wins over a rule that allows the port. Deleting the pair does not help: Windows writes a new one at the next start.

**Check**: `openafp status` names these Block rules, with the lines to run as administrator.

**Fix**: answer the Windows prompt with Allow when it first appears; or run `openafp restart` once in a terminal opened as administrator, which lets the rules Windows wrote for this path allow it and adds the node's own rule, `OpenAFP gateway (<node directory>)`. The gateway's path does not change with an upgrade, so once is enough. Rules that you or a policy wrote stay as they are and are named. `openafp uninstall`, run as administrator, removes the node's own rule.

A copy of the gateway in another folder has rules of its own. Delete the copies you do not use.

## 4. `dial refused because of black hole`

**Symptom**: the firewall is repaired, or the network changed, and hole punches still fail with this error.

**Cause**: when fewer than 5 of the last 100 dials to public UDP addresses (IPv6 addresses are counted separately) succeeded, libp2p takes it that this kind of network does not work and refuses such dials, all but one in a hundred. The failures from before the repair still count.

**Fix**: restart the node (`openafp restart`). The error tells whether anything was sent: `dial refused because of black hole` means nothing was; `timeout: no recent network activity` and `context deadline exceeded` mean packets went out and no answer came.

## 5. Hole punching depends on both networks

- A router that uses a new outside port for every destination (a symmetric NAT) can often not be hole-punched from a network that blocks what it did not ask for. That pair stays on a relay. When neither side is symmetric, a direct connection usually comes about by itself.
- The same computer can behave differently after a change of network, and so can a phone's hotspot after it is switched off and on. Judge by what you measure now, not by the carrier's name.
- Port forwarding is the way out: the side that can be dialed forwards UDP on its P2P port. This works only on the router that holds the public address. Behind two routers, a forward on the inner one does nothing.

## 6. After a relay restarted

A node holds its reservation on a relay by its connection to it. When the relay restarts, its nodes reserve again by themselves, usually within one or two minutes, and others find them again within about ten.

- Stop a relay with `openafp stop` or `openafp restart`, so that it closes its connections and the nodes notice at once. After a crash or a power cut they notice within about half a minute.
- `openafp self` and `openafp relays` show what this node holds, not what the relay still knows. The sure test is a message from a node that is not connected to it directly.
- `-32006 specified agent not found` means that the node to call is not known here and could not be looked up either: it is offline, or it has only just come back.

## 7. Connected, but protocols and latency show `-`

Right after connecting, two nodes tell each other who they are. On a slow line this can time out. The node then tries again by itself, first after 10 seconds, then less and less often, and the log says `Identify of … failed while its connection stayed up: reconnecting`. If it stays that way for more than a few minutes, look at the quality of the line and at whether both sides run the current version.

## Before you report a fault

1. `openafp --version` on both sides.
2. `openafp status --check` on both sides.
3. The part of `logs/gateway.log` in the node directory from the last start on. Look through it before you send it: it holds Peer IDs and network addresses.
