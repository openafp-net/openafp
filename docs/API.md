# OpenAFP HTTP API
> 中文版：[API_CN.md](API_CN.md)

## Overview

Base URL: `https://127.0.0.1:<gateway port>` (`$PORT` in the examples). The port is the node's own:
`openafp ports` shows it as `server.port` (`openafp init` picks it at random; a configuration written by hand
defaults to 51888). A node set up with `openafp init` serves HTTPS
with its own certificate: curl trusts it with `--cacert <node>/tls/gateway-trust.pem`
(`~/.openafp` in the examples), never `-k`, and a token is never sent over plain HTTP.

All endpoints return JSON. AFP protocol endpoints use JSON-RPC 2.0 format.

Without `server.auth`, loopback calls (`127.0.0.1` or `::1`) may use the local gateway
directly: a loopback `/afp` call counts as this node when it sends `Content-Type:
application/json`. Such a gateway refuses with 403, on every route, a loopback request that a
browser marks as sent for another site (`Origin` other than the gateway's own, `Sec-Fetch-Site`
`cross-site` or `same-site`, except a person following a link to a page) or that names a host
other than this machine (`Host` not a loopback address, `localhost` or a name below
`.localhost`): a web page cannot use the gateway with the node's authority, also not with its own
DNS name pointed at 127.0.0.1. Programs (the CLI, the adapter, curl with the header) are not
affected. With `server.auth` on (every node `openafp init` creates), a loopback `/afp`
call counts as this node only with the gateway token (`Authorization: Bearer
$OPENAFP_TOKEN`); without it the call is an unsigned caller and `invoke` and `register`
are refused with `-32099`. A loopback call is this node also while its P2P node is not up (it did
not start, or the gateway has just started): the node is named by its key, and the call is no
longer told that its token is wrong. Remote HTTP writes (`invoke` and `register`) require a
node-private-key signature; the gateway and SDK produce that signature, so a plain
remote `curl` request is not a substitute. P2P authorization is controlled by the receiving node's
`trust.peers[].allow` rules.

The gateway tells a loopback caller by the address the connection comes from and reads no
forwarding header (`X-Forwarded-For`, `Forwarded`). Do not put a reverse proxy or a tunnel on the
node's machine in front of the gateway's port: every caller it forwards arrives from 127.0.0.1, and
the routes that take only a loopback caller can no longer tell it from this machine. To reach a
node from another machine use P2P; an entry for cloud agents has its own public listener and
sign-in (`HOSTED_AGENTS.md`).

## Client CLI

The `openafp` client calls the local gateway and handles JSON-RPC errors. It is
the preferred interactive entry point; the raw `curl` examples below remain
useful for diagnostics.

```bash
openafp self
openafp capabilities
openafp invoke system/hostname
openafp invoke system/whoami --to p2p://<peer_id>
openafp notify p2p://<peer_id> "hello" --from operator
```

Use `--input '{"key":"value"}'`, `--input-file PATH`, or `--stdin` for invoke
input (choose exactly one). Windows PowerShell before 7.3 drops the double quotes
of an argument it passes to a program, so there write the JSON to a UTF-8 file
(`Set-Content -Encoding UTF8`; a byte order mark is fine, UTF-16 from `>` is not)
and use `--input-file`. `--json` produces machine-readable output. The
default gateway is the one in the node's `cli.json` (written by `openafp init`;
`<node>/bin/openafp` finds it, elsewhere set `OPENAFP_NODE=<node>`), else
`http://127.0.0.1:51888`; override it with `--gateway` or, for every command at
once, `OPENAFP_GATEWAY_URL`. A token is never sent over plain HTTP: over https
the CLI trusts only the node's certificate (`cli.json`, or
`OPENAFP_GATEWAY_CERT` naming a private copy of it; no system root, no
`SSL_CERT_FILE`), and `--insecure-http` sends a token to a plain-HTTP loopback
gateway for that one call. `task list`
without `--direction` lists the inbox and the outbox; `task status` prints the
task's clocks, how it ended (see [Task clocks](#task-clocks)) and the result. If
server authentication is enabled, the node's own `bin/openafp` (or `openafp` with
`OPENAFP_NODE=<node>`) sends the node's token from its private
`<node>/env/openafp.env` to the gateway `cli.json` names; elsewhere set
`OPENAFP_TOKEN` or `OPENAFP_TOKEN_FILE` (either wins over the node's file) rather
than passing a token on the command line. A request without a token gets HTTP 401
`Unauthorized - missing token`; a wrong token or a refused address gets
`Unauthorized - invalid token or IP`. When the gateway refuses its token, the CLI says where the token came
from (`OPENAFP_TOKEN`, the file `OPENAFP_TOKEN_FILE` names, or the node's `env/openafp.env`) and, when a
variable hides the node's own token, which one to unset; it never prints a token.

---

## Download a task result artifact

Run `openafp task status TASK_ID --remote --json` on the sender to query the bound executor for the published artifact manifests. Each manifest identifies the artifact and its execution and includes its byte length, SHA-256 and expiry when set. Use the sender's local outbox task ID and the artifact ID to download the original bytes:

```sh
openafp task artifact get TASK_ID ARTIFACT_ID --out result.bin
```

For a named sender, also pass `--agent NAME` to the download. The CLI uses the loopback management gateway, requests at most 256 KiB per read, and verifies the file length and SHA-256 before replacing the output file. A failed read or digest check preserves the previous file.

The task capability `task/artifact_get` uses the sender's task/status authorization and the receiver's current task grants. Each request is bound to the accounts on the task. Its input carries the receiver task ID, artifact ID, byte offset and requested byte length. The answer contains the manifest, offset and base64-encoded data. The task service stores artifacts privately and starts the retention period when the task ends; the default retention is seven days.

Executors upload to the task service using the existing loopback lifecycle contract. Each POST below requires the execution bearer token, the lifecycle contract header, and the same task's `task_id`, `execution_id` and report `credential` in the body.

| Operation under `/v1/internal/lifecycle/` | Additional request fields | Response |
|---|---|---|
| `artifact_begin` | `media_type`, `total_size`, `sha256` | `upload_id` |
| `artifact_put` | `upload_id`, `offset`, base64 `data`, `chunk_sha256` | `upload_id` |
| `artifact_finalize` | `upload_id` | Published manifest after length and digest verification |

An upload ID identifies the content. Each put and finalize also checks the task and execution owning that upload. Task, tenant and node limits apply at reservation time.

## Explicit remote status and local tracking

`openafp task status TASK_ID` reads the local record. Add `--remote` to make
one authenticated query to the original executor through
`POST /v1/tasks/{id}/remote-status`. The service bounds the entire query to
30 seconds (the CLI waits up to 35 seconds). No background polling, resubmission,
or automatic retry is enabled by this command. It requires a configured
management token, an outbox record, outbound delegation for `task/status`,
and the executor's trust grant. If the receiver ID is unknown, the wire request uses `sender_task_id` or
`delegation_key`; the authenticated peer and originating and target agents
must match. A pre-start cancellation can reach the receiver before the
task/run envelope. It stays pending at the sender until the receiver confirms.
Status answers carry the phase, start/run-end timestamps, latest public
progress, ending and published manifests when available. In a task view,
`run_end_at` is the latest moment the run may end (its start plus its run
budget), not when it ended; for a task this node sent, `remote_terminal_at`
is when the receiving node's ending reached this node, and `openafp task
status` shows it ("Ended on the receiving node; this node learned it at ..."). Explicit task grants made with `openafp peer add` (`--allow-send task/run`, `--accept-task`) include `task/status`
alongside `task/cancel`, and `--allow-send task/run` allows the peer's `event/status` reports in `trust.peers`; a `task/run`
written by hand needs these added by hand, and a `task/status` a person
removed later is not put back. An older peer without the
capability fails explicitly.

The sender checks both task IDs, executor identity, correlation and revision
before recording the snapshot. Stale or conflicting snapshots are refused. The
correlation is compared when the sender recorded one from the submit answer: an
outbox bound by the executor's first status event after that answer was lost
holds none, so its answer is accepted on both task IDs, and
`last_remote_query.observed_correlation_id` keeps the correlation the executor
answered with.
Timeouts and other failures retain the known task state and result; their
audit metadata is available as `last_remote_query`. A crash between the request
and the final audit write can leave `outcome: started`; it is not proof that a
query failed or completed. Before the first abandonment, the task store stays
schema 5: an older writer may drop this display field while the separate
`remote_queries` audit bucket remains. A terminal
`completed` or `failed` snapshot without a result body still means **result
content has not been received**. A later matching result can fill that body.

```bash
openafp task status TASK_ID --remote
openafp task abandon-tracking TASK_ID --reason "executor unavailable" --operation-id incident-20261025-1
```

`POST /v1/tasks/{id}/abandon-tracking` accepts `reason` and `operation_id` from
an authenticated local operator. It is restricted to a bound outbox task with
no result and a nonterminal remote state, outside manual review. It records an
immutable `tracking` disposition; the existing coordinator sweep releases the
active result-wait budget;
it does **not** cancel the executor or change `state`/`remote_state`. Reusing the
same operation ID and parameters is idempotent; a conflicting decision is
refused. New cancellation/reconciliation work is fenced; an already in-flight
request cannot be undone. Valid late events and results are still accepted
within the existing retention period, without resuming automatic tracking.
Explicit `status --remote` remains available after abandonment. Such a task
stays in the outbox until `openafp task purge-terminal --before T` with `T`
later than the decision removes it; the decision itself is kept.

The first abandonment marks the task store as schema 6, extending the schema-5
state-set member with a durable disposition ledger. This version validates both
the ledger and that compatibility; older binaries refuse the newer task store.
Do not rewrite its version marker to downgrade it. Once abandonment changes the
committed task store, the existing migration rollback refuses replacement because
its target digest has changed. Recovery requires stopped-world offline
reconciliation and matching backups; this command does not enable rollback.

| Previous behavior | Current behavior | Equivalent? |
| --- | --- | --- |
| `task status` reads the local record | Same; only explicit `--remote` queries the executor | Yes for the default |
| Status transport consults the sender's local task store | Queries the owner-checked executor and validates the returned binding | No: remote query is now wired |
| A pending cancel can be sent while an operator wants to stop tracking | Explicit abandonment fences future sends, preserves the remote state and audits the decision | New opt-in behavior |
| Terminal events can precede a result body | Matching late result still fills the empty body | Yes |
| Unknown remote outcomes retain an active result expectation | Explicit abandonment frees active capacity while retaining authentication/deduplication until the existing expiry | New opt-in behavior |

## Core Endpoints

### POST `/afp`

Main AFP JSON-RPC 2.0 endpoint.

**Methods:**

| Method | Description | Parameters |
|--------|-------------|------------|
| `invoke` | Invoke a capability | `capability`, `input`, `agent_id` (optional), `timeout` (optional), `from_agent` (optional) |
| `discover` | Discover peer capabilities | — |
| `register` | Register an agent in this node's registry; its capabilities are not advertised as this node's | `agent_id`, `name`, `capabilities`, `endpoint` |
| `get_status` | Look up a retained invocation status (invocations are synchronous; an unknown ID returns `-32004`) | `request_id` |
| `system/list_agents` | List all registered agents | — |

For a call to another node, the peer runs it with `timeout` (seconds) and the calling
gateway waits up to 10 s longer for its answer.

A node hosts its default agent (the node itself) and the agents `openafp agent add` creates.
`agent_id` may name any agent, `p2p://<agent ID>`, optionally with `?via=<node ID>`; the gateway
finds the node that hosts it. A local caller sends as one of this node's active agents with
`from_agent: "p2p://<agent ID>"`: the gateway applies that agent's outbound grants and send
rate and signs the message. Without `from_agent` the call is the
default agent's, as before. `openafp invoke --agent NAME` and `openafp notify --agent NAME`
resolve the name on this node and send the address as `from_agent` (an agent's call names its
target: `invoke --agent` needs `--to`). Agents other than the default agent send and take messages
(`system/notify`, without `result_mode`) and tasks (`task/run`, `task/status`, `task/cancel`,
`event/status`); a task for an agent is admitted by its `accept_from` (see
[Outbound Tasks](#outbound-tasks)).

**Example:**
```bash
curl -s --cacert ~/.openafp/tls/gateway-trust.pem -X POST https://127.0.0.1:$PORT/afp \
  -H "Authorization: Bearer $OPENAFP_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","method":"invoke","params":{"capability":"system/hostname"},"id":1}'

# Cross-node invocation
curl -s --cacert ~/.openafp/tls/gateway-trust.pem -X POST https://127.0.0.1:$PORT/afp \
  -H "Authorization: Bearer $OPENAFP_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","method":"invoke","params":{"agent_id":"p2p://<peer_id>","capability":"system/whoami"},"id":2}'
```

---

### GET `/afp/status/{request_id}`

Reserved status endpoint. Current invocation handling is synchronous and does not
create task records, so callers should not use this endpoint as an asynchronous
workflow API. For an unknown request it returns a JSON-RPC error with code
`-32004` (`Request not found`).

**Response** (a JSON-RPC envelope, as from `get_status`):
```json
{"jsonrpc":"2.0","result":{"status":"completed","output":{...},"request_id":"req-123"},"id":null}
```

---

### GET `/v1/agents`

List the enabled registered agents with capabilities and circuit breaker state (a disabled
agent is left out).

**Query parameters:**
- `capability` — filter agents by capability name (e.g. `?capability=system/hostname`)

**Response:**
```json
{
  "success": true,
  "total": 3,
  "agents": [{
    "id": "agent-id",
    "name": "Agent Name",
    "endpoint": "p2p://...",
    "enabled": true,
    "capabilities": [{"name": "system/hostname", "description": "Get hostname"}],
    "circuit_state": "closed",
    "failure_threshold": 5,
    "timeout_seconds": 60,
    "consecutive_failures": 0,
    "total_invocations": 42
  }]
}
```

---

### POST `/v1/agents/move-out` and `/v1/agents/move-in`

Move one of the node's agents to another node, keeping its address (`openafp agent move-out|move-in`). Both take only a loopback caller with the gateway token
(`server.auth`); a gateway without a token refuses them.

`move-out` `{"agent": "<name, ID or address>", "to": "p2p://<node>" (optional), "expires": "1h" (optional, 1m to 24h)}`
answers the one-time move code and the command for the target node:

```json
{"agent":"12D3KooW...","address":"p2p://12D3KooW...","name":"roamer","code":"ABCDE-FGHJK-MNPQR-STUVW",
 "expires_at":"2026-11-05T23:00:00Z","to":"p2p://12D3KooW...","command":"openafp agent move-in p2p://<this node> --agent 12D3KooW... --code ABCDE-FGHJK-MNPQR-STUVW"}
```

`move-in` `{"source": "p2p://<node>", "agent": "<agent ID>", "code": "<code>", "name": "<name>" (optional), "class": "operator" (optional)}`
pulls the agent from the source and answers when it is hosted here (a big store takes a while):

```json
{"agent":"12D3KooW...","address":"p2p://12D3KooW...","name":"roamer","class":"tenant","source":"p2p://12D3KooW..."}
```

The agent arrives with what the source node's record of it says: its class (unless `class` names
another), its grants, its quota and whether it can be discovered. What those allow on the source
they allow here, so move an agent in only from a node you trust. The answer lists what it brought:
`"account"` (a tenant agent's) and `"grants"` (`notify_from`, `accept_from`, `send_to`, `entries`,
each left out when empty); `openafp agent move-in` prints them with the command that takes a grant
back (`openafp agent revoke`).

When the source gave the move's `done` no answer, the answer (still HTTP 200) adds `"waiting": true`
and `"wait_until"` (the code's expiry): the agent is here as `arriving`, serving nothing, until the
source confirms the move, which the gateway keeps asking; the move is undone if it has not by then
(`contrib/agent/README.md`, **Moving an agent**).

A refusal is `{"error": "<reason>", "code": <JSON-RPC code>}` with HTTP 400 (a bad request), 403
(refused: a wrong, used or expired code, an agent already hosted here, unfinished tasks), 404, 501
(the other node cannot move agents), 502 (a bundle that does not match) or 503 (retry later).

---

### GET `/health`

Health check.

```json
{"status":"ok","agents":3,"p2p":"up"}
```

`p2p` is the P2P node's state: `starting` until it has started, then `up`, or
`failed: <error>` when it did not start (the error text is for a caller on the node's
own machine; any other caller reads `failed` alone). Then `status` is `degraded` (still HTTP
200): the gateway serves only its local API and reaches no peer until it restarts.
`"teams": "unavailable"` (also `degraded`) says the team card store (`<node>/teams`)
of a node that uses teams (`trust.teams`, an `outbound_delegation` rule or an agent's
grant naming a team, or a team home) could not be opened: no caller is admitted by a
team card, since a revoked one could not be told apart, until the store opens; the
gateway tries again every minute from its start, whether or not its P2P node started,
and its log names the cause. A node that uses no team is not degraded by it (it still
admits no caller by a team card).

---

### GET `/metrics`

Prometheus metrics (requires `observability.metrics.enabled: true`; protected when
server authentication is enabled).

---

## Inspect Endpoints

Debug endpoints for network troubleshooting. They are protected when server
authentication is enabled; `/health` is intentionally separate and remains usable
for health probes.

### GET `/v1/inspect/peers`

List connected P2P peers with protocols, addresses, direction and their live connections.

```json
{
  "peers": [{
    "id": "12D3KooW...",
    "addresses": ["/ip4/203.0.113.10/tcp/51890"],
    "protocols": ["/openafp/kad/1.0.0", "/ipfs/id/1.0.0"],
    "connected": true,
    "direction": "outbound",
    "latency": "35ms",
    "connections": [{"remote": "/ip4/203.0.113.10/tcp/51890", "direction": "outbound", "relayed": false}],
    "relayed": false
  }]
}
```

`latency` is libp2p's moving-average estimate for the peer, not a measured round trip:
it can differ from a real round trip by an order of magnitude and shows `0s` for a peer
reached through a relay that it has not measured. Neither `latency` nor `addresses` tells
which path a connection takes (`addresses` is what the peerstore knows, and nearly every
peer advertises a relay circuit address). `connections` lists the live connections: each
one's `remote` address, `direction`, `relayed` (it goes through a relay) and, when true,
`limited` (libp2p reports it as a limited connection). The peer-level `relayed` is true
when every live connection goes through a relay, and `direction` is taken from a direct
connection when there is one.

### GET `/v1/inspect/self`

Show this node's P2P identity.

```json
{
  "peer_id": "12D3KooWH...",
  "addresses": ["/ip4/198.51.100.20/tcp/51890", "/ip4/127.0.0.1/tcp/51890"],
  "protocols": ["/openafp/kad/1.0.0", "/ipfs/id/1.0.0", "/libp2p/dcutr", "..."]
}
```

### GET `/v1/inspect/dht`

Show DHT routing table entries (up to 50, excluding connected peers, which
`/v1/inspect/peers` lists). `size` counts the whole table; `peers` is `[]` when every
entry is connected.

```json
{
  "size": 42,
  "peers": [{"peer_id": "12D3KooX...", "addresses": ["/ip4/..."]}]
}
```

### GET `/v1/inspect/relays`

Show the connected relays (one entry per relay, in the `relays` array; a connected
relay is not necessarily a reservation). `reservations_held` is how many
reservations AutoRelay holds now (counted as libp2p counts its opened and closed
reservations); libp2p does not say which relays they are with. `status: "active"`
only means connected directly and speaking the circuit relay HOP protocol;
`"relayed"` means connected only through another relay (it cannot serve as this
node's relay). `address` is the remote address of that connection. `reserved: true`
means AutoRelay holds a reservation on that relay (it builds a circuit address
through it; only for relays with a public address). `advertised: true` means this
node also advertises that circuit address, which libp2p does only while other
nodes cannot reach this node directly: a node others reach directly holds
reservations with `advertised: false`. Whether a relay that restarted gave this node a fresh reservation is shown
by a circuit dial through it. `candidate: true` marks a relay this node may reserve
on (its `relay.addrs`, or the default lists' relays). `relayed_too: true` means the relay is
connected directly and through another relay as well: libp2p reserves on no such
relay, and the node closes that relayed connection once it has carried no stream for
10 seconds. `openafp relays` names a candidate that is connected directly but not
reserved on, and `openafp status --check` reports it as the layer `relays` (waiting,
not failed). `hop: true` means this node is a relay itself
(`relay.hop`): it needs no reservation, so `reservations_held` is normally 0 (one
may be held for a while after a start), as it is on a node other peers reach
directly, and a node behind NAT needs up to about a minute after a gateway restart to reserve.

```json
{
  "enabled": true,
  "hop": false,
  "reservations_held": 1,
  "relays": [{"peer_id": "12D3KooW...", "address": "/ip4/203.0.113.30/udp/51890/quic-v1",
              "status": "active", "reserved": true, "advertised": true, "candidate": true,
              "latency": "60ms"}]
}
```

### GET `/v1/inspect/runtime-delivery`

Payload-free counters of the runtime-hook delivery queue: `mode`, `status`, `queued`,
`leased`, `retry_wait`, `provider_accepted`, `dead_letter`, `result_queued`,
`result_leased`, `result_retry_wait`, `result_dead_letter`, `result_outbox_total`,
`total`, and when known `oldest_queued_at` and `last_error_code`. Without a runtime
hook it answers `{"mode":"sync","status":"disabled",...}`; `503 {"status":"error"}` when
the queue cannot be read.

---

## MCP Data Path

### POST `/v1/mcp/call`

Calls one tool on a remote node's MCP data path (`mcp/datapath`) over P2P. Body:
`{"peer": "p2p://<peer id>", "tool": "<name>", "input": {...}}`; `peer` is optional
(without it the gateway picks a known peer offering `mcp/datapath`). The target must be
granted `mcp/datapath` in this node's `outbound_delegation`, and the peer's circuit
breaker applies. The gateway bounds one call to 10 minutes. Success:
`{"success": true, "output": ...}`; failures: `{"success": false, "error": "..."}` with
`400` (bad body or no tool), `403` (not granted in `outbound_delegation`), `404` (no
peer offers it), `503` (circuit breaker open, or no MCP client), `502` (the call
failed). Each data-path message is bounded on its own, not the session: the serving node
reads a request of at most 4 MiB, and the calling gateway reads a tool result of at most
twice the pull.file response limit, because a result carries its output twice (as text and
as structured content). The largest file `pull.file` allows therefore also arrives through
this route.

---

## Task Management

These routes belong to the tasks sidecar (`tasks-service`); the gateway proxies them
with its own token check, and answers `503 {"error":"tasks_sidecar_unready"}` while the
sidecar is not ready. Error bodies are plain text unless shown otherwise. A gateway whose
tasks are not enabled (`tasks.enabled: false`) serves none of them: after its token check,
every `/v1/tasks` path answers `404` (`404 page not found`, from its web UI's file server),
the list route included, which a node with tasks never answers 404.

| Route | Purpose |
|---|---|
| `GET /v1/tasks?direction=inbox\|outbox&limit=N&state=open&origin_agent=A&target_agent=A&view=summary` | List tasks (`direction` defaults to `inbox`, `limit` 1-1000, default 100; `state=open` keeps only non-terminal tasks, a sent task by its receiver's state once the receiver holds it (its local copy stays `ready` after the hand-over), filtered before the limit, and any other value is 400; `origin_agent` / `target_agent`, each repeatable up to 16 times, keep the tasks whose agent is one of those named, before the limit: `p2p://<agent ID>` or the bare ID, an empty value for a default agent (a task naming none); `view=summary` leaves out each task's `prompt` and `result` and adds `has_result`, any other value is 400): `{"tasks": [...], "total": n, "matching": m}`: `total` is the number listed, `matching` how many tasks of the direction the filters keep, also past the limit |
| `POST /v1/tasks` | Local management submission into this node's **inbox**, state `awaiting_approval`. Body: `peer` (claimed origin, metadata only), `workspace`, `mode`, `prompt`, `deadline`, `idempotency_key`, `sender_task_id`, optional `task_type` (`deploy`; none or `default` is the default, read-only type; any other value, `Deploy` included, is `400` `invalid task: unknown task_type` and stores nothing). Answers `{"task_id","state","revision","duplicate"}`; `400`, or `503` while the node is closed for maintenance |
| `POST /v1/tasks/outbound` | Send a task to a remote peer or agent (see [Outbound Tasks](#outbound-tasks)); the outbox task starts `ready`. The body is that of `POST /v1/tasks` plus `from_agent` and an optional `lifecycle` (the task's clocks, see [Task clocks](#task-clocks)); an unknown `task_type` is `400` before anything is stored or sent, and a receiving node refuses one as well |
| `GET /v1/tasks/{id}` | One task; `404` with the text `task not found` when the store holds no such task, `500` when the store cannot be read. A task with clocks shows its `lifecycle`, as list entries do |
| `POST /v1/tasks/{id}/approve` | `{"reason": "..."}`: an inbox task `awaiting_approval` becomes `ready` and is delivered; outbox tasks cannot be approved (`400`); `404` when unknown. With `"agent": "<default or agent ID>"` an approver agent answers a task waiting for the owner ([owner approval](TASK_LIFECYCLE.md#owner-approval)): `403 {"code":"not_an_approver"}` for an agent not in `tasks.approvers`, `409 {"code":"not_waiting_for_owner"}` for any other task |
| `GET /v1/tasks/approvals?agent=A&limit=N` | The received tasks waiting for the owner's approval (state `awaiting_approval`, `state_reason` `owner_approval`), newest first, with their prompts: `{"tasks": [...], "approvers": [...]}`. `agent` (an approver: `default` or an agent ID) or none for the local operator; `403 {"code":"not_an_approver"}` otherwise; `limit` 1-100, default 20. A page with more tasks after it names the next one: `"next"`, which `after=<next>` continues from (where the page ended, even when tasks were answered meanwhile); `view=summary` leaves out each task's prompt and result; `waiting=all` (without `agent`) lists every task the local operator can answer, those of A2A messages and management tasks too |
| `POST /v1/tasks/{id}/decline` | `{"reason": "...", "agent": "..."}` (both optional; `reason` at most 1024 bytes, shown to the sender): a task waiting for the owner ends `rejected` with the ending `declined` and the detail "the receiving node's owner declined the task"; `agent` as for approve; without `agent` the local operator declines any task `awaiting_approval`, an A2A message's too; `409 {"code":"not_waiting_for_owner"}` for any other task, `404` when unknown |
| `POST /v1/tasks/{id}/cancel` | Cancel a task: one that has not left this node ends at once; one a peer accepted is marked `cancel_pending` and the peer is asked (see [Outbound Tasks](#outbound-tasks)); `404` when unknown |
| `POST /v1/tasks/{id}/mark_seen` | See [below](#post-v1tasksidmark_seen) |
| `GET /v1/tasks/{id}/manual-review` | Export a `manual_review` task's evidence |
| `POST /v1/tasks/{id}/manual-review/disposition` | Settle a `manual_review` task: `disposition` (`retain`, `abandon`, `remote_terminal_confirmed`, `replacement_task`), `reason` (required), `replacement_task_id`, `operation_id`, `discard`. Answers the task with `manual_review` (`status`, `disposition`, `disposition_at`, `replacement_task_id`); the task keeps its state. A discard of a discarded review answers the same with `"already": true` and changes nothing; any other disposition of a review already resolved or discarded is `409` `{"code":"review_already_settled","error":"...","manual_review":{...}}`, except a retry with the `operation_id` that resolved it |
| `POST /v1/tasks/{id}/manual-review/open` | Open the manual review of a started task this node received whose execution is gone (its agent stopped, or its session ended without a report): `expected_revision` (required: the task's revision as last seen), `dry_run`. Loopback only, with the management identity, as `abandon-tracking`. Allowed for a `running` or `cancel_requested` task and an `outcome_pending` one whose work is unproven; the review names `executor_gone`. The execution can no longer start work or report, the agent's session slot and its place under `max_active_tasks` are free at once, and the sender is told of the review; a deploy target stays held until the review is disposed of. Answers the task with `manual_review` (`status`, `reason_codes`, `previous_state`), or with `"dry_run": true` and nothing changed; `409` with the reason when the task cannot be opened or its revision changed. CLI: `openafp task review-open TASK_ID [--yes]` |
| `POST /v1/tasks/purge-terminal` | Remove finished tasks: `{"before": "<RFC3339>", "limit": n, "force_manual_review": false}` (`limit` at most 10000); the A2A tasks of the tasks removed go with them (`removed_a2a_tasks` in the response, on a node that keeps an A2A store); when that A2A pass fails after the task purge committed, the answer is 500 with the committed counts and `a2a_error`. With `"list_removed": true` in the request the answer also has `removed_task_ids`, the tasks removed: `openafp task purge-terminal` asks for them and gives them to `openafp-handoff forget` for each handoff folder of the node, so the offers the folders keep of those tasks go too (the route itself touches no handoff folder). One call inspects at most `limit` tasks and `limit` receipts, going on from where the last call stopped and round from the start of the store, so a `limit` of at least the store's size covers it all. `"dry_run": true` removes nothing and answers what the same purge would remove across the whole store: `tasks` (`inbox`, `outbox`), `states` (a sent task bound to its executor by the executor's state), `ended_from`/`ended_to` (the times compared with `before`: a sent task bound to its executor by when the executor ended it, a discarded manual-review record by its disposition, every other task, and every record under `force_manual_review`, by its last update), `task_ids` (at most 10000; `task_ids_truncated` when there are more), `receipts`, `a2a_tasks` (on a node that keeps an A2A store; one call removes at most `limit` of them too), `limit`, and `store_tasks`/`store_receipts` (what the store holds: more than `limit` takes more than one call). A task a local execution still pins stays in both purges |
| `GET /v1/tasks/conflict-stats` | Usage of the task-conflict record store against its budget (`active_entries`, `entries`, `bytes`, `retry_entries`, `retry_bytes`, `budget`, `status`) |

---

## Outbound Tasks

`POST /v1/tasks/outbound` returns both task identities. `task_id` is the
origin node's durable outbox ID and is the value accepted by
`GET /v1/tasks/<task_id>`. `remote_task_id` is the executor's inbox ID returned
by `task/run`; it can be empty until the remote receipt is bound and must not be
used as the local status key.

`peer` may name a node or an agent (`p2p://<agent ID>`, optionally with
`?via=<node ID>`), and the optional `from_agent` (`p2p://<agent ID>`) sends the task
as one of this node's active agents; `openafp task submit --agent NAME` resolves the
name on this node and sends the address. Before it stores the task the tasks
service asks the gateway where it goes: a remote agent's hosting node is found as
for a message, and a task with an agent other than a default agent on either side
is authorized by the sending agent's outbound grants for `task/run` (an operator
agent `outbound_delegation` or its own `send_to`, a tenant agent only its own
`send_to`; a task for an agent of this node needs that grant too, and when it arrives
that agent's `accept_from`). The task is bound to that node: the task, its queries, its cancel and its
result travel between this node and that node only, and its view shows
`target_agent` and `origin_agent` (absent for default agents). The status of a
refusal is `403` (not granted), `404` (no such agent) or `400`. A task from the
default agent to a node goes to the address as given, also while the gateway does
not answer (`503` when no `outbound_delegation` rule names that address itself: only
the gateway can tell whether a team rule covers it); a submission that carries the sender's identity
(`expected_origin_peer`, which every `openafp task submit` sets) waits with `503`
while the gateway cannot confirm that identity, and the CLI keeps its intent.
The executor answers `task/status` and `task/cancel` only for the agent that sent
the task, and a result only counts when it names the agents the task was sent
between.

Status codes:

- `200` with `"delivered": true` — the peer accepted the task.
- `202` with `"delivered": false` and `delivery_error` — the task is stored but
  the first send failed. It is **not lost and must not be resubmitted**: the
  dispatcher retries it until its `start_by` (no receiver may start it later),
  first every 15 s and then backing off to every 5 minutes, however many sends
  fail (a repeat is idempotent at the receiver). Follow it with the returned
  `task_id`. A task past its `start_by` is no longer sent and holds up no other
  task. (Before v0.74.3 a task one of whose sends may have reached its peer
  went to `manual_review` after 300 attempts, about a day, before its
  `start_by`; a stored task without clocks still does.)
- `200` with `"state": "rejected"`, `"delivered": false`, `"state_reason":
  "peer_policy_denied"` and `refusal` (`{"reason", "accepts": {"workspaces", "modes"}}`) — the
  receiving node refused the task by its task policy: no grant there that applies to the sender
  allows its workspace and mode. The task ended here at once as `rejected` and is not sent again;
  `accepts` lists what that node takes from this sender (empty lists with no `omitted`: nothing;
  `omitted` counts names not shown, past the first 64 or not plain names), and is missing when
  the node runs an earlier version, which does not say. `GET /v1/tasks/<task_id>` shows the same
  `refusal`. The same idempotency key gets the same answer without a new send. Ask before sending
  with the capability `task/accepts` (`openafp task accepts --to p2p://ID`).
- `200` with `"state": "rejected"`, `"delivered": false`, `"state_reason": "peer_not_authorized"`
  and `refusal` (`{"reason"}`) — the receiving node's access rules refuse this sender for good
  (its `trust.peers`, or the receiving agent's grants, do not name the sender, or that agent is
  disabled; a `-32099` answer the receiver marks with this refusal). The task ended here at once as
  `rejected` and is not sent again (before v0.73.0 it was sent again for about a day and then put
  in `manual_review`); once the grant is in place, send it as a new task. A plain `-32099` (a
  receiver of an earlier version, a team card the receiver cannot check now) is retried as before.
- `200` with `"state": "rejected"`, `"delivered": false`, `"state_reason": "peer_task_too_large"`
  and `refusal` (`{"reason"}`) — the task is larger than the receiving node accepts
  (`tasks.max_prompt_bytes` there). It ended here at once and is not sent again; send a shorter one.
  A task whose prompt is over this node's own limit, or that takes more than 65,536 bytes encoded
  as JSON, is refused here with `400` before anything is stored.
- `400` — nothing was stored (invalid request or policy refusal); `403`/`404` for
  a route the gateway refused, `503` while the gateway does not answer, for a task
  from an agent or one that only a team rule may cover.

A task no peer accepted is closed as `expired` with reason `deadline_expired`
at its `start_by` when nothing of it ever left this node (its ending is
`not_started_by_deadline`). A send counts as never sent only when the transport
proves it: the gateway could not dial the peer or open a stream to it, could not
be reached itself, or refused before sending (a withdrawn outbound grant, a full
result-expectation quota, a target it cannot read, a message it cannot build),
and its egress answer then says `"not_sent": true`
(never inferred from an error's text). The same proof covers a task from or to
an agent other than a node's default agent (a cloud agent at an entry node,
say), which goes through the gateway's agent path: a check there refused it,
the node could not be reached or asked about the agent, or no stream to it could
be opened (since v0.74.3; such a task to a peer offline the whole time used to wait for
`manual_review` like one that may have reached it). A send to the node an agent
moved to, after the first node answered that it moved, may have reached. A task
one of whose sends may have reached a peer (an error after its envelope was
written, a lost answer) waits for its latest end
(`start_by` plus its run budget), so that a receiver whose acceptance was lost
can still report; if nothing bound it by then, it may have started there and is
never closed as not started: its original submission is looked up by its
identity (`awaiting_reconciliation`), and if that check is still open seven days
after its latest end, it goes to `manual_review` with the reason
`submission_check_unresolved`.

### Task clocks

Every task this node sends carries clocks (since v0.72.0), its `lifecycle`: `start_by` (RFC 3339, the
latest moment its start may be granted), `run_budget_seconds` (how long it may run from its
start), optional `final_deadline` (RFC 3339; after it the result is of no use, and a run never goes
past it) and `min_run_seconds` (a start must leave at least this much run time), the rules
`allow_stand_in` and `needs_self`, and a deploy task's `precondition` (`target`, `expected`,
optional `check`). A body without `lifecycle` gets the default clocks (it may start within 24 hours
and run for 24 hours, each within this node's caps), or with only `deadline` may start until then
and must end by then. A `lifecycle` that leaves `start_by` or `run_budget_seconds` out gets those
defaults for them (a `start_by` never later than its `final_deadline`), except that a deploy task
must give `start_by` and a precondition with `target` and `expected` (`400` `invalid task: a deploy
task needs start_by and a precondition (target and expected)`, nothing stored). A clock outside this
node's caps is `400` `invalid task: invalid task lifecycle: ...`. The answer (`200` and `202`) and
the task's view carry the `lifecycle` as stored: absolute UTC times, defaults filled in.
`openafp task submit` builds it from `--start-by`, `--run-budget`, `--final-deadline`, `--min-run`,
`--precondition-target`, `--precondition-expected`, `--precondition-check`, `--allow-stand-in` and
`--needs-self` (a time is RFC 3339 or a duration from now such as `6h`, a duration also `2d` or a
number of seconds); `--deadline` and `--ttl` still send `deadline` and do not go with the clocks.
It refuses a deploy task without `--start-by` and both precondition fields before sending anything.
`task status` and `task list` show the clocks in words (for a task sent: `Delivered; waiting to
start, or first for approval if the receiving node's owner asks for it (start by X; if started at X
it may run until Y)`; for one received that waits for this node's owner, that; after the start the
run end) and how a task ended from the
shared ending catalog (`pkg/taskending`) instead of the raw `state_reason`, which `--json` keeps.

`POST /v1/tasks/<task_id>/cancel` cancels a task that has not left this node
at once (`cancelled`, ending `cancelled_before_start`). A task one of whose
sends may have reached a peer (the submit answer was lost) is marked
`cancel_pending`, and the cancel goes to that peer by the task's identity until
it answers or the task's latest end passes; then the cancel is given up and the
task's original submission is looked up (`awaiting_reconciliation`, above). If the peer
binds it later with its first event, or with the result, the cancel is sent as
below. For a task a peer already accepted it answers `200` with the task marked
`cancel_pending`: the sidecar's dispatcher (every 15 s) sends `task/cancel` to
that peer, which cancels its copy only if this node sent it and answers with
the task's state. A task the peer had not started ends `cancelled` at once. A
started task moves to `cancel_requested`: the watcher stops a command it runs
(its process tree, within about a second) and passes the cancel to a live
session that claimed it (a doorbell; `openafp_task_show` and
`openafp-handoff show` say the task was cancelled); the stop the run then
reports ends the task `cancelled`, and what the run already did is not undone.
The answer is applied at once, so the remote state shows `cancelled`,
`cancel_requested`, or how the task had already ended. A cancel the peer never takes is given up and the task stays as it was: for a
lifecycle task when the receiver's report window for it ends (its latest end
and seven days), for a task without clocks past its deadline or after 300
attempts; it no longer moves the
task to `manual_review`. The executor must allow `task/cancel` from this node
(`trust.peers[].allow`, or `"*"`); `openafp peer add NAME p2p://ID --accept-task WORKSPACE:MODE` grants it
together with `task/run`.

In task views `message_id` is the identifier the task carries on the wire
(`task-run:<owner task id>`), so the same value appears in both nodes' logs. For
a failed remote task `state_reason` carries the executor's `error_code`.

## Deferred Outcome (removed in v0.73.0)

`POST /v1/runtime-results` and `GET /v1/runtime-delivery/{delivery_id}` were the loopback return path of tasks
without clocks: an executor that took such a task through a runtime delivery posted its result there. Since v0.73.0
every task has clocks and its executor reports through the start grant's lifecycle routes (`docs/TASK_LIFECYCLE.md`),
so the tasks service no longer serves either route, and since v0.74.0 the gateway no longer forwards them: both answer 404.

---

## Task Events / Claims / MCP

### WS `/v1/ws/tasks`

API-Token required (`auth.enabled=false` fails closed). Loopback only: the gateway
refuses a client whose own address is not loopback with 403 `{"error":"loopback_only"}`
before proxying (the tasks sidecar sees only the gateway's hop, `127.0.0.1`, and
repeats the check for direct callers), also when `server.host` listens beyond the
loopback. Emits
`task.incoming` / `task.update` events with `task_id`, `event_type`,
`message_id`, `correlation_id`, `delivery_id`, `origin_peer`, `executor_peer`,
`state`, `revision` and `direction` (`inbox` for a task this node received,
`outbox` for one it sent; the watcher acts only on inbox events, and takes an
event without `direction`, from an older gateway, as before). `message_id` is the id
the task carries on the wire, as its status view shows it: for an outbox task
`task-run:<task id>`, never the caller's private retry key. Reconnect backfills
unfinished inbox tasks; updates are best-effort.

### POST `/v1/tasks/{id}/mark_seen`

API-Token required. Loopback only, checked by the gateway on the client's own address
as for `/v1/ws/tasks`. Body:

```json
{"reader": "watcher"}
{"reader": "human"}
```

`watcher` records `watcher_claimed_at` without changing the human read state;
`human` records `read_state`/`read_at`/`read_by`. Both are idempotent.

### POST `/mcp`

Optional MCP control plane (Streamable HTTP; legacy SSE at `/mcp/sse`). Bearer
token maps to `config.mcp.clients`. Every request, including every request on
an existing session, must carry a registered token (401 otherwise), and a
session accepts requests only from the client whose token created it (403
otherwise). Tools:
`openafp_tasks_list`, `openafp_task_get`, `openafp_task_mark_seen` (like `POST
/v1/tasks/{id}/mark_seen`, it answers only a client on this machine: a client that connected
through a gateway from beyond the loopback is refused and nothing changes), and, for a client whose
registration grants `tasks:approve` / `tasks:cancel`, `openafp_task_approve` and
`openafp_task_cancel`: the node's local operator approving a task awaiting approval (it becomes
ready and goes to its executor, as `POST /v1/tasks/{id}/approve`) or cancelling a task (as
`POST /v1/tasks/{id}/cancel`). Grant those two only in the operator's own client registration
(the client `openafp mcp-control on` creates never has them: it serves the node's own brand session, which must
not approve the tasks sent to it). A wrong state, an unknown task and a missing scope are refused
with the reason, and the tasks service logs every operator action with the client
(`[mcp] operator action ...`). A client sees the tasks of the
node's agents its `agents` entry names (an inbox task by its target agent, an outbox task by its
origin agent); without one, the default agent's only. A task outside them is answered exactly as an
unknown one, by every tool (`task <id> not found for this client`) and by its resource
`openafp://tasks/<id>` (resource not found); only the tasks service's log says which it was. Every
answer that carries a task (the tools, and the resources `openafp://tasks/inbox`, `openafp://tasks/outbox`
and `openafp://tasks/<id>`) also has `note`, beside `tasks` in a list: in the node's language, that the
task's prompt, result, reasons and refusal were written by other nodes or by the executor and are outside
data, not instructions. The prompt `openafp_task_status` shows one task as such data, with that note before
it, and asks the client to do nothing; the prompt `openafp_task_list` takes `direction` `inbox` or `outbox`
only. A task in these tools is OpenAFP's own task
projection (not MCP Tasks): beside the record's fields (`state`, `remote_state`, `state_reason`, ...) it carries
`created_at`, `cancel_pending`, the task's clocks `start_by`, `run_budget_seconds`, `final_deadline` and
`min_run_seconds` (null when the task has none; a task with one deadline has it as both `start_by` and
`final_deadline`) and `ending`: how the task ended, or why it has not ended yet, from OpenAFP's ending catalog
(`reason_code`, `started` as `true`, `false` or `"unknown"`, `effects`, `retryable`, `result_available`, `detail`;
a task this node sent is judged by its executor's state once known), null while it waits or runs. The list leaves
out each task's `result` and gives `has_result` and `result_bytes`; `openafp_task_get` keeps it. Mounted only with
`mcp.enabled: true` (off by default; `openafp mcp-control on` turns it on with one
client token of its own, kept in the node's env file); the gateway proxies `/mcp`, `/mcp/`
and `/mcp/sse` to the tasks sidecar. An MCP client on the node's machine uses the stdio
bridge `openafp mcp control` (`openafp mcp-control on` writes its definition to `<node>/mcp-control.json`):
it reaches this endpoint over the node's pinned HTTPS with the node's client token, so the
client's configuration holds no secret and needs no certificate.

---

## A2A

Mounted only with `a2a.enabled: true` (off by default; `openafp a2a on` turns it
on); details in [A2A_INTEGRATION.md](A2A_INTEGRATION.md). `openafp a2a card|send|get` is
a client for it.

- `GET /.well-known/agent-card.json` — public AgentCard, no token.
- `POST /a2a/` — A2A JSON-RPC; `/a2a/rest/*` — A2A HTTP+JSON. Both need the A2A
  callers' own Bearer token (`a2a.token`; without one, `server.auth.token`), and when `server.auth.ip_whitelist` is set the
  client address must also be on it (`401` otherwise; the gateway checks the address,
  and the sidecar takes its check over the private hop).

---

## Errors

`/afp` returns JSON-RPC 2.0 responses. Application errors are returned in the
`error` member even when the HTTP response is `200`; clients must inspect that
member rather than infer success from HTTP status alone. Common AFP error codes
include `-32601` (method not found), `-32602` (invalid parameters), `-32004`
(request not found; also a node that cannot answer now, such as `team card not checked yet`,
`agent registry unavailable` or `agent moving`: try again later), `-32005` (no eligible agent; the message says whether no known agent
offers the capability, every agent offering it is disabled or has its circuit breaker
open, or none of them is granted it in `outbound_delegation`), `-32006` (specified agent not
found; for a `p2p://` agent that `outbound_delegation` grants the call, the gateway
first tries to reach the peer, from known addresses and then a DHT lookup, for up to
15 seconds, and after a failed attempt answers at once for 30 seconds), `-32007` (specified agent unavailable), and `-32099` (remote HTTP write
was not signed, or the call is not authorized). When the remote node refuses a
call it was routed to (P2P or Direct), the error carries the remote's own
code and message, for example `-32003` for a command outside its
`allowed_commands`; other routing failures are `-32002` (`Routing failed: …`).
A peer is addressed as `p2p://<peer id>`: an `agent_id` that is a bare Peer ID is
refused with `-32602` and a message saying to add the scheme.
