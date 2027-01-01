# Controlled recovery and CLI credentials

> 中文说明（恢复边界摘要）：[CONTROLLED_RECOVERY_CN.md](CONTROLLED_RECOVERY_CN.md)

These are local operator tools, not remote capabilities or permission to operate
another node. No deployment, repair or recovery runs automatically.

## Execution uncertainty

Since v0.73.0 every task the Watcher runs has clocks, and each start is the task
store's start grant (`docs/TASK_LIFECYCLE.md`). A command-line execution keeps its
record in `result_spool_dir/lifecycle/` from the grant until its report, holding a
per-task OS lock (256 fixed stripes); a Watcher started after a crash finds the
record and reports the execution interrupted (the store then keeps it outcome
pending until the report window ends, and sends it to manual review without a
report; meanwhile it no longer holds its Agent's session slot, so the Agent's next
task can start, and keeps a deploy target excluded, through its manual review too
until the owner resolves it), and never runs the command
again. A live-session task is resumed by the
next handoff serve from the records in the handoff directory. The task store
decides every ending; nothing is decided from a local journal.

The start-decision journal of tasks without clocks (`result_spool_dir/executions`)
and their result spool (`result_spool_dir/*.json`) are no longer written or read.
The Watcher counts leftover result files in its start log; back them up with the
task database before removing them. Stored tasks without clocks are closed out once
when the tasks service starts (outbound tasks take the state their receiver
recorded; those never started and past their deadline expire; tasks in manual
review stay there), and the deadline sweep ends the rest.

## Single-result redrive

Stop writers and automatic service restarts, drain admission, and enter the
external guard with a **distinct maintenance OS identity**. Inspect the stopped
DB (maximum 100 entries, metadata only, no result bodies):

```text
openafp-maintenance result-outbox-check --db <absolute-delivery-db> --state-set-id <epoch>
openafp-maintenance result-redrive --db <absolute-delivery-db> --state-set-id <epoch> \
  --operation-id <new-uuid> --correlation-id <correlation> --delivery-id <delivery> \
  --fingerprint <original-sha256> --generation <observed-generation> --attempts <1..12> \
  --admission-dir <absolute-dir> --admission-generation <drained-generation> \
  --guard-dir <absolute-dir> --guard-generation <locked-generation> --reason <evidence-reference>
```

Only an exact existing dead letter is eligible. The command preserves payload,
binding and fingerprint, fences old leases and adds finite attempts without
resetting counters. Same operation UUID + same request is a no-op, even after ACK
or exhaustion; changing a request under that UUID is rejected. Receipts retain
OS user ID, time and request, capped at 10,000 without automatic pruning. Never
put secrets in `reason`. No unauthenticated remote endpoint exists.

Guard/admission remain closed; separately validate/authorize release and restart.
The provider/task is never reexecuted and destination ACK/conflict checks are
unchanged. Missing/pruned results cannot be reconstructed. Expired origin
correlations or conflicting terminal results still require reconciliation.
The existing automatic retry schedule and dead-letter retention are unchanged:
this implementation does **not** promise seven days of sending, unlimited retries
or unlimited storage. Invalid files are not created, migrated or repaired.

## Matched recovery bundle

Adjacent migration DB backups are not a full deployment backup. Before upgrade
writes, inventory **all** DB members, installed programs, CLI, watcher/hooks,
configuration, identity, credentials, certificates and service files. Required
roles: `gateway`, `tasks-service`, `config`, `state:tasks`. Include every additional
state member (`state:delivery`, `state:gateway_delivery`, `state:a2a` as applicable).
Companion roles are unique operator-selected names. All sources must exist at
canonical absolute paths; source aliases and symbolic links are rejected.

```json
{
  "version": 1,
  "files": [
    {"role": "state:tasks", "path": "<absolute-tasks-db>"},
    {"role": "state:delivery", "path": "<absolute-delivery-db>"},
    {"role": "gateway", "path": "<installed-gateway>", "installed_digest": "<planned-new-file-sha256>"},
    {"role": "tasks-service", "path": "<installed-sidecar>", "installed_digest": "<planned-new-file-sha256>"},
    {"role": "config", "path": "<installed-config>", "installed_digest": "<planned-config-sha256>"}
  ]
}
```

`installed_digest` is the expected **post-upgrade** companion hash, fixed before
deployment; unchanged files use the current hash. State target hashes come only
from the committed migration manifest, never an operator-supplied replacement
for new-data validation. JSON contains paths/hashes, not credential values.

With all writers/descendants stopped, restart policies disabled, admission drained
and guard locked over sources, inventory and a pre-created private backup directory:

```text
openafp-maintenance recovery-snapshot --inventory <absolute-inventory.json> --inventory-complete \
  --bundle <absolute-backup-directory/recovery.json> \
  --admission-dir <absolute-dir> --admission-generation <drained-generation> \
  --guard-dir <absolute-dir> --guard-generation <locked-generation> --reason <evidence-reference>
```

Snapshot copies/fsyncs files, verifies hashes, preserves OS file security and
publishes the bundle last. Existing bundles/backups are not overwritten. A bundle
reported as in place despite a write error keeps its backups. Verify
free space first. `--inventory-complete` is an operator acknowledgment, not an
automatic proof of completeness for unknown plugins. Keep the maintenance binary
outside paths to be replaced. For a committed migration, in the same stopped window:

```text
openafp-maintenance state-set-rollback --manifest <absolute-state-set.json> \
  --state-set-id <exact-epoch> --bundle <absolute-backup-directory/recovery.json> \
  --admission-dir <absolute-dir> --admission-generation <drained-generation> \
  --guard-dir <absolute-dir> --guard-generation <locked-generation> --reason <evidence-reference>
```

All DBs must still match migration target hashes/schema/epoch and relations; every
member must be in the bundle with its pre-upgrade source hash. All companions
must match planned installed hashes. New DB writes (including background writes),
changed config, wrong identity, missing members or bad backups reject **before
any live replacement**. There is no force option, reverse migration, removal of
new records or automatic corruption repair. Diagnose/reconcile instead.

Each replacement is atomic, **not the whole multi-file operation**. A crash or I/O
failure during replacement leaves a mixed set: keep services stopped and the guard
locked, keep the bundle and manifest, and run the same command again (same
manifest, epoch and bundle). Before its first replacement the rollback writes
`<manifest>.rollback.json`; with that record a rerun takes each DB and companion
that is back at its source hash as restored, requires every other one to still
match its migration target or planned installed hash, and restores the rest. A
file that matches neither is refused before any replacement: reconcile it offline.
A rollback that fails before its first replacement leaves no record. Success
restores source-schema DBs and companions, then removes the upgraded manifest.
No success or failure starts services, resumes admission or releases the guard.
Revalidate external guard authorization for exact old binary hashes before release.
External effects, arbitrary ACL changes, new/deleted installation files and
uncommitted partial migration rollback are outside this command's scope.
The deployment script does not automatically inventory or invoke these tools;
use the explicit sequence, not an assumed one-click recovery.

## Retired migration rollback

`openafp-maintenance state-set-retire-rollback` was removed after release 0.83.x
(v0.84.0), with the readers of state sets migrated from the legacy stores. It now
answers with one line naming 0.83.x's program. This release refuses a state set
that still records that migration, retired (manifest version 2) or not:
`state-set-rollback` refuses it before anything is prepared or changed, and the
node does not start. Such a set comes only
from versions before v0.84.0.
A re-baselined set has no migration to roll back: its backups are copies of the
current stores.

## Corruption

`state-set-check --config <absolute-config> --state-set-id <epoch>` verifies the
known state set offline. `task-db-check --db <absolute-tasks-db> --state-set-id
<epoch>` adds bounded record diagnostics. Both remain read-only, not permission
to repair/resume. Preserve originals; do not fabricate authorization/results,
skip bad rows or delete/replace a bad DB automatically.

Before any set exists, `state-set-check --config <absolute-config> --new-set`
tells, just as read-only, what the tasks-service's first start creates and what
existing stores it binds unchanged, or why that start refuses. The one store a
new set takes in as it is, next to stores it creates, is the gateway's runtime
hook queue of a node that ran without tasks, and only one that never belonged
to a set. A queue carrying the identity of a set whose manifest is gone, task
databases without their manifest, or a committed set missing a member stay
refused: restore the matching files, or move the existing ones aside so a new
set starts without their data. Task databases beside a queue that never
belonged to a set: move only the task databases aside, and keep the queue,
which the new set takes in with the messages waiting in it.

## CLI token file

`OPENAFP_TOKEN_FILE` names an absolute file with one printable non-space ASCII
token, at most 4 KiB, optionally ending in LF/CRLF. The CLI reads it per request,
never copies it into the environment or prints its value. Nonempty `OPENAFP_TOKEN`
and `OPENAFP_TOKEN_FILE` together cause rejection before networking. Invalid or
missing files never fall back to anonymous access; TLS checks and the prohibition
on sending credentials over non-loopback HTTP remain intact.
CLI requests also refuse HTTP redirects, preventing a trusted HTTPS endpoint
from moving its authenticated request to HTTP or another endpoint.

Unix: current-user owner, one hard link, no group/other permissions (0600/0400).
Windows: current-user owner, one non-reparse file, protected non-inherited DACL
allowing only owner/SYSTEM/Administrators, with owner read access. Permissions are
validated, never automatically changed. They **cannot isolate other processes
using the same OS user**, or privileged Administrator/root.

Switching order: owner creates/protects the file; in a private validation process
clear that process's old `OPENAFP_TOKEN` and set `OPENAFP_TOKEN_FILE`; verify a
harmless authorized CLI request; only then remove obsolete global token injection.
Do not set both and assume precedence or restore credentials to untrusted children.

## Before deployment

- Reconcile old in-flight work; retain durable journal/spool paths and avoid
  multiple runners with separate evidence directories.
- Verify complete backups, matched hashes, distinct identities, guard/admission
  generations, free disk space and stopped restart policies.
- Validate token-file access before removing the old credential source.
- Check the running version once afterwards (`openafp status --check`). A health response alone does not establish business readiness.
