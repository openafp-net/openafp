# Maintenance Controls

> 中文说明（摘要）：[MAINTENANCE_CONTROLS_CN.md](MAINTENANCE_CONTROLS_CN.md)

See [Controlled recovery](CONTROLLED_RECOVERY.md) for execution uncertainty,
single-result redrive, matched recovery bundles and private CLI token files.

The controls are opt-in and disabled when `operational.admission_dir` is empty.
They do not change trust, task ownership, result authentication, or ordinary
product capabilities.

`openafp upgrade` installs `openafp-maintenance` in the node's
`releases/<version>/` directory, not in `bin/`, so it is usually not on `PATH`;
the commands the node prints name it by that full path. The examples below use the
bare name.

## Admission-Only Drain

Initialize a separate control directory once. Initialization is fail closed:

```text
openafp-maintenance admission-init --dir <absolute-control-dir>
```

The command returns the current generation. It never replaces an existing
state; a lock file left without state by an interrupted `admission-init` is
taken over, so rerunning the command completes the initialization. Open
admission with an exact CAS:

```text
openafp-maintenance resume --dir <absolute-control-dir> --generation <generation>
```

Configure the same absolute directory as `operational.admission_dir` for the
gateway and tasks-service (the MCP control plane runs inside tasks-service). A missing, corrupt, or
inaccessible enrolled state prevents startup or new admission; an empty config
preserves the previous behavior.

`openafp restore` empties the setting, and says so, when the folder is not on the computer (or the backup comes from another
system): the restored node then takes work without the guard, also when it was closed at the time of the backup. Copy the folder and set
it again before you rely on it.

Close new work with:

```text
openafp-maintenance drain --dir <absolute-control-dir> --generation <generation>
```

New task creation and new AFP effects are then rejected. Exact task duplicates
that already have a peer-scoped durable receipt remain readable, and existing
status, cancel, event, terminal-result, and ACK paths retain their original
authorization and lifecycle behavior. Pre-barrier admission tickets remain in
the control record after a process crash and keep `quiesced=false`. `status`
lists their IDs and creation metadata. After independently proving that the
owning process and effect are stopped, an operator may reclaim exactly one
orphan under the draining generation:

```text
openafp-maintenance reclaim --dir <absolute-control-dir> \
  --generation <generation> --ticket <ticket-id> \
  --reason <independent-stop-evidence>
```

Reclaim is forbidden while admission is open, records a durable audit entry,
retains the most recent 64 reclaim records, and advances the generation so
stale resume commands fail closed. Export older operational evidence before it
falls outside this bounded control-state history.

The reason is an operator assertion, not automatic liveness proof. Before
reclaiming, independently verify the exact owning PID and start time, executable,
working directory or data root, service/supervisor state, descendants, and the
absence or terminal disposition of the protected effect. A slow or detached
owner can still be alive after appearing idle; reclaiming its ticket would let a
later `Complete` become a no-op. If stop evidence is incomplete or ownership is
uncertain, do not reclaim the ticket and do not resume admission.

`resume` fails while an active ticket remains. Reclaim and resume never run
automatically after a timeout, restart, corrupt state, or missing file.

## Old-Reader Access Guard

The external guard is separate from admission. It protects exact state-set paths
with native ACL/ownership controls under a dedicated maintenance identity and
denies the distinct runtime identity. The control directory must not be inside
the protected application database tree.

Create a guard generation with exact protected paths and exact approved binary
path/digest pairs:

```text
openafp-maintenance guard-init \
  --dir <absolute-guard-dir> \
  --paths <path1;path2;path3> \
  --maintenance-actor <maintenance-os-identity> \
  --runtime-actor <runtime-os-identity> \
  --binaries <absolute-binary-path=sha256>
```

The guarded sequence is:

```text
openafp-maintenance guard-enter --dir <absolute-guard-dir>
openafp-maintenance guard-validate --dir <absolute-guard-dir>
openafp-maintenance guard-authorize --dir <absolute-guard-dir> --binary <exact-path>
openafp-maintenance guard-release --dir <absolute-guard-dir>
```

`guard-authorize` rejects copied paths even when the bytes match and rejects a
changed binary at the approved path. Windows uses a protected DACL with a saved
descriptor; Unix uses saved ownership/mode and changes each configured path to
the maintenance identity with owner-only access. Privileged Administrator/root
break-glass remains outside the guarantee and must be audited separately.

`guard-enter` records the new generation as `locking` before it changes any ACL
or owner, and the saved descriptors (Windows) or owners and modes (Unix), the
record `acl-backup.json`, are written and flushed before the first change: to a
temporary file first, which is then put in place without ever replacing an
existing record, so the record is absent or whole, never partial. If
`guard-enter` stops part-way (a crash, power loss or a failed write), the guard
reports `locking`; the next `guard-enter` or `guard-release` first puts the saved
originals back and only then removes the saved record, and `guard-release` leaves
the guard `released`. Do not delete `acl-backup.json` by hand while the phase is
`locking`: it is the only record of the runtime owner.

When `guard-release` has put the originals back and the new `released` manifest
is in place but the directory flush after its rename fails (Unix), the command
reports the error and does not fence the paths again: the disk already says
`released`. `acl-backup.json` is kept; the next `guard-release` or `guard-enter`
writes and flushes the `released` manifest again and only then removes it. On
Unix the record is removed only once every path it names is back with its
original owner: a path still owned by the maintenance identity is restored from
the record first, and a record that cannot be read is kept with an error.

The command does not stop processes, disable service restart policies, migrate
databases, validate state-set membership, or launch a binary. Operators must
prove all readers/writers and descendants stopped before `guard-enter`, validate
the complete state set before `guard-validate`, and keep admission closed until
post-release health checks finish.

## Retiring migration rollback before adding a member

`openafp-maintenance state-set-retire-rollback` was removed after release 0.83.x
(v0.84.0); it now answers with one line naming 0.83.x's program. A member is
added with `state-set-append-member` (or `openafp a2a on`), with no retirement
first ([operations readiness](OPERATIONS_READINESS.md#5-offline-task-database-diagnostics-no-automatic-repair)). A set migrated from older schemas, retired or not, is refused
by the append, the rollback, the relocation and the start of this release, before
anything changes. Such a set comes only from versions before v0.84.0.

## Relocating a Committed State Set

Normal startup deliberately rejects a committed manifest whose absolute member
paths changed. Use the explicit stopped-world relocation command instead of
copying a migrated directory by hand:

```text
openafp-maintenance state-set-relocate \
  --manifest <absolute-source-manifest> \
  --destination-dir <existing-absolute-destination-directory> \
  --admission-dir <absolute-admission-dir> \
  --admission-generation <drained-generation> \
  --guard-dir <absolute-guard-dir> \
  --guard-generation <locked-generation> \
  --reason <operator-evidence-reference>
```

The command requires admission to be draining and quiesced and the exact guard
generation to be locked over the source files, immutable backups, manifest and
destination directory. It copies live members and rollback backups, preserves
mode/ownership or Windows ACLs, validates schema/epoch/cross-store relations,
and publishes the destination manifest last. The source set remains untouched;
rerunning the same completed or interrupted relocation is idempotent. If it
reports that the destination manifest is in place but writing it reported an
error (on Unix the directory flush after the rename can fail), the copied files
it names are kept; rerun the same command to verify them. Operators
must still stop both services, disable restart loops, verify no listener or DB
owner remains, and keep one old set until the new location passes startup checks.

**Windows.** Relocation, the guarded state-set append and rollback all hand the
files they write from the maintenance identity to the runtime identity. Only the Unix
protector implements that hand-off; on Windows the three commands refuse with
"guarded append is unsupported" before writing any state. Windows does have the
guard itself (`guard-enter`, `guard-validate`, `guard-authorize`, `guard-release`
with the protected DACL above); only these cross-identity hand-offs are missing.
