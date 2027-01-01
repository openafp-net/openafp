# Troubleshooting an Unreachable Peer: First Find Which Layer Refused
> 中文版：[PEER_TROUBLESHOOTING_CN.md](PEER_TROUBLESHOOTING_CN.md)

- Status: current (compiled from troubleshooting experience; the error texts are checked against the code).
- Applies to: OpenAFP nodes on any platform. For the full description of the configuration fields, see [Two-way permissions](WATCHER_INSTALL.md#two-way-permissions-configured-separately-on-submitter-and-executor) and [the ingress identity and authority boundaries](INGRESS_AUTHORITY_MATRIX.md); for problems in the network layer itself, see [OpenAFP networking pitfalls](NETWORKING_PITFALLS.md).

"Cannot connect" involves at least three layers, and if you pick the wrong layer you will change the wrong configuration:

1. **Network layer**: whether the request can be delivered and the reply can come back. Once you get any reply from the peer (even a refusal), the network layer works.
2. **Local outbound authorization**: whether this machine's `outbound_delegation.allow` allows this capability for this target.
3. **Peer admission**: the peer's `trust.peers` (capability level) and `tasks.accept_from` (task level, which must also match the workspace alias and the mode).

## 1. Tell the layer from the error

| Symptom | Layer | What to do |
|---|---|---|
| `outbound delegation denied for <target> <capability>` | Local outbound authorization; the request was never sent | Add this capability for that target to this machine's `outbound_delegation` |
| `Permission denied: peer <you> is not authorized for capability "<capability>". Ask the node owner to add your PeerID to config.yaml trust.peers.` | **The network works**; the peer's trust does not admit you | Ask the peer to add your bare Peer ID and this capability to its `trust.peers` |
| A task ends as `rejected` with reason `peer_not_authorized` | **The network works**; the peer's access rules do not let you send it tasks (`-32099`: its `trust.peers` or the receiving agent's grants do not name you, or that agent is disabled) | Ask the peer to grant you `task/run` (`trust.peers`, or the agent's `accept-from`), or enable the agent; then send a new task. The task is not sent again by itself |
| Task submission returns a failure, and the log says `task policy denied` | It reads like a local refusal, but **usually the peer's task service refused** and the refusal came back along the same path | The task ends at once as `rejected` (reason `peer_policy_denied`) and `openafp task status` lists the workspaces and modes that peer accepts from you, if any (a peer of an earlier version does not say); `openafp task accepts --to p2p://<peer>` asks before you send. Send again in one of them, or ask the peer to add you to `tasks.accept_from` with a matching workspace alias and mode; adding only `trust.peers` is not enough |
| 502, `upstream_timeout`, a timeout | Not known from the status alone: a 502 from `/v1/mcp/call` wraps whatever error the call returned (`MCP call failed: <error>`), a refusal the peer sent back included, and a timeout only says that no answer came back in time | Read the error text after the status first. Then check the layers one by one: this machine's `outbound_delegation` for that target and capability, the transport (is the peer's process running, does it appear in `openafp peers`), and the peer's inbound evidence (its log for your request) |
| `error opening relay circuit: NO_RESERVATION (204)` in a dial error | Network layer: the peer is stopped, or started less than about a minute ago and has no place on its relays yet | Wait a minute and try again; an agent's `openafp_send` and a task do that by themselves. When it stays, ask the peer to run `openafp status --check` |
| `certificate has expired or is not yet valid` in a dial error | Network layer: the clocks of the two machines differ by more than an hour | Set the wrong clock right (turn on automatic time), then restart that node. Time zones do not matter |
| A real result comes back | The whole path works | — |

Three pieces of evidence tell you which end refused a task: the local gateway log shows that the request really was sent; this machine did not take the local `task/run` handling path; and the local task service log has no record of refusing an inbound task. When all three hold, the refusal came from the peer.

## 2. When the peer says "it doesn't get through", check your own log first

Search the local gateway log for `[trust] PERMISSION DENIED` and the peer's Peer ID. The line has one of these forms:

- `[trust] PERMISSION DENIED peer=<peer> agent=<agent> capability=<capability> asked=<capability asked>`: a call to this node. `agent` is the caller (the peer itself for its default agent); `capability` is the grant to add (`task/run` when `task/accepts` was asked).
- The same with `reason=needs an exact grant naming the caller` in place of `asked=`: `system/exec`, `system/shell` or `pull.file` without an exact grant.
- `[trust] PERMISSION DENIED caller=<agent> node=<node> ...`: a call to one of the agents this node hosts besides its default one (`target_agent=` names it), or from one of this node's own agents to its default agent. Search for the agent's ID or the node's Peer ID.

Then:

- **Found**: the path works (a refusal that comes back along the same path itself proves that the request arrived). This machine's `trust.peers` (for a hosted agent, that agent's own grants) lacks this capability; add it, and there is no need to check the network.
- **Not a single record for that peer**: the request did not reach this check, which by itself does not prove the network is down. First ask the peer to check its own `outbound_delegation` for this machine and capability: a sender-side refusal (`outbound delegation denied`) never leaves the peer. Then look for other lines about the request in your logs: a task refusal is logged by the task service (`task policy denied`). Only when neither side shows anything, go back to the network layer.

Peers often describe their own outbound refusal as "the network is down"; go by your local log.

## 3. Verify outbound and inbound separately

- That I can call the peer does not mean the peer can call me: each direction is governed by the other side's `trust.peers` and by the caller's own `outbound_delegation`.
- Messages (`system/notify`) work the same way: me → peer depends on my `outbound_delegation`, and peer → me depends on my `trust.peers`. When only `task/run` is authorized, sending a message reports `outbound delegation denied ... system/notify`.
- For what each side needs for tasks, follow [Two-way permissions](WATCHER_INSTALL.md#two-way-permissions-configured-separately-on-submitter-and-executor): the executor grants the submitter `task/run` and `accept_from`; the submitter grants the executor `event/status`, otherwise the execution status reports are refused (symptom: the result has actually arrived, but the peer keeps reporting that sending `event/status` failed).
- Verifying inbound: only an entry whose peer is the remote node in `openafp task list --direction inbox` shows that inbound really works. Entries whose peer is yourself are left over from local self-tests and prove nothing about the authorization chain.

## 4. A few common misunderstandings

- **A node-only node receives a message but "nobody picks it up"**: the log line `notification not delivered to a local runtime: runtime_hook is disabled` only means that this node has no session to receive it. The full message body is already recorded in the log, and it is not a delivery failure.
- **Asking the peer (an Agent executor) to dispatch a task back**: for a task without `--task-type` (or with `default`), the authorization handed to the session is read-only, and the peer will refuse to "dispatch a new task", as agreed. When you really need it to dispatch a task back, use `--task-type deploy`, and state clearly in the task body that this time only this one dispatch action is authorized.
- **After the peer fixes things**: it depends on how the send ended. What did not get through (the peer offline or not reachable, or its answer was to try again later) is retried by itself until the task's `start_by`, so just wait. A refusal is final: a task that ended `rejected` (`peer_not_authorized`, `peer_policy_denied`, `peer_task_too_large`) or a message answered "not authorized" is not sent again; once the peer has added the grant, send it anew. `openafp notify` keeps nothing it could not deliver; an agent's `openafp_send` does.

## 5. A few pitfalls on Windows nodes

- When you call native programs from Git Bash, switches such as `/Query` get rewritten as paths: set `MSYS_NO_PATHCONV=1`, or write the switch as `//Query`.
- Put the node directory (which contains files whose permissions must be tightened, such as the libp2p private key) on a drive that supports NTFS permissions: on a drive without them (for example a FAT32 or exFAT data drive) tightening the permissions fails, and moving the node directory to an NTFS drive fixes it.
- A node directory in a new folder directly under a drive (say `D:\openafp\node`) is refused with `directory grants write access to an untrusted trustee S-1-5-11 (NT AUTHORITY\Authenticated Users)`: the folder inherits that group's Modify access from the drive. The message names the folder and the two commands that remove the access (`icacls "<folder>" /inheritance:d`, then `icacls "<folder>" /remove:g *S-1-5-11`); run them and retry, or put the node in a folder inside your user profile.
- Some Agent tools (for example WorkBuddy's Bash tool) rewrite `\` in arguments to `/`, while `openafp-launch` requires canonical Windows paths; in that case start it from PowerShell instead.
