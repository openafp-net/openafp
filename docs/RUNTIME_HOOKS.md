# Notification Runtime Hooks
> 中文版：[RUNTIME_HOOKS_CN.md](RUNTIME_HOOKS_CN.md)

A Runtime Hook is the last hop from the target Gateway to the local Agent runtime. It does not create a second
Gateway, Registry, Router or task system, and it is not part of the A2A/MCP ecosystem adapters.

> **How it differs from the watcher path**: the watcher path (gateway task-only + `contrib/watcher`, see `docs/WATCHER_INSTALL.md`)
> starts a new official brand CLI for each task, with no changes to the Agent itself, but **without session context, and no person sees the execution**.
> A Runtime Hook hands notifications and result notices (no tasks since v0.73.0) to a **resident** brand Bridge on this machine (the node's adapter `contrib/agent` only receives notifications and returning results; tasks go through the watcher plus `openafp-handoff`. The http provider delivers directly; the exec provider allows only one short handoff
> and must not run an Agent turn itself, see exec Provider below), and the Bridge delivers it into the running Agent session. Inside the repository, this is the only way into a live session.
> The current receiver is the node's adapter `contrib/agent` (openafp-agent). It stores each delivery in the node's inbox and knows no agent product:
> the agent reads the inbox through MCP, the owner's inbox commands (`openafp-agent inbox wait|settle|session-event`, see `contrib/agent/README.md`) lease
> what is due to a program that rings a session (a community integration for a product's own window), and the `command` and `webhook` doorbells and MCP
> Events ring an agent that cannot be reached otherwise.
> A product's own doorbell is a community solution that uses those commands; the core ships none.


## Call semantics

`system/notify` must specify `agent_id` explicitly. A missing target, an empty target, or a target mistakenly written as
`to` all return JSON-RPC `-32602`; nothing is broadcast. A remote call passes source authentication,
`trust.peers[].allow` capability authorization and local target validation in turn; the Runtime Hook fires only when the final target really is this machine.
The sending node never runs the target node's Hook.

The acceptance result always distinguishes two layers:

- `delivered=true`: the target Gateway accepted the notification; `logs/notify.log` is only a best-effort
  supplementary audit. A failure to write the log is recorded separately and does not change this field.
- `runtime_accepted=false`: no Hook is configured, the Provider did not accept successfully in this or an earlier
  attempt, or the same request is still being processed; acceptance at the Gateway layer still holds.
- `runtime_accepted=true`: the configured Provider returned success in this or an earlier attempt. It does not
  prove that the Agent finished processing, produced a reply, or is visible in a user interface. For openafp-agent, it only means the record is on disk;
  whether it entered the session is shown by the adapter's own delivery state (`pending`/`accepted`).
- `duplicate=true`: the same authenticated source has already sent a notification with exactly the same content, and the Provider was not called
  again this time. Retries with the same `message_id` count as duplicates for as long as the record is kept (in durable mode at most
  `terminal_retention_sec`, 7 days by default); the same text under a different `message_id` counts as a duplicate only within
  `dedupe_ttl_sec` (5 minutes by default), and after that window it is a new message (see "Deduplication has two layers" below).
  If you really need to send the same words again within 5 minutes, make the text differ (for example, include a time or a number). The notification may still be in progress
  (then `runtime_accepted=false`), accepted, or already in a failed/unknown tombstone.
- `duplicate_content=true` (system/notify only, since v0.79.1; absent otherwise): a `duplicate=true` under a `message_id` other than
  the one the delivery was admitted with, that is the same text from the same source under a new `message_id` within `dedupe_ttl_sec`,
  so this message was not delivered again. A retry of that `message_id` carries it too, after the window as well, while the record is
  kept; a retry of the delivery's own `message_id` (the sender's retry after a lost answer) does not. A copy whose delivery failed is
  never reported as already received: in durable mode a copy that ended `failed` or `dead_letter` holds nothing back, and in sync mode
  the earlier copy's refusal is the answer (see "Deduplication has two layers" below). The sending node's openafp-agent answers such a send with
  `status: refused` and `code: duplicate_content` and does not retry it (before v0.79.1 it said `sent`, delivered); a node of an
  older version does not send the field, and its answers read as before.

When `mode` is not configured, the default is `durable` (in sync mode,
task/run lacks correlation_id); writing `mode: sync` keeps the synchronous behavior. In durable mode,
authentication, validation and bbolt admission happen in one transaction, and the caller quickly gets the following extra fields
without waiting for the Agent turn:

- `runtime_queued=true`
- `runtime_state=queued` (a retry with the same ID may return the current `leased`, `retry_wait`,
  `provider_accepted` or `dead_letter`)
- `delivery_id=<stable UUID>`
- `runtime_accepted=false`

The outer result is still `status=completed`; it only means the invoke RPC has ended. A durable receipt proves only safe
durable receipt; it does not prove that the Provider, the Agent or the user interface has accepted it. When the same authenticated source resends the same `message_id`
(while the record is kept), or sends the same content under a different `message_id` within `dedupe_ttl_sec`, it gets the same `delivery_id`
and the current state back (see "Deduplication has two layers" below); changing the text under the same `message_id`
is refused inside the admission transaction, without creating a second record or triggering the Worker or the Bridge. The gateway
log records `[notify] admitted ... message_id=... delivery_id=...` for every notification, and when the Provider returns
success it records `[runtime-delivery] provider accepted delivery_id=... message_id=...`, so you can reconcile by ID
(`notify.log` has no IDs).

When the Provider fails, times out, exceeds the output limit, or the concurrency slots are full, the result is still `status=completed` and
`delivered=true`, but `runtime_accepted=false`, with the extra fields `runtime_state=refused` and a fixed
`runtime_error`: `runtime_unavailable` (the runtime is temporarily not receiving, for example while the sidecar restarts; resend
later), `inbox_full` (in the durable queue, the unfinished deliveries from this source or from all sources have reached the limit, and this one was not queued;
wait for the receiver to work some off, then resend) or `message_id_conflict` (the runtime has already stored different content under the same `message_id`;
do not resend with the same ID). The response never contains the local error text. When the target node has no Hook configured at all (including a node in sidecar
mode without `runtime_hook` enabled), the extra field is `runtime_state=not_configured`: the message was written only to
that node's `notify.log`, and resending is pointless. All three values are extra fields; the other fields that older callers see are unchanged. `openafp notify` exits with a
non-zero exit code on `refused`, and echoes only an error code made of `[a-z_]` and at most 64 characters. Such local last-hop failures are not
recorded in the shared circuit breaker of the remote Agent, and do not clear failures that Agent accumulated through other capabilities; a successful Provider
acceptance is still counted as a success by the Router. Once the Hook is enabled, `notify.log` may be used only for auditing; any old log
watcher must stop. Double delivery through both the Hook and a watcher is forbidden.

For signed HTTP requests (`/afp` and signatures forwarded over P2P), each nonce can be used only once within its validity window.
Any key can produce a valid signature, so the replay cache keeps at most 100000 unexpired nonces; when it is full it refuses
new signed requests (`request replay cache is full`, with one log line at the first refusal) instead of forgetting nonces still inside
their window — forgetting them would let those requests be replayed. Expired entries are swept at most once per second.

## Migrating from the old implicit broadcast

An old call that omits `agent_id`, or puts the target in the envelope's `to` by mistake, gets JSON-RPC
`-32602` after the upgrade and no longer triggers an implicit broadcast. Callers must write the explicit target into
`invoke.params.agent_id`, for example `p2p://<PeerID>`; the envelope's `to` is only legacy metadata
and cannot replace the capability target. A safe retry after a timeout or a lost response must reuse the original `message_id`; never generate a new ID for
the same notification.

This change does not modify the v0.1 P2P envelope or the wire encoding, so the wire version is not raised; it is
a deliberate, security-motivated breaking change to the `system/notify` application capability. Application versions that include this feature must provide the migration notes above in their
release notes.

## Common envelope

exec's stdin and the HTTP request body use the same versioned JSON:

```json
{
  "version": "1",
  "message_id": "opaque-id-up-to-128-bytes",
  "source_peer": "12D3KooW...",
  "target_agent_id": "p2p://12D3KooW...",
  "capability": "system/notify",
  "message": "review requested",
  "sender": "operator",
  "received_at": "2026-07-31T12:00:00Z",
  "trace_id": "trace-id"
}
```

`source_peer` comes from the authenticated request context; `sender` is only a display label supplied by the caller and must not
be used for authorization. By default the CLI generates a `message_id` for every notify automatically; for a manual safe retry,
reuse the original ID with `--message-id ID`. If the same authenticated source reuses an ID but changes the target, the text or
`sender`, it is refused as a conflict. The text is at most 65,536 bytes.

## exec Provider

```yaml
notifications:
  runtime_hook:
    enabled: true
    provider: exec
    max_envelope_version: 2
    timeout_sec: 10
    max_concurrency: 4
    max_output_bytes: 4096
    dedupe_ttl_sec: 300
    dedupe_capacity: 1024
    exec:
      command: /opt/openafp/bridges/runtime-bridge
      args: ["--config", "/etc/openafp/runtime-bridge.yaml"]
      dir: /opt/openafp/agent-workspace
      env_allowlist: [HOME, OPENAFP_BRIDGE_CONFIG]
```

The Gateway calls `exec.CommandContext` with the fixed `command` and argv, without a shell;
the message text goes only into the stdin JSON. Only exit code 0 counts as success. stdout/stderr are read only up to a bound
and are never written into a success response; error text never carries their content back. By default the child process inherits none of the Gateway's
environment variables; `env_allowlist` must explicitly list the variable names the Bridge actually needs for startup, locating its configuration, session recovery and
authentication. Different platforms may need `HOME`, `USERPROFILE` or runtime-specific
directory variables, but never pass the whole Gateway environment through for convenience. Pass secret variables only as strictly needed,
and never write them to logs. The optional `dir` must be an absolute directory that exists at startup, and can be set only by the local configuration;
a remote envelope cannot override it. When configured, the child process uses it as its working directory. That directory and its parent path must be controlled by a
trusted local operator; untrusted users must not be able to replace, rename or rewrite them.

`max_envelope_version` defaults to `2`. Version `3` carried the deadline fields of a `task/run`; since v0.73.0 no
task reaches the runtime hook (a receiver refuses a `task/run` without lifecycle clocks, and lifecycle tasks go to the task
store), so a hook receives version 2 at most and setting `3` changes nothing.

The Provider contract allows exactly one short "accept" operation, such as handing the envelope to a resident local Bridge.
Never use an Agent CLI turn that lasts tens of seconds or minutes directly as the exec command; long Agent
processing, output capture and result return are not part of this interface.

## loopback HTTP Provider

```yaml
notifications:
  runtime_hook:
    enabled: true
    provider: http
    max_envelope_version: 2
    timeout_sec: 10
    max_concurrency: 4
    max_output_bytes: 4096
    dedupe_ttl_sec: 300
    dedupe_capacity: 1024
    http:
      url: https://127.0.0.1:51897/openafp/runtime-hook   # openafp-agent's listen address
      pinned_cert: /path/to/node/agent/openafp-agent.loopback.pem   # the certificate the adapter publishes at every start
      header_name: Authorization
      header_value_env: OPENAFP_RUNTIME_HOOK_TOKEN
      header_value_prefix: "Bearer "
```

Only literal loopback IPs (`127.0.0.0/8` or `::1`) are accepted; hostnames, proxies, redirects,
URL credentials and non-local addresses are not. You must choose exactly one of `pinned_cert` and `allow_plaintext`:

- The node's adapter openafp-agent listens with TLS 1.3 and publishes the certificate
  `openafp-agent.loopback.pem` in its own directory at every start. The hook is configured with `https://` and `pinned_cert` (the absolute path of that file);
  on every connection it first reads this file and requires the peer certificate to be byte-for-byte identical to it, and only then sends the token and the envelope.
  While the adapter is stopped, another OS user on the same machine who grabs the port gets nothing. The certificate file may appear later than the gateway;
  at startup only the directory is checked.
- A receiver that cannot provide TLS (a bridge of your own) is configured with `http://` and
  `allow_plaintext: true`, accepting that risk explicitly.

If neither is configured, decoding the configuration fails; a forgotten pin never silently falls back to plaintext. The header's secret value is read from the
named environment variable at every delivery; the configuration stores only the environment variable name and a non-sensitive prefix. Only HTTP 2xx counts as success.

## durable mode

```yaml
notifications:
  runtime_hook:
    enabled: true
    mode: durable
    provider: http
    max_envelope_version: 2
    max_concurrency: 4
    max_output_bytes: 4096
    http:
      url: https://127.0.0.1:51897/openafp/runtime-hook   # openafp-agent's listen address
      pinned_cert: /path/to/node/agent/openafp-agent.loopback.pem   # the certificate the adapter publishes at every start
      header_name: Authorization
      header_value_env: OPENAFP_RUNTIME_HOOK_TOKEN
      header_value_prefix: "Bearer "
    durable:
      database_path: ""   # default $HOME/.openafp/runtime-delivery.db; the install script writes an absolute path
      admission_timeout_sec: 2
      lease_sec: 30
      heartbeat_sec: 10
      provider_acceptance_timeout_sec: 10
      execution_timeout_sec: 600
      queue_deadline_sec: 86400
      retry_initial_sec: 1
      retry_maximum_sec: 300
      retry_jitter_percent: 20
      max_attempts: 300   # at least 300 on the adapter path (contrib/agent); 300 is also the default when omitted
      reconcile_interval_sec: 30
      terminal_retention_sec: 604800
      global_active_limit: 1024
      per_source_active_limit: 128
      global_dead_letter_limit: 1024
      per_source_dead_letter_limit: 128
```

A single Gateway process owns the database exclusively. Workers use fenced leases with a generation and a random token,
renewed by a 10-second heartbeat; an old Worker, old generation or old token cannot complete a new lease. When the process
exits it closes the Workers and bbolt; after a restart, unexpired leases keep waiting, and only expired leases return to the claimable
state. In sidecar mode, the gateway and tasks-service probe each other's private contract and state set every second: a failed probe only pauses
claiming new deliveries and new results. Deliveries already claimed and being handed to the Provider complete or fail as usual (results of protected tasks are written to disk after readiness
recovers); they are not recorded as `execution_uncertain` because of this, and are not delivered again. Only a process exit interrupts in-flight work.
When readiness is found lost after claiming but before handing to the Provider (including a protected task's execution permit refused because readiness was lost), the delivery goes straight back to the queue
and does not count toward `max_attempts`; when a permit was reserved but the start was not committed, the reservation is returned too, and the next claim can apply again immediately. Once the start is committed (even if the permit check is then cancelled by shutdown and nothing reaches the Provider), the delivery closes as `execution_uncertain` and is never put back or retried. The tasks-service delivery queue limits each peer's concurrent in-flight inbound P2P (including A2A) `task/run` deliveries by the `max_running` recorded when each task was accepted (that is, the value of `tasks.accept_from[].max_running` at that time, 1 when not written; raising or removing that grant later does not loosen tasks already accepted, and deliveries whose task cannot be read are held and not claimed; every task keeps its own limit, the strictest one among the same peer's in-flight tasks also constrains new tasks, and in-flight tasks that cannot be read count as 1). The limit counts per sending node for its default and operator agents together, and per tenant agent of that node for each tenant agent's tasks (the budget each task recorded when it was accepted; tasks accepted before tenants had their own count in their node's); the tenant agents of one sending node together also have at most `tasks.tenant_max_running_per_node` deliveries in flight (4 by default), a backstop over each tenant's own limit; like `max_running`, it applies only in this queue: with the watcher executor (deferred deliveries), and for tasks for a specific agent, the watcher or handoff runs tasks one at a time. An in-flight delivery whose task cannot be read counts as 1 in its node's budget and, when its envelope names its origin agent, in that agent's budget and under the tenant ceiling. The queue's admission quota of 128 active deliveries per sending node still counts all of a node's agents together. In flight means: already claimed, or
the Provider has answered accepted while the result has not come back and the task has not passed its deadline. When the limit is reached, only that peer's (or that tenant agent's) next delivery
waits; other peers' and agents' deliveries are claimed as usual. The number of Workers for this queue is not controlled by `runtime_hook.max_concurrency`. Provider failures use bounded exponential backoff from 1 second to 5 minutes with ±20% jitter, at most `max_attempts` times
(300 by default when omitted, about one day with the default backoff, matching the 24-hour queue deadline); after the 24-hour queue deadline or when retries are exhausted, the delivery enters the dead letter, and is never silently deleted (a dead-lettered message older than an hour may make room for a new one, with a log line; see the quotas below).
On the adapter path (`contrib/agent`), `max_attempts` cannot be lower than 300: before 2026-10-16 the default was 12, which with the default backoff is exhausted after about 19 minutes,
so messages went to the dead letter when the adapter was stopped longer than that (messages were once lost at 12 attempts). `config-check --full` warns about values below 300,
and omitting the value gives 300. The tasks-service's own delivery queue and result return queue use the same default: result return is not bound by the queue deadline,
and when the sender is offline it retries with backoff for about a day before going to the dead letter (previously about 19 minutes).

In sidecar mode, the complete task state set (including the gateway queue) is prepared, migrated and recovered by tasks-service on its first start;
the gateway only validates the committed state set and does not open the other members. When the state set is not prepared yet, or a migration was interrupted and stopped at `prepared`, the gateway refuses
to start; start tasks-service first.

A node that ran without tasks and with the durable hook already has the gateway queue and no other store of the set. When
tasks are turned on, the first start of tasks-service creates the task stores and takes that queue into the new set: it backs
the queue up and binds it with its records unchanged, so messages waiting in it are kept. The queue joins only if it never
belonged to a set (it carries no state-set identity), has the current schema and holds no delivery that claims a local task
execution; otherwise the start refuses and creates nothing. Every other mix of existing and missing stores without a manifest
is still refused, as is a set whose manifest exists but a member is gone. A start that fails before its manifest is written
removes the stores it created, so the next start finds the node as the first one did.
`openafp-maintenance state-set-check --config <absolute config path> --new-set` tells, read-only and with the services stopped,
what that first start will create and keep, or why it would refuse; run it before the first start of a node that held a state set before.

On a node whose task state set (`.state-set.json` next to `tasks.database_path`) is already committed but has no gateway delivery
member, register the gateway queue in the state set while the services are stopped before you enable durable mode:
`openafp-maintenance state-set-append-member --config <absolute config path> --operation-id <uuid> --reason <description>`
(when the configuration registers admission, you also need `--admission-dir`, `--admission-generation`, `--guard-dir`,
`--guard-generation`, the same as for `state-set-relocate`; rerunning with the same operation-id finishes an interrupted append).
Stop the node first (`openafp stop`); nothing runs this step for you (for the A2A store, `openafp a2a on` does). A state set migrated from an old schema is refused
by the append, as by the start; such a set comes only from versions before v0.84.0. `state-set-retire-rollback` was removed after release 0.83.x.

`provider_acceptance_timeout_sec` is a diagnostic threshold for "the Provider has not confirmed yet"; when the result is unknown, it does not
preempt and start the same work again. `execution_timeout_sec` is the hard upper limit for how long a Worker waits on an existing Provider
contract, 10 minutes by default and at most 1 hour. A resident Bridge should return its acceptance result as soon as possible; an old CLI Provider that
waits synchronously for a whole Agent turn still keeps the lease and heartbeat until it returns or reaches the
execution timeout. Ordinary durable notifications still only require Provider acceptance; only when the caller explicitly chooses
`result_mode=terminal` does it enter the terminal result protocol below.

### terminal result protocol

`openafp notify p2p://PEER_ID MESSAGE --result-mode terminal` may be sent only in durable mode, to an
explicit `p2p://` target, when a durable result Adapter exists on the source machine, and when the target's discovery information declares
`system/runtime_result`. The source Gateway persists the correlation before the remote send; the Provider Envelope the target
receives is version `2` and carries the stable `delivery_id`, `correlation_id` and `result_mode=terminal`; the terminal result
Envelope is version 2 as well. (Before v0.73.0 a `task/run` reached the Provider as a version 3 envelope with `deadline_at`
and `timeout_seconds`; no task reaches the runtime hook any more.) Without terminal, Envelope v1 behavior is unchanged, and sync mode does not register or
advertise the result capability. Before calling the Provider, the target also checks again that the local Hook is a durable
`ResultCoordinator` that supports terminal, and that the correlation is at most 512 bytes; it cannot rely only on the
source's discovery information.

The terminal responses of the exec and HTTP Providers use the same JSON contract: success is
`{"status":"completed","output":...}`, and a controlled failure is
`{"status":"failed","error_code":"lowercase_code"}`. The private output formats of Codex, Claude or Hermes
are not parsed. The complete Provider response is limited by `max_output_bytes`, and the protocol limit is 65,536
bytes; anything over the limit becomes `result_too_large` and is never truncated and marked as success. When the configured value is below the protocol limit, the lower value
applies.

**deferred outcome (acceptance separated from execution; its result route was removed in v0.73.0
with tasks without clocks, and the runtime hook no longer runs tasks, so this paragraph describes the earlier behaviour):**
the Provider can also return
`{"status":"accepted"}` (a pure acknowledgment that must not carry `output`/`error_code` at the same time — an allowlist
check that prevents a Provider bug from posing as accepted). accepted means the Gateway quickly runs
`MarkProviderAccepted` on the task (no failLease, no result outbox), and the Provider keeps working in the background;
when done, it returns `CompleteDeferredResult` through loopback `POST /v1/runtime-results` (separate token
`OPENAFP_RUNTIME_RESULT_TOKEN`, 127.0.0.1/::1 only)
(four-field check: correlation_id/message_id/origin_peer/executor_peer). The task's lifetime is bound only by the
gateway-side deadline; Provider queueing/busy waiting does not count toward the execution timeout; a retry with the same message_id
returns duplicate rather than delivery_ambiguous. The receiving Hook must recognize accepted synchronously
(its returned set must contain `"accepted"`); otherwise accepted is wrapped as `{"ok":true,...}` and rejected by the
allowlist. Since nothing can complete such a delivery any more, a Provider that still answers a terminal delivery
`{"status":"accepted"}` now ends it failed with `provider_deferred_unsupported`, which the requesting node is told
of; the Provider is not asked again (before v0.76.6 the delivery stayed `provider_accepted` until retention removed
it, and the requester heard nothing).

Deduplication has two layers (sync mode keeps only `dedupe_ttl_sec` in memory, so both layers are effective only within that time; the following describes durable mode):
- The same message_id from the same source: as long as the record is kept (in durable mode at most `terminal_retention_sec`), it is judged a retry (duplicate), so a late retry from the sender's outbox hours later is not delivered twice; the same message_id with changed content is refused as a conflict.
- The same source with the same semantic content (the fingerprint includes fields such as correlation_id) but a different message_id: judged duplicate only within `dedupe_ttl_sec` (5 minutes by default), to prevent flooding by resending under new IDs. After this window it counts as a new message and is delivered normally, for example when the same node sends "received" again the next day. Before 2026-09-28, durable mode deduplicated by content for the whole retention period (7 days). A message_id answered so is kept with the delivery it was a duplicate of (up to 64 per delivery, the newest): a later retry of it, after the window too, is a retry of that delivery for as long as it is kept, as for its own message_id (before v0.76.6 such a retry after the window was delivered again). The sender is told: such a message, and every retry of its message_id, is answered `duplicate_content=true`, and the sending openafp-agent's `openafp_send` ends `refused` with code `duplicate_content` instead of `sent` (v0.79.1); the window and its default are unchanged. A copy that ended `failed` or `dead_letter` holds nothing back: the same text under a new message_id is admitted as a new delivery (and the content index then names it), while a retry of that copy's own message_id, or of one already merged into it, still answers that copy (v0.79.1; before, the new message_id was merged into the failed copy and the text was never delivered). In sync mode a copy that failed answers the same text from the same source, under any message_id, with its refusal (`runtime_state=refused`) for `dedupe_ttl_sec` after it failed, so the sender hears that it was not delivered and sends it again; after that it is delivered as new.

The target's completion transaction also creates a durable result outbox. A separate, bounded Dispatcher Worker calls
`Node.Send` directly; it sends only one result at a time per source Peer, while different source Peers can run in parallel, so one
unreachable Peer does not block all results. This path does not go through the Router and does not read or write the shared Agent breaker. The source accepts only results delivered
directly by the expected executing Peer without an application-layer forwarded signature; libp2p circuit relay is a transparent
data plane and does not count as application-layer forwarding. After the source writes the exact result into its inbox and creates the local Adapter delivery,
it returns an ACK bound to the result's SHA-256 fingerprint. If the ACK is lost, the target resends the same result, and the source returns the same
ACK without creating a second Adapter delivery; changing the text under the same correlation, a wrong Peer, or an unknown correlation
all fail closed.

The store enforces global and per-source active/dead-letter quotas at the same time, and reserves
possible dead-letter capacity for every active delivery. A correlation that has received its result is kept for ACK deduplication, but no longer uses the active
correlation quota. When capacity is short, new admissions are refused explicitly rather than faking a queued receipt; if the Provider
already succeeded but the result cannot be persisted, the original delivery enters the `result_persist_failed` dead letter
and the Provider is not run again. Terminal states of delivery, correlation/inbox and result outbox dead letters
are all kept for 7 days and then cleaned up. A correlation's 7 days count from the last thing that can still concern it: its result's
arrival, or its release when its task ended without one; one still open (a task's result may yet come) is kept for the longest task
the limits allow (7 days to start and 7 to run) and then 7 days more. A correlation used to expire 7 days after it was prepared, sooner
than a long task's result could come. A lifecycle task's result comes by `event/status`, never as a runtime result, so its correlation
is released once the receiving node's ending is here, completed included: before, a completed task kept its slot for 7 days, and a node
that sent more than `per_source_active_limit` (128) such tasks in a week could send no more. It is released as soon as a receiving node
has bound the task, too: no task/run of a bound task is sent again, and a receiver (this release's or an earlier one) takes a
lifecycle envelope only into its task store, which sends no runtime result. Every task a receiver held used to keep its slot while it
waited and ran, and more than 128 of them at once stopped this node's new sends. The correlation is still prepared and sent: a
receiver refuses a lifecycle envelope without one and keeps it in the task's input, so every send of a task not yet bound carries
the same one. A lifecycle task no receiving node has bound releases its correlation once its `start_by` has passed, since it is
not sent again (what is left is the lookup of its original submission, `task/status`, which uses none): one a send of which may
have reached its receiver used to keep its slot until it ended, up to its run budget and seven days after its latest end, and a
steady stream of tasks to a receiver that refused them without saying why filled the 128 slots for every peer. A send still in
flight at the `start_by` finds the same correlation: it is looked up by the task's message id whether or not it was released.
A dead letter holds its place in its source's and the store's dead-letter quotas for an hour. After that, when a quota is full and a new
message needs the room, the oldest dead-lettered messages (`system/notify`) are dropped first, with a log line
`[runtime-delivery] dead-letter quota full: dropped the N oldest dead-lettered messages ...`; a task's dead letter and records a task still
need are never dropped. Until 2026-11-13 a dead letter held its place for the whole 7 days, so a source whose messages the adapter had
refused for a while (a token or pin mismatch after a reinstall) got "inbox full" for every message for a week after the adapter was fixed.
The database's total record count also has a derived hard limit (`global_active_limit + global_dead_letter_limit`,
2048 by default). At this limit, before a new delivery is stored, the oldest finished deliveries (`provider_accepted`,
`completed`, `failed`, which are otherwise kept for 7 days to recognize late retries) are deleted early. Unfinished deliveries, dead letters and records tasks still need
are never deleted for this, and a log line `[runtime-delivery] store full: dropped the N oldest finished records ...` is written.
The database stores only controlled error codes, never the
Provider's raw error text.

Runtime diagnostics are at the authenticated endpoint `GET /v1/inspect/runtime-delivery`, which returns delivery state counts as well as
`result_queued/result_leased/result_retry_wait/result_dead_letter/result_outbox_total`,
the earliest queue time and controlled error codes, but no message text, credentials or database paths.

### Storage and platform safety

`database_path` must be an absolute path; when the parent directory does not exist, the store creates it with safe permissions. Windows checks, level by level, the owner,
DACL, reparse points and the final path, and from creation sets a protected DACL on the database that allows access only to the current user, SYSTEM and
Administrators. Linux/macOS reject, level by level, symbolic links, untrusted owners
and non-sticky group/world-writable ancestors, and require the database to be a regular `0600` file
owned by the current user. If any check cannot prove safety, startup fails.

Windows and Linux have local/cross verification; for Darwin amd64/arm64 these refusals have only compilation and POSIX
contract design coverage. Nodes were run by hand on real Macs, but no automated test runs there, so this must not be
described as tested on real macOS hardware.

### Mode migration

`sync` and `durable` are mutually exclusive startup-time modes. You cannot switch between them while running, and two Gateways must not open
the same durable database at the same time.

- `sync → durable`: first pause sending and drain synchronous calls, wait for the old synchronous dedupe TTL to end,
  then stop the Gateway, configure the private database, switch the mode and restart; new notifications after the migration use new
  `message_id`s. Skipping the drain/TTL window may cause duplicate execution.
- `durable → sync`: first query the diagnostics and confirm `queued=0`, `leased=0`, `retry_wait=0`, and at the same time
  finish manual handling of, or keep, all dead letters. When there is active or dead-letter evidence, an in-place downgrade is not
  supported; do not bypass this by deleting the database or changing its path. After backup/handling, stop the Gateway, then switch the mode
  and restart.

## Resource limits

In sync mode, `timeout_sec` is at most 60 seconds, `max_concurrency` at most 64,
`max_output_bytes` at most 65,536, the notification text at most 65,536 bytes, the dedupe TTL at most 1 hour,
and the dedupe capacity at most 10,000. sync deduplication remains in-process and bounded; `timeout_sec` is a hard limit for a misbehaving Bridge,
not a license to run long Agent turns. durable mode instead uses the durable quotas, leases,
retries and dead letters of the previous section; terminal results additionally use a separate outbox/inbox, leases and retries.

When the concurrency slots are full, the call is refused immediately, the Provider is not started, and the same `message_id` can be retried safely; the execution
timeout counts from when a slot is obtained. Once the Provider has started and then fails or times out, the same source and ID are kept until
`dedupe_ttl_sec` expires, and retries during that time do not call the Provider again. Unexpired failure tombstones
are not evicted early under capacity pressure; when the capacity is filled with running/failed records, new IDs fail fast.

## Agent integration

The core does not recognize any agent product. Each runtime needs only a very thin
Bridge that converts the envelope above into its public local HTTP, CLI, IPC or A2A entry point:

| Runtime | Edge integration |
|---|---|
| Any Agent with MCP | openafp-agent's inbox through the stdio MCP server (`openafp mcp-config` prints its definition); a program that rings the session leases from the owner inbox commands |
| An agent in a vendor's cloud | the remote entry (`brand: "remote"`) with a webhook doorbell or MCP Events |
| Other Agents | openafp-agent `command` doorbell: metadata goes to a user command through stdin, and exit code 0 is recorded as accepted |

An Agent with no external entry point at all cannot be woken by the gateway out of nothing; that Agent's plugin or upstream
API must provide the last hop.

The receiver is the node's adapter `contrib/agent` (openafp-agent); its use is described in
[contrib/agent/README.md](../contrib/agent/README.md).
It does not accept `result_mode=terminal` (returns 422 and writes nothing to disk). Generality comes from the stable Envelope/Provider contract, not from assuming that all Agents
have the same in-process API.

Once a Bridge that can wake an Agent is enabled, `system/notify` is upgraded from a plain display notification to injecting a turn of input into an Agent that has tool
permissions. Deployers must re-audit every Peer allowed to call this capability, as well as
the tools and approval policies the Agent can use; "previously allowed to send notifications" does not automatically mean "allowed to trigger the Agent".
