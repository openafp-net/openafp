# Task result recovery and cancellation contract

## Durable application across the two stores

The tasks service owns task state and its runtime-delivery queue. When that queue
accepts a bound result, it commits the result and a `task_result_reconcile` intent
in the same delivery-database transaction. The fingerprint ACK means these are
durable; it does **not** mean the separate task database has already committed.

The sidecar applies intents immediately and on its result-worker cycle. Each pass
handles at most 100 entries and rotates its cursor. An unavailable task store,
missing task, or callback failure keeps the exact intent pending. A confirmed
terminal state or answer conflict moves the immutable result and fingerprint to
`task_result_conflicts` in one transaction, removing only its active intent.
The task is not overwritten and its result receipt is not marked `task_applied`.
Success removes an active intent only after the task update, with a fingerprint
check. A crash between those writes replays the same idempotent update, not the
command. A completed inbound receipt records `task_applied` so duplicate ACKs do
not recreate already-applied work.

Terminal status events can arrive before results. A later matching result fills
the empty answer without increasing the remote revision. A different answer,
executor, correlation, or terminal state is rejected, not overwritten. Local
inbox completion likewise rejects conflicting terminal replays.

A completed result larger than the origin's `tasks.max_result_bytes` (the
executor allows more) is never stored in the origin's task database. The task
ends as `failed` with reason `result_too_large` instead of staying `running`;
when the executor's terminal event came first, the task keeps that state and
records reason `result_too_large`. The application intent is consumed, and the
origin's log names the task, the result size and the limit.

On each sidecar tick (15 seconds) the executor sends every due status event,
up to 64 a tick and for about ten seconds, peers with a due event taking
turns, each sending its oldest due event; a peer whose delivery fails sends
nothing more in that tick, so one unreachable peer's retries do not hold back
every other peer's events. The sender's outbox works the same
way: each tick makes every due send of an outbound task and every due lookup of
an original submission, up to 64, peers taking turns, each task at most once,
and a peer whose attempt failed gets no more in that tick. It used to make one
attempt per tick for the whole node, the oldest due task's, and stopped at its
failure, so tasks to a receiver that never took them (each due again every few
minutes, and older than any other) held back every other peer's tasks.

The ledger admits at most 1024 pending entries / 64 MiB before accepting another
remote result. Capacity also gates admission of new local task deliveries.
Already-admitted local executions can finish beyond that high-water mark: losing
their result or retrying the command is worse than retaining their completion.
This is not an absolute disk bound. Physical storage failures remain errors.
Pending intents and archived conflicts are not TTL-pruned. Conflicts no longer
consume active admission capacity or retry forever. Their answers remain durable;
there is no automatic discard or speculative task reconstruction. Archived
conflicts consume disk space, not an unlimited in-memory queue. Default archive
budgets are 10,000 entries and 256 MiB of keys plus values; the shared retry/budget
audit budget is 10,000 entries. A new archive entry exceeding either archive
budget is refused without deleting its active intent or any retained answer.
That intent stays in the active ledger, still counts against its 1024-entry /
64 MiB limit, and is retried whenever the result worker's scan window (at most
100 ledger entries per cycle, advancing and wrapping around) reaches it again.
Results scanned after it in the same cycle are still applied: one unarchivable
conflict (or one ledger entry that cannot be cleared) does not hold back
unrelated results, and the cycle reports how many entries it could not finish
together with the first error. If such intents accumulate until the active
ledger itself is full, the node explicitly refuses further returning remote
results and refuses to enqueue new task envelopes (`task/run` or `task-run:`
messages, from any sender) for delivery to the local runtime. A Go executor keeps
a refused result in its durable result outbox, retries it with backoff up to its
attempt limit, then dead-letters it with a log line; `openafp-maintenance
result-redrive` can re-arm it. Nothing is discarded at any step. After the
archive budget is raised (below) and writers resume, the next cycles archive the
retained intents and free the active ledger.

A ledger record that cannot be decoded or validated is different: the cycle
stops at it (fail closed — the ledger is not trusted, so nothing after it is
written) and repeats that on every cycle, so results after it in scan order are
not applied until it is resolved; results before it are applied as usual. The error names the record's key, quoted,
and the check it failed, and points to `task-reconcile-check` (below).
The one-time seeding of the ledger from pre-existing delivery records is fail
closed in the same way: it stops at an undecodable delivery record and retries
there every cycle (reconciling the entries already in the ledger continues), and
the error names that delivery record's key.

To look at the active ledger, stop the state-set writers and run:

```sh
openafp-maintenance task-reconcile-check --db /absolute/delivery.db --state-set-id ID --limit 100
```

It lists every active record in key order: its key (`key_hex` as well when the
key is not UTF-8), its size, whether it `decodes`, whether it is `valid` — the
same checks the reconcile pass applies before trusting a record — and, when
not, the `reason`. A record that decodes also shows its direction, result
identity (correlation, delivery, message, peers, status, error code),
fingerprint and answer size; the answer itself is not listed. The records carry
no age or attempt count: a pending intent is simply retried every cycle. The
`summary` covers the whole ledger on every page: entries and bytes against the
1024-entry / 64 MiB admission limits, and how many records a cycle would stop
at. Follow `next` with `--after CURSOR`; an empty `next` ends the listing. Like
`task-conflicts-check` it opens an existing private database read-only after
checking its epoch, and never creates, repairs or deletes anything. There is
still no command to repair or remove an active record;
`task-conflicts-check` and `task-conflicts-export` cover the archive and audit
buckets.

Completed local executions of the runtime_hook executor (removed in 0.73.0)
were replayed by the runtime-delivery workers before they claimed new work.
Since v0.83.0 a node whose delivery store still holds a delivery bound to
such a local execution, or whose task database still holds its records, does
not start, and its error says how to keep the node on a release that reads
them; there is nothing left to replay.
Physical storage failures still reject writes. A conflict log contains correlation, delivery and
fingerprint, never answer content.

For operator diagnosis, stop the state-set writers and inspect the delivery DB:

```sh
openafp-maintenance task-conflicts-check --db /absolute/delivery.db --state-set-id ID --limit 100
```

The output includes **sensitive task answers**. Keep it private. Follow `next`
with `--after CURSOR` for the next page; an empty `next` ends the listing.
This opens an existing private database read-only and validates its epoch and
every returned fingerprint. It neither creates a database nor retries anything.
The `stats` member reports archive counts/bytes, active count, retry audit
counts/bytes, budgets and `ok`/`warning`/`full` status. The sidecar's authenticated
loopback `GET /v1/tasks/conflict-stats` returns these aggregates **without answers
or per-task identifiers**. Use the existing sidecar proxy-auth credentials;
this does not add a public gateway route or a new authentication bypass.
Monitor `status != ok`; 80% usage warns before the hard limit. The result-worker
cycle logs status transitions (including recovery), not every unchanged poll.
Statistics scan the retained buckets; this is not an O(1) metric or a guarantee
that an external alerting system has been configured.

Before reviewing a capacity increase, preserve a private, read-only export:

```sh
openafp-maintenance task-conflicts-export --db /absolute/delivery.db --state-set-id ID \
  --destination /private/existing-directory/new-conflicts.jsonl
```

Stop writers first, as for inspection. The destination parent must satisfy the
private-store ownership/ACL checks; the command creates a new private file,
never overwrites one, and returns its SHA-256 only after syncing the file. JSONL
contains a format/epoch/statistics header, complete conflict records, and all
retry/budget audit receipts from one read transaction. The export is written to
a private staging file beside the destination (`.NAME.tmp-*`) and appears at the
destination only once it is complete and flushed, so a failed or interrupted
export leaves nothing there and can be run again with the same destination; an
interrupted process can leave its staging file, which you can delete. On a file
system without hard links the complete file is copied into a new destination
instead, and an interruption during that copy can still leave part of it there,
without a success receipt.
Retain the verified export securely. It includes sensitive answers and operator
information; it is evidence, not a replacement for a complete state-set backup.
Export **does not remove or mutate** any database records.

After inspecting causes, available disk, and the stopped-world state-set backup,
an authorized local operator can explicitly revise retention budgets:

```sh
openafp-maintenance task-conflicts-budget --db /absolute/delivery.db --state-set-id ID \
  --admission-dir /absolute/admission --admission-generation N \
  --guard-dir /absolute/guard --guard-generation N \
  --operation-id UUID --archive-entries 20000 --archive-bytes 536870912 \
  --audit-entries 20000 --reason "reviewed capacity and private export reference"
```

All three budgets are explicit: entry/audit limits are 1..1,000,000 and archive
bytes 1..4 GiB. They cannot be below retained usage, including the new audit
receipt. Existing oversize archives are preserved, not retroactively pruned.
The command requires the same drain/guard/epoch checks as retry, records old and
new budgets plus operator/UUID, and leaves the guard locked. An identical old
operation UUID remains a no-op even after a newer budget change. Different
requests under that UUID are rejected. This provides a non-destructive way past
the former fixed 10,000-receipt ceiling; old retry UUIDs stay idempotent even at
capacity. A new retry request is bounded to 4096 encoded bytes.

`--archive-bytes` budgets archive keys plus values only. Audit receipts are
bounded by `--audit-entries` alone: `retry_bytes` in `stats` reports their size
but is not compared with any budget. A retry receipt is its request (at most
4096 bytes) plus a small fixed envelope (operator ID and timestamp); a budget
receipt is smaller. Plan roughly 4.5 KiB of disk per allowed audit entry on top
of the archive budget — about 4.3 GiB at the 1,000,000 maximum.

Audit receipts are append-only and every new (not replayed) retry or budget
revision adds one. The
audit limit cannot exceed 1,000,000 and a revision must leave room for its own
receipt, so once 1,000,000 receipts are retained **no budget can be revised
again** (archive entries, archive bytes or audit), and retries are refused.
There is no supported audit compaction: receipts are what keep old operation
UUIDs from executing twice, so deleting them is not a remedy. With a 1,000,000
audit limit, treat `retry_entries` passing 80% of it as the end of the store's
revisable life and escalate for a design decision before the limit is reached.

Retention is intentionally non-destructive: no TTL, bulk deletion or payload
stripping. Archive records prevent duplicate reactivation; audit receipts prevent
old operations executing twice. Budgets are logical admission limits, **not** a
physical DB-file/disk bound: bbolt pages, other buckets, already-admitted results
and exports also consume space. Raising a budget does not recover disk or resolve
a contradictory terminal state. At the maximum or without disk headroom, keep
the failure explicit and retain evidence; do not hand-edit/delete either bucket.

After independently resolving the cause, a local operator may explicitly retry
one application (not execution or network delivery):

```sh
openafp-maintenance task-conflict-retry --db /absolute/delivery.db --state-set-id ID \
  --admission-dir /absolute/admission --admission-generation N \
  --guard-dir /absolute/guard --guard-generation N \
  --operation-id UUID --correlation-id ID --delivery-id ID --fingerprint SHA256 \
  --outbound=true --reason "local evidence reference"
```

Specify `--outbound=true` for an outbound result or `--outbound=false` for inbox;
omitting direction is rejected before opening maintenance controls. This requires drained admission,
locked guard coverage, an exact result binding, a private stopped database and
the expected epoch. It records the operator and UUID, checks active capacity,
and atomically moves the unchanged result back to the active ledger. Repeating
the same UUID is a no-op; different content under that UUID is rejected. The
normal worker applies it after restart. A still-conflicting task is archived
again, never overwritten. There is deliberately no force-success/delete switch.
Do not use this command to bypass an unresolved contradictory terminal state.

On first activation, a bounded persistent cursor seeds intents only from retained
delivery records: accepted results need their exact matching inbox fingerprint;
local results need a retained terminal outcome. Pruned payloads cannot be
reconstructed. Seeding and retry do not extend the network delivery retry budget.
Gateway notification-only queues do not enable this task application ledger.
`tasks.mode: embedded` is rejected; tasks-service is the only supported task host.

The reconcile, conflict and audited retry buckets are additive to delivery schema 3. Older binaries ignore them, so
binary-only downgrades do not preserve this recovery guarantee. Follow the
stopped-world, paired program/data recovery contract in
[CONTROLLED_RECOVERY.md](CONTROLLED_RECOVERY.md).

## Live task validation

Every live validation still checks bbolt structure and hashes the complete
transaction content: bucket names, sequences, keys and values, including nested
buckets. Only a successful deep semantic check may populate the cached digest
and epoch. An identical digest and epoch can skip repeated JSON/semantic work.
Any change, read error, validation failure, different epoch, or reopen requires
deep validation again. Hashing and semantic checks share one read transaction.

There is no TTL, skipped validation interval, or claim that this is O(1). It is
still a whole-content scan; a frequently modified database still needs deep
validation. The optimization applies to the tasks member, not all state members.

The cache assumes that a change to logical data changes the hashed transaction
content (apart from a SHA-256 collision). Physical structure is checked separately;
this is not a hash of unused database pages. Fingerprint/read failures reject
readiness rather than reuse a successful cache entry. The compatibility loop
retains its one-second ticker. Detection is at the next completed validation,
including the remaining current loop, any probe/reconciliation delay, up to one
tick and the next scan. There is no hard one-second upper bound under blocked
I/O or scheduling, just as before; no extra cache TTL is introduced.

## Process cancellation

For AFP script, built-in exec, runtime-hook exec and Watcher, a clean parent exit remains successful
when `WaitDelay` closes inherited output pipes. The captured answer is retained,
but `truncated=true` warns that output completeness is unproven, even below the
byte-size cap. This does not turn a nonzero exit or cancellation into success.
The flag is conservative: a child may merely hold a pipe without writing more.
Runtime-hook exec preserves a valid completed output object and sets its
`truncated` field to true. Scalar/array/null output is wrapped as
`{"content": ORIGINAL_VALUE, "truncated": true}`. Watcher uses that wrapper for
its captured text. Only the inherited-pipe timeout path changes output shape;
normal completed results keep their original shape. The outer result version,
identity binding and status do not change. Invalid/incomplete terminal JSON,
nonzero exit and cancellation remain failures. Metadata participates in existing
output/body budgets and fingerprints, and survives the normal durable result
spool/retry; it cannot be added outside those budget checks.

Watcher, runtime-hook exec and bounded local command handlers start commands in
an owned process group. On Windows, creation is suspended until assignment to a
kill-on-close Job Object, then resumed. Cancellation kills the job and queries
active-process accounting. On supported Unix systems, commands start in a new
process group. On Linux a task's command also runs as a child subreaper
(`PR_SET_CHILD_SUBREAPER`, set by a copy of the starting program that then
executes the command in its own place), so a descendant whose parent exits,
a double fork into a session of its own included, is adopted by the command
instead of init. On Linux and macOS the cancellation first stops (SIGSTOP) the
group and every descendant still linked to one of its processes by its parent,
a command moved to a session of its own included, reading the process table
(`/proc`, `sysctl`) until nothing new appears, and then kills them all. On
Linux the stop is confirmed only when that walk was complete (the command was
still alive and a child subreaper while it was walked) and every process it
reached and the group are gone; a command that had already exited may have
left processes with init, which no walk finds. Stop confirmation is bounded to
two seconds; failure to confirm is returned as an error, and the Watcher then
reports the execution `interrupted`, its stop unproven (outcome pending in the
task store), never as the proven stop or a failure. The other BSDs (not a
release target) kill the group only and report every stop unproven.

A dead watcher leaves no task running unsupervised when it runs as a node
service: when the service's main process exits, crashes or is stopped, its
tree goes with it, on Linux through systemd's control group, on Windows through
`openafp-launch`'s nested job objects. On macOS, and on a Linux node that runs
without a service manager (under detached launchers), the launcher starts the
service as the leader of a session of its own, which the task groups started in
it cannot leave, and kills that session the same way, descendants that left it
included while their parent is alive. On such a Linux node what a program of
the service's own process group started in a session of its own is not part of
that tree: another component's launcher, which `openafp start` started. The
macOS code of this was run by hand on a Mac (v0.94.1, 2026-12-24: a cancelled
task and a killed watcher); no automated test runs it there. A launcher that is
killed itself kills nothing: on those two systems the service it ran sees that
within seconds and ends by its own shutdown.

Watcher polls its authenticated task detail once per second (two-second request
budget). Only a terminal state or a cancel request (`cancel_requested`) for the
same task, delivery, correlation and a non-older revision cancels its
execution; a cancel request counts as the sender's cancel, whose stop is
reported. The reconcile pass (every 30 seconds) passes a cancel request on to a
command or live session it runs too, and a serve started for a task already in
`cancel_requested` is told at once, so a cancel whose WebSocket event was
missed still arrives. A failed read or unrelated event is not cancellation
authority. A remote `task/cancel` from the task's origin moves a started
inbox task to `cancel_requested` in the executor's store (one not yet started
ends `cancelled` at once), which is what this watch sees; the stop the run then
reports (`stopped`) ends the task `cancelled`, and that ending goes back to the
origin as the task's last event.

Clean parent exit preserves the existing bounded inherited-pipe behavior and
does not kill intentional background descendants. Windows releases kill-on-close
on that successful path. Unix process groups are **not** a hostile-code sandbox:
`setsid`, shared-user privileges and supervisor crashes need stronger isolation.
Unsupported platforms fail before command execution. Cancellation cannot undo
effects that occurred before termination, and task state alone is not proof of
remote OS process termination.

## Behavior changes

| Before | Now | Compatibility |
|---|---|---|
| Accepted result callback failure could leave task state stale indefinitely | Durable, idempotent local replay after restart | ACK is durable receipt, not a two-database atomic commit |
| Terminal event before answer discarded the answer | Matching late answer attaches without revision inflation | Conflicting terminal data is explicitly rejected |
| Every unchanged task validation repeated JSON semantic scans | Content/epoch cache skips only unchanged semantic work | Structure and bytes checked every time |
| Cancellation killed only the parent | Owned job/process group termination with bounded confirmation | Normal clean exit and finite inherited-pipe output preserved |
| Windows deploy tests guessed the Bash mount from Windows `os.Stat` | Selected shell converts its own paths; native Git Bash preferred | Real positive cases and exact negative diagnostics remain required |
| Runtime-hook/Watcher clean inherited-pipe timeout had no completeness signal | Preserve success and captured answer with `truncated=true` | Only this incomplete-output path may wrap a scalar/array |
| Conflict archive grew without a logical limit and fixed audit ceiling had no controlled adjustment | Bounded archive, authenticated aggregate status, private export, guarded audited budget revision | No deletion, no task overwrite, no automatic growth or cleanup |
| An unarchivable conflict (archive full) or an uncleared ledger entry aborted the reconcile cycle, so unrelated results in the same scan window were never applied | The cycle continues with the remaining entries and reports how many it could not finish plus the first error | The failing intent stays active and the error stays visible; nothing is skipped or discarded |
| One failing local-completion replay stopped the replay of every pending completion after it | Each pending completion is replayed on its own; the count and first delivery ID are reported | Workers still replay before claiming new work, so a permanently failing completion still blocks new deliveries (kept deliberately) |

These are local implementation guarantees, not evidence that every brand,
platform, deployed node, or audit coverage cell has been validated.
