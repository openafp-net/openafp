# A2A Integration
> 中文版：[A2A_INTEGRATION_CN.md](A2A_INTEGRATION_CN.md)

> Applies to: the A2A transport baseline after v0.7.0.
> The protocol layer uses the official `a2a-go/v2` SDK, v2.9.0; the interoperability tests check all three transports (JSON-RPC/REST/gRPC) against the official Go SDK.

## 1. Overview

A2A is the standard Agent protocol surface that OpenAFP exposes to the outside. It is off by default (`a2a.enabled: false`); `openafp a2a on` turns it on (§2), or configure it by hand.

- `GET /.well-known/agent-card.json`: the public AgentCard discovery endpoint. It needs no authentication.
- `POST /a2a/`: the A2A JSON-RPC endpoint. A call must carry the correct Bearer token; when an IP allowlist is configured, the source IP must also be on the list (both must hold; see §4).
- `POST /a2a/rest/message:send` and `/a2a/rest/*`: the official A2A HTTP+JSON v1 REST paths, authenticated before the call.
- The gRPC v1 listener configured by `a2a.grpc_listen`: the official `a2agrpc/v1` service, TLS only (see §4.1), authenticated with the same server.auth before the call.
- The gateway (on its `server.port`; `openafp ports` shows the node's ports) reverse-proxies to the tasks-service loopback
  port set by `tasks.sidecar_port` (default `127.0.0.1:51899`). A parallel isolated instance must configure
  the same dedicated port for both gateway and tasks-service, so that a candidate does not connect to an existing sidecar by mistake.

With A2A enabled, an inbound A2A message becomes an OpenAFP task and first waits for the local operator's approval (awaiting_approval; earlier versions put it
straight into the executable queue). Approval goes through the local management surface `POST /v1/tasks/{id}/approve`; once the task is ready, it is dispatched and
enters the local execution chain. A2A metadata cannot approve a task. While the task waits, its deadline is the task policy's MaxTTL (`tasks.max_ttl_seconds`, default 24 hours; there is no separate A2A wait setting).
When the same message is executed again (a retry, a restart, or the task was stored but the A2A mapping was not written), the idempotency key in the task store reuses the original task: it is not resubmitted and its deadline is not extended.
The same message with changed content is rejected as an idempotency conflict. A client's message for a new task (no task id) that the client sends again because no answer came, after a lost answer or after the node stopped before it answered, reaches the A2A task it first started, and its OpenAFP task (since v0.74.3): the answer names that task, nothing is submitted again, and the message adds nothing to it, a push configuration included. It is the same message when its message id, the context id it names (or that it names none), its tenant and its text are the same, so a message id used again in another context is never taken for it. This holds with the durable A2A store (the cluster mode of the tasks-service) for messages this release received. Before v0.74.3 such a message started another A2A task, whose submission the task store refused as an idempotency conflict (an A2A task's OpenAFP task is keyed by its message id), so the client got an error, or in the cluster mode no answer at all, and never reached its task. A message id used again for another message (another context or another text) is still refused that way while the first task is kept. A message the node does not take as a task (its task policy refuses it, it has no text, or its message id already started another task) is answered at once with a task in the `rejected` state: its status message is the ending "Not accepted" (`refused`: nothing ran) with the reason as its detail, the same ending is in its metadata under the lifecycle extension, no OpenAFP task is created, and the same message sent again is a new task's. In the tasks-service's cluster mode such a message used to get no answer until the client's own timeout (the SDK passes an execution's error to the client only in its local mode; since v0.74.3). An A2A task is one OpenAFP task in this version: a later message (another message id) on an A2A task that already has its OpenAFP task, for example one still `working`, is refused as an unsupported operation (`continuation of an existing task is not supported in this version`) before anything is stored; no task is created, the A2A task and its history stay as they were, and it keeps its OpenAFP task. (It used to submit a new OpenAFP task and map the A2A task to it.) To delegate new work, send a message without a task id. A message on an existing task (one that names its task id) that the node cannot take is refused in the same way, at once and before anything is stored, with an error that says why: one with no text or no message id, or whose message id was already sent on that task with other content, as invalid params (`<reason>: the message was not taken, and the task it names is unchanged`); one whose task the node cannot read at that moment as an internal error, to send again later. The A2A task keeps its state and its history, and its OpenAFP task goes on. Before v0.74.3 such a message was stored and executed, and the execution's error moved the A2A task to `failed` while its OpenAFP task still waited for approval or ran (in the cluster mode the client got no answer until its own timeout), so a client could send the work again as a new task, which an operator could approve as well. An error that an execution of a message on an existing task meets later (with a request handler built straight from the SDK, or a read that fails only then) does not fail the A2A task either: the execution answers with the task's status and that reason, and follows its OpenAFP task. A read of the OpenAFP task that fails while an execution follows it is tried again, and an A2A task's mapping that cannot be read is never taken for none (a later message became a second OpenAFP task that way). `pkg/a2aadapter` also contains an outbound client that wraps the official A2A client: the command-line client `openafp a2a` (§5.2) uses it to call an OpenAFP gateway's A2A surface, by default the node's own. The gateway and tasks-service never call a remote A2A Agent on their own.

## 2. Configuration

With the commands, on a node that runs tasks and has a workspace (`openafp workspace add`, see its usage):

```bash
openafp a2a on [--workspace NAME]
```

`a2a on` sets `a2a.enabled: true`, `a2a.public_base_url` to the node's own gateway from `cli.json` (a public
name you set by hand in front of it is kept), `a2a.workspace` to the workspace named (kept once set; without
`--workspace`, the node's first) and `a2a.token`, the A2A callers' own token, which it makes and keeps in the node's
`env/openafp.env` as `OPENAFP_A2A_TOKEN` (one already there is kept). Give the clients that token, never the node's
`OPENAFP_TOKEN`: that one manages the node, approving tasks included. On a node whose A2A was on before v0.95.0, run
`openafp a2a on` once more to get the token: from the restart on, clients must use it. It refuses, before changing anything, a node without the task subsystem or without
`server.auth` and its token. `openafp a2a off` turns it off, also when a person turned it on by hand in
`config.yaml` (only `a2a.enabled` changes). `--dry-run` shows the change without writing it. Restart the node
afterwards (`openafp stop`, `openafp start`). A message another agent sends then becomes a task in that workspace that
waits for the owner's approval (`openafp task approvals` lists it, `openafp task approve` or `decline` answers it). A node that has started once committed its task state set
while A2A was off: there `a2a on` first adds the A2A store to the set, running the node's own
`openafp-maintenance state-set-append-member --member a2a` (see [OPERATIONS_READINESS.md](OPERATIONS_READINESS.md))
on the configuration with A2A on, and writes `config.yaml` only once the store has joined. Stop the node before
(`openafp stop`): the running tasks service holds the stores and the append refuses. On a node enrolled in admission
control `a2a on` names the command for the maintenance identity instead. Turning A2A on by hand needs the same
append, or tasks-service refuses the set. A set migrated from older schemas is refused by the append,
as by the start; such a set comes only from versions before v0.84.0.

By hand, configure it in the `config.yaml` that gateway and tasks-service share:

```yaml
server:
  auth:
    enabled: true
    token: "replace-with-openafp-token" # manages the node; not for A2A clients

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

Field meanings:

| Field | Required | Description |
|---|---|---|
| `a2a.enabled` | Yes | `true` mounts the AgentCard and the A2A callable transports. With `false` the endpoints are not mounted: without `server.auth`, or with the node's own token (`server.auth.token`), they return 404; with `server.auth` on and no token they return 401 (the gateway's fallback route also requires the token) |
| `a2a.public_base_url` | Required when `enabled=true` | The externally reachable base URL, such as `https://a2a.example.test`. The program strips a trailing `/` automatically, and the JSON-RPC/REST addresses in the AgentCard are generated from it |
| `a2a.grpc_listen` | Set when mounting P3 gRPC | The tasks-service gRPC v1 listen address. The host must be written as `127.0.0.1` (such as `127.0.0.1:51900`; `localhost` and `::1` are rejected). TLS only; the certificate is published as `a2a-grpc.loopback.pem` in the directory that holds `tasks.database_path` (§4.1) |
| `a2a.grpc_public_url` | Set when gRPC is reachable from outside | The address of the `GRPC` interface in the AgentCard. A gRPC target needs no `https://` scheme, such as `a2a.example.test:51900` |
| `a2a.workspace` | Optional | The task workspace an inbound message becomes a task in (default `openafp`). It must be a workspace this node's executor serves, or the task is never run |
| `a2a.token` | Recommended | The Bearer token of A2A callers, at least 32 characters and different from every other token of the node. It opens the A2A endpoints and nothing else, and with it set they accept no other token. Without it they take `server.auth.token`, and the node warns when it starts: whoever holds that one can also read, approve and cancel the node's tasks |
| `server.auth.token` | Required | The node's own management token. Do not give it to an A2A client |
| `server.auth.ip_whitelist` | Optional | Further restricts the client IPs that may call `/a2a/`; it cannot replace the token |

Constraints when enabled:

- With `a2a.enabled=true`, config validation requires `server.auth.token` (the tasks A2A makes are approved with it) and refuses an `a2a.token` that is shorter than 32 characters or the same as another of the node's tokens; otherwise gateway/tasks-service fail to start. An allowlist alone used to pass validation and then refuse every call.
- `public_base_url` must use HTTPS: every call carries the token.
- `a2a.grpc_listen` and `a2a.grpc_public_url` must be configured as a pair, so that what is mounted and what the AgentCard declares do not disagree.
- The host of `a2a.grpc_listen` must be `127.0.0.1`: the certificate names only this IP and is published only in the local task store directory. With other loopback forms such as `localhost` or `::1`, clients cannot verify the certificate, so they are rejected when the configuration loads.
- Even if the routing layer is constructed directly, the A2A middleware fails closed: with no credentials or wrong credentials it returns 401.

## 3. AgentCard discovery

The AgentCard is a public endpoint. Any client can fetch it without authentication:

```bash
curl -s https://a2a.example.test/.well-known/agent-card.json
```

Key fields:

- `supportedInterfaces`: lists JSON-RPC, HTTP+JSON and GRPC according to what is actually mounted. Example addresses:
  `https://a2a.example.test/a2a/`, `https://a2a.example.test/a2a/rest/`,
  `a2a.example.test:51900`.
- `securitySchemes.openafp_bearer`: the `Bearer` scheme; its description says that the token comes from the node's owner.
- `capabilities.extendedAgentCard=true`: the official `GetExtendedAgentCard` is available; after authentication the extended card carries the actual OpenAFP skills.
- `capabilities.extensions`: OpenAFP's task lifecycle extension `openafp://a2a/extensions/task-lifecycle/v1`, not required (§6.1).

## 4. A2A call authentication

`POST /a2a/` requests use the standard Bearer header:

```bash
curl -s \
  -H "Authorization: Bearer $OPENAFP_A2A_TOKEN" \
  -H "A2A-Version: 1.0" \
  -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","method":"...","params":{...},"id":1}' \
  https://a2a.example.test/a2a/
```

Every JSON-RPC and REST request must carry `A2A-Version: 1.0` (A2A protocol 1.0). The server, built on the
official a2a-go SDK, answers a request without that header, or with another version, with the error
`VERSION_NOT_SUPPORTED` (a missing header counts as version 0.3). The official SDKs send the header by
themselves; a hand-written client has to add it.

Behavior:

- No token or a wrong token returns 401. When an allowlist is configured, a source IP that is not on the list also returns 401.
- A call passes only with the correct Bearer token and (when an allowlist is configured) an IP on the list. A bare token (`Authorization: secret`) is also accepted, but clients should use the standard `Bearer`.
- JSON-RPC, REST/HTTP+JSON and gRPC all check `a2a.token` (without one, `server.auth.token`) and `server.auth.ip_whitelist` with the same rules: the token must be correct, and the allowlist is an extra condition.
- For calls reverse-proxied through the gateway, the gateway checks the token and the client's address, and tasks-service checks the token again and takes the gateway's address check over the authenticated private hop (as for the task routes). It used to check the allowlist against the gateway's own `127.0.0.1` and refuse every proxied call unless the allowlist held `127.0.0.1`. A call made to tasks-service directly is still checked against its own socket address.
- With `a2a.enabled=false` no A2A endpoint is registered: without `server.auth`, or with the node's own token (`server.auth.token`), they return 404; with `server.auth` on and no token (or a wrong token) they return 401.

### 4.1 The gRPC listener serves TLS only

A gRPC call carries the A2A token (`OPENAFP_A2A_TOKEN`) in the metadata of each RPC. This listener used to be plaintext: while tasks-service was stopped, a program running as another operating-system identity on the same machine could take the port first and receive the token. It now uses the same mechanism as the sidecar and the gateway's private listeners (`internal/loopbacktls`):

- It binds the port first, then generates the key for this start in memory and publishes the self-signed certificate as `a2a-grpc.loopback.pem` in the directory that holds `tasks.database_path` (others cannot write to that directory). A second instance started by mistake fails on the port and does not replace the running instance's certificate.
- It serves TLS 1.3 only, with no plaintext mode and no plaintext switch: the server is OpenAFP itself, any gRPC client can establish TLS with the given root certificate, and there is no receiver that can only use plaintext (unlike the runtime hook's `allow_plaintext`, which is kept for external bridges that cannot provide TLS).
- Before each connection, the client reads this file and requires the server certificate to be identical to it (pinning), or uses it as the **only** root certificate and connects to `127.0.0.1` (the certificate names only this IP). An impostor cannot produce the matching private key, so the handshake fails and the token is never sent.
- Every restart uses a new key: clients should re-read the file on each connection (or rebuild the client after tasks-service restarts) and must not cache the old certificate for long.

With the configuration in §2 of this document, the certificate is at `/var/lib/openafp/a2a-grpc.loopback.pem`. Check the handshake (it should print `Verify return code: 0 (ok)`):

```bash
openssl s_client -connect 127.0.0.1:51900 -alpn h2 \
  -CAfile /var/lib/openafp/a2a-grpc.loopback.pem </dev/null
```

Official Go SDK client:

```go
creds, err := credentials.NewClientTLSFromFile("/var/lib/openafp/a2a-grpc.loopback.pem", "")
// ...
client, err := a2aclient.NewFromCard(ctx, card,
    a2agrpc.WithGRPCTransport(grpc.WithTransportCredentials(creds)))
```

Upgrade note: clients that used to connect to `grpc_listen` in plaintext will fail to connect. Switch them to TLS and point them at the certificate above.

## 5. ReturnImmediately and polling semantics

OpenAFP runs tasks on an asynchronous path, so we recommend the A2A polling mode with `returnImmediately=true`.

Inbound (an external SDK calls OpenAFP):

- Use `ClientConfig(polling=True)`, or set `SendMessageRequest.configuration.returnImmediately=true` explicitly.
- The first response is a `submitted` Task whose `metadata.openafp_task_id` carries the OpenAFP persistent task ID.
- The state is `submitted` both while the task waits for approval and after approval while it waits to run (a client never learns
  whether the node still has to approve it; never `auth-required`). Once it starts running it is `working`, then a terminal state. A task that runs so fast
  that it ends between two looks still sends `working` once before the terminal state. A task rejected while waiting is `rejected`, a cancelled one is `canceled`, an expired one is `failed`; none of these pass through
  `working`.
- A task whose execution started but whose outcome is not proven yet (OpenAFP state `outcome_pending`) stays `working`, with a
  status message saying why: "Outcome being checked", or "Work finished, result being delivered". Its outcome can still come in,
  so it is never shown in a terminal state that could change later; it ends in `completed`, `failed` or `canceled`, or `failed` with
  the ending "Needs review" once its report window closes without a proven outcome.
- A task in manual review is `failed`, with the ending "Needs review" (the reason the node recorded, when it is public text, follows
  as the detail). It used to be `input-required`, which A2A keeps for a task waiting for input from the client; nothing a client
  sends settles a review.
- `CancelTask` answers at once, and never shows a task as ended while its OpenAFP task may still run (since v0.74.3). A cancel that
  ends the OpenAFP task at once (it waits for approval, or for its start) answers `canceled`; the task's execution stores and
  pushes the `canceled` status once. A cancel the task's execution has to confirm (the task runs) is requested and answered
  with the task in its current state, `working`, and the status message "Stop requested, not yet confirmed" (the ending
  `outcome_pending_stop` in the request's language: do not send the task again); a cancel sent again gets the same answer, and
  `GetTask` shows `working` until the task ends. The task then ends through the normal event path with what really happened:
  `canceled` once its execution confirms the stop, or the end its work already reached, such as `completed`. A cancel the node
  cannot carry out at all is answered with the A2A error `TaskNotCancelable` (JSON-RPC `-32002`) and leaves the task's state
  alone: a task handed to another node that already accepted it, one whose work already ended and whose outcome is being
  settled, one that ended (also when its OpenAFP task is no longer kept). A cancel of a task already `canceled` answers with it.
  Before v0.74.3, in the tasks-service's cluster mode, such a cancel moved the A2A task to `failed` while its OpenAFP task went
  on (a running task's until its execution confirmed the stop), and the client got no answer until its own timeout; a client
  told `failed` could send the work again, and an operator could approve it a second time.
- The status message of a task that ended (or whose outcome is pending) is its ending from OpenAFP's ending catalog: a title, the next
  step, what is known about the start and the changes made, and a detail. It is written in the language of the request's
  `Accept-Language` header when OpenAFP has that language, else in English: for streamed and pushed statuses the request that
  started the execution, for `GetTask` and `ListTasks` that request itself. It used to be English text such as
  `openafp task failed: <reason>`. The ending itself, as data, is in the task lifecycle extension's metadata (§6.1).
- Use `GetTask` with the A2A Task ID to poll until a terminal state. After completion, `artifacts` carries the OpenAFP task's result text.

Outbound (OpenAFP calls an A2A agent): the following is the behavior of the `pkg/a2aadapter` outbound client, which `openafp a2a` (§5.2) uses:

- `pkg/a2aadapter.NewFromEndpoints` wraps the official `a2aclient` factory/client over the JSON-RPC and HTTP+JSON transports
  and passes through every transport-agnostic method (including `GetTask/ListTasks/CancelTask/SendStreamingMessage/SubscribeToTask/push CRUD/GetExtendedAgentCard`).
  It has no gRPC transport; a gRPC client uses the official SDK as shown above.
- `openafp a2a send` sends `returnImmediately=true`, to avoid a mismatch with the remote side's asynchronous execution time.
- The first Task returned can be linked to the OpenAFP-side task through `metadata.openafp_task_id`.
- When you need a synchronous result, keep polling with A2A `GetTask` rather than waiting for a single HTTP response to block until the task finishes.
- The Bearer token is sent only to the origins configured for that peer: `WithBearerToken(token, origins...)`, each written
  `scheme://host[:port]` (scheme, host and port must all match; `http` and `https` do not match each other).
  `openafp a2a` gives the origin of the gateway it calls. An AgentCard is filled in by the remote side and can list any address, so:
  - the client chooses a transport only among the interfaces on these origins; if there is none, it fails at once;
  - calls to other addresses are refused before sending, and neither the token nor the message goes out (it does not drop the token and send anyway);
  - with a token, it does not follow HTTP redirects (net/http carries `Authorization` to other ports or subdomains of the same host);
  - with no origin configured, the token is sent nowhere.

## 5.1 Subscribe and push semantics (P6 wrap-up)

- The inbound RequestHandler of tasks-service uses the official cluster-mode assembly: a persistent TaskStore holds the A2A task snapshots,
  the event queue carries streaming events, and the local work queue carries the current process's execution requests.
- After a tasks-service restart, startup puts an execution back on the work queue for every A2A task that is not terminal while its
  OpenAFP task can still report something (waiting for approval, queued, running, outcome pending, or ended while nothing reported
  it). It starts from the state last stored, so the later states are pushed and streamed once each; a terminal state already stored
  is not pushed again. A task an earlier version stored as `input-required` (manual review) is followed once more and ends as
  `failed` with its ending. A new A2A task stopped after its OpenAFP task was submitted and before the SDK stored its first
  snapshot (no snapshot shows it) is followed too: the A2A store keeps a new task's message and context id from before its
  submission until that first snapshot, and startup puts the message back as the task's first message, so the task gets its
  snapshot (`submitted`, with its `openafp_task_id`) and its states are pushed to its push configs. Nothing is submitted
  again; a kept message no OpenAFP task was submitted for is dropped. Such a task was left unfollowed before v0.74.3, its
  OpenAFP task running unseen by any A2A client; one stopped that way under an earlier version has no kept message and stays so.
  A client that sends its message again after such a stop reaches that task (§1). `openafp-maintenance a2a-db-check` counts
  and checks the kept messages and the records of which task a client's message became, as it does the tasks and the event
  log ([OPERATIONS_READINESS.md](OPERATIONS_READINESS.md)).
- `SubscribeToTask`/`tasks/resubscribe` no longer require "the current process still has an active execution". For a task whose execution ended before tasks-service
  restarted, the official cluster mode's remote subscription returns the persisted terminal Task snapshot directly.
- Terminal states of OpenAFP core tasks (manual review included) and each pending outcome produce official `TaskStatusUpdateEvent`s in the A2A event stream; results are emitted as the official
  `TaskArtifactUpdateEvent`. Push notifications are still sent by the official SDK's `push.Sender.SendPush` on each processed event;
  OpenAFP adds no private wire method named `SendTaskPushNotification`.
- Push configuration CRUD is the official A2A 1.0 configuration surface: after a client creates a configuration, server events are sent to the configured URL.
  The production sender keeps the official SSRF protection: by default it refuses loopback/private/link-local/unspecified/multicast.
- A push that fails (an error status, a timeout, an address the SSRF protection refuses) is logged and not retried (a2a-go v2.8
  has no push retry). It never changes the A2A task's state, which follows the OpenAFP task: a webhook that is down used to end
  the A2A task as failed while the OpenAFP task went on. The next state change is pushed with the full status; `GetTask` and
  resubscribe give the current state.
- Once a task's terminal status was pushed (or its push attempted), its push configurations are deleted: they can carry the
  client's credentials, and nothing more is pushed for the task. Startup also deletes those of tasks that already ended.
- The A2A store (`a2a-tasks.db` beside the task database) keeps each task's events in a log of its own, so a subscription
  replays only its own task. A subscription that starts while an execution of the task writes events gets the task's history,
  then the events committed meanwhile, each once and in the order committed; a history that cannot be read ends the
  subscription with that error instead of leaving it waiting. A store of a version before v0.74.0 (one event log for all
  tasks) is converted once at the first start, in steps a stop cannot break: the next start finishes it, and no event is lost or kept twice. Earlier
  versions refuse a converted store: copy `a2a-tasks.db` aside before upgrading across v0.74.0 if you may roll back,
  whether A2A was turned on with `openafp a2a on` or by hand in `config.yaml`. The tasks service logs the conversion
  (`converted the A2A store ... to one event log per task: N event(s) of M task(s) moved; ...`).
- Retention follows the task store: `openafp task purge-terminal` removes an A2A task with its snapshot, its events, its
  mapping and its push configs once none of its OpenAFP tasks is left in the task store and it was last stored before
  `--before` (the response's `removed_a2a_tasks`; `--dry-run` shows first how many the same purge would remove,
  `a2a_tasks`, and says when they are more than one run removes: a run removes at most `--limit` A2A tasks). `GetTask` then answers task not found; until then, a task whose OpenAFP task is already gone shows its
  stored snapshot. A task an execution still writes events for is left until it ends.

## 5.2 Command-line client

`openafp a2a` is a client for an OpenAFP gateway's A2A surface, by default the node's own
(the node's `bin/openafp` finds the gateway, its certificate and the token by itself):

```bash
openafp a2a card                                  # the public AgentCard
openafp a2a send "summarize yesterday's log"      # one message; prints the submitted Task
openafp a2a get <task ID>                         # the task (its A2A id or its openafp_task_id), with its state and result
```

`send` takes `--stdin`, `--context-id` and `--message-id`; every command takes
`--gateway URL` and `--timeout SEC`. The calls go to `/a2a/` on the gateway they are
pointed at, not to the addresses the card lists. The token is `OPENAFP_A2A_TOKEN` from the
environment, else the node's own A2A token (a node without one: its `OPENAFP_TOKEN`), which goes
only to the node's own gateway (with `OPENAFP_GATEWAY_CERT` set the gateway may be another one:
nothing is read from the node, so set `OPENAFP_A2A_TOKEN`). The submitted task carries `openafp_task_id` (§6); approve it with
`openafp task approve <openafp_task_id>`, then `openafp a2a get` shows it running and its
result.

## 6. The `openafp_task_id` metadata convention

`openafp_task_id` is a string whose value comes from the OpenAFP persistent task ID. It appears in:

- the `metadata` of the first inbound `Task`
- the `metadata` of an A2A `TaskStatusUpdateEvent`
- the `metadata` of status update messages

With this value, a client can query task details through the OpenAFP `/v1/tasks` API, or use it as a correlation field for cross-system tracing.

### 6.1 The task lifecycle extension

The AgentCard declares one OpenAFP extension in `capabilities.extensions`:

```json
{"uri": "openafp://a2a/extensions/task-lifecycle/v1", "required": false, "description": "OpenAFP task lifecycle: ..."}
```

It is a data-only extension and is never required: a client that does not know it reads the standard state and status message.
The URI is an identifier in OpenAFP's own `openafp://` namespace, not an address to fetch; a breaking change gets a new version.
Under this URI, the `metadata` of every A2A `Task` (the first one, and `GetTask` / `ListTasks`) and of the `TaskStatusUpdateEvent`s
that report the OpenAFP task's state carries:

| Field | Meaning |
|---|---|
| `ending` | how the task ended, or why it has not ended yet (outcome pending); absent while the task waits or runs. Fields: `reason_code` (a stable code of OpenAFP's ending catalog, such as `completed`, `failed`, `not_started_by_deadline`, `cancelled`, `manual_review`, `outcome_pending_work`, `outcome_pending_delivery`), `started` (`true`, `false` or `"unknown"`: test it for `false`, never for truth), `effects` (`none`, `none_proven`, `some`, `unknown`), `retryable` (sending it again as a new task is advised; only for a task that never started), `result_available`, `detail` (public text, at most 1 KiB) |
| `start_by` | the latest moment the task may start (RFC 3339, UTC) |
| `run_budget_seconds` | how long its execution may run from its start; absent for a task with one deadline |
| `final_deadline` | after this its result is no longer useful; for a task with one deadline (every task A2A submits in this version), that deadline, which is also its `start_by` |
| `min_run_seconds` | the least run time a start needs, when the task sets one |

A waiting task carries its clocks and no ending: the extension never says whether the node still has to approve it.

## 7. Verification checks

After deployment you can check:

```bash
# The AgentCard can be fetched publicly
curl -sf https://a2a.example.test/.well-known/agent-card.json > /dev/null

# /a2a/ without credentials must return 401
curl -s -o /dev/null -w "%{http_code}\n" \
  -X POST https://a2a.example.test/a2a/ -d '{}'

# /a2a/ with the correct Bearer must not return 401 (a JSON-RPC error is still a protocol response)
curl -s -o /dev/null -w "%{http_code}\n" \
  -H "Authorization: Bearer $OPENAFP_A2A_TOKEN" \
  -X POST https://a2a.example.test/a2a/ -d '{}'

# REST without credentials must return 401; a non-protocol body with a Bearer should reach the official handler and return 400
curl -s -o /dev/null -w "%{http_code}\n" \
  -X POST https://a2a.example.test/a2a/rest/message:send -d '{}'
curl -s -o /dev/null -w "%{http_code}\n" \
  -H "Authorization: Bearer $OPENAFP_A2A_TOKEN" \
  -X POST https://a2a.example.test/a2a/rest/message:send -d '{}'

# With a2a.enabled=false the A2A endpoints all return 404 (with server.auth on you must send the token; without it you get 401)
curl -s -o /dev/null -w "%{http_code}\n" -H "Authorization: Bearer $OPENAFP_TOKEN" https://a2a.example.test/a2a/
curl -s -o /dev/null -w "%{http_code}\n" -H "Authorization: Bearer $OPENAFP_TOKEN" https://a2a.example.test/.well-known/agent-card.json
curl -s -o /dev/null -w "%{http_code}\n" -H "Authorization: Bearer $OPENAFP_TOKEN" https://a2a.example.test/a2a/rest/
```

Note: `curl -d '{}'` is not a valid A2A request; here it only verifies HTTP authentication and mount state. For real interoperability, use the official SDK.
