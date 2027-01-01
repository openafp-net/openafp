# Runtime Topology, Offline Preflight and Read-Only Diagnostics
> 中文版：[OPERATIONS_READINESS_CN.md](OPERATIONS_READINESS_CN.md)

This page matches the current source code; it does not mean that every older release already includes the new commands. New installations and upgrades of existing databases are handled separately. To upgrade an existing database, first stop writes, then make a consistent backup of the whole state set, the configuration and the old artifacts. Never hand a database from the new version directly to an old binary, and never move the member paths of a committed manifest.

## 1. Three roles, not one gateway

| Role | Responsibility | Start condition |
|---|---|---|
| gateway | Networking, authentication, task reverse proxy | The configuration and listener security checks pass; the private contract with the sidecar matches |
| tasks-service | Task database, result queue, executors' start grants | Same absolute configuration path; the private tokens, fixed identity and state-set checks pass |
| watcher executor | Claims and executes tasks, submits results | Notifications go through the runtime hook; tasks always use `tasks.executor: watcher`; never let two consumers execute the same task |

A task-only + watcher node uses `notifications.runtime_hook.enabled: false` and does not need a brand adapter. To deliver notifications into a live session, the runtime hook uses the http provider and points at the node's adapter `contrib/agent` (openafp-agent; `https://` plus `pinned_cert`, which pins the certificate the adapter publishes on every start, see `docs/RUNTIME_HOOKS.md`). Tasks still use `executor: watcher` and are handed to the session through openafp-handoff; see `contrib/agent/README.md`. `openafp init` writes the initialization, credentials and configuration described on this page for you, and `openafp status --check` checks the node end to end.

## 2. Initialization, preflight and startup

The node owner fills in every placeholder. Configuration, certificates, private keys, DBs and spools all use fixed absolute paths. The steps below never add any trust automatically.

1. Get the gateway, tasks-service, CLI and the chosen executor, all of the same version. On Windows use the matching `.exe`.
2. On a first install without an identity, first start the gateway with an initialization configuration that has `tasks.enabled: false` and the runtime hook turned off, and keep a fixed `network.priv_key_path`. Read the identity with `openafp self --gateway <gateway URL from the configuration> --json`, then stop that initialization process normally. An existing node keeps its original private key and identity and is not initialized again. Initializing online uses the configured or default bootstrap nodes and is not an isolated test; when you need isolation, set `network.disable_default_peers: true` and configure only private nodes (on another machine: with a self-host license, [relay-config-manual.md](relay-config-manual.md)).
3. In the production configuration, enable `tasks.enabled: true` and `tasks.mode: sidecar`, and set `tasks.sidecar_port` and absolute paths for the task and delivery databases. The owner of this machine configures inbound `trust`, task `accept_from` and outbound `outbound_delegation` explicitly, each on its own; none of them is inherited as full permission.
4. Inject the credentials from each service's protected environment source; setting only the result token is not enough:

| Environment item | gateway | tasks-service | watcher |
|---|---|---|---|
| `OPENAFP_INTERNAL_TOKEN` | The same private contract token | The same private contract token | Not needed for requests |
| `OPENAFP_RUNTIME_RESULT_TOKEN` | The same result token | The same result token | Written as `result_token` in the protected watcher configuration |
| `OPENAFP_RUNTIME_EXECUTION_TOKEN` | Provide it as the startup checks require | Execution authorization token | `execution_token_env` points to this item |
| `OPENAFP_SELF_PEER` | May hold this machine's identity | The bare Peer ID obtained at initialization; required when `tasks.accept_from` is configured, and startup is refused without it | The watcher configuration's `self_peer` has the same value |

The management token is in `server.auth.token`, and the watcher's `token` corresponds to it. The four tokens must all be different. Do not write node tokens into the global `/etc/environment`, and do not rely on them being passed to brand CLI child processes; the CLI's own login state is provided separately.

5. Run the offline preflight on the target operating system:

```text
openafp config-check /absolute/path/config.yaml --full
```

For an explicitly receive-only node, use `--full --allow-no-outbound`. Without `--full` the command still checks only the YAML and the outbound authorization gate, which keeps the original meaning for deployment scripts. `--full` reuses the actual configuration validators for runtime hook, tasks, operational, outbound, builtin, listener, A2A and MCP, and checks the input and output schemas of script capabilities (`capabilities`) the same way the gateway does at startup. Failures list only the configuration section and never echo values. It does **not** verify environment tokens, certificate file contents, databases, whether scripts are executable, model logins, port usage or external nodes. Success does not mean READY at runtime.

6. Start the sidecar, then the gateway, with the same configuration path. On its first start the sidecar prepares the complete current-format task state set (including recovery of an interrupted current-format preparation). Automatic upgrades from obsolete database schemas are retired, and a committed state set that still records a migration from the legacy stores is refused. A gateway with a durable runtime hook only checks the committed state set, and refuses to start while the state set is not yet prepared or is stuck at `prepared`:

```text
tasks-service --config /absolute/path/config.yaml
openafp-gateway --config /absolute/path/config.yaml
```

Run each command in its own service or terminal: they are long-running processes, not a script that runs in sequence and returns. On Linux use two systemd units, each with its own `EnvironmentFile`, a fixed `WorkingDirectory`, a service account and an absolute `ExecStart`; the environment files must be readable only by administrators and the matching service account. On Windows use the service manager or scheduled tasks to configure, for each of the two processes separately, the absolute program, the arguments, the working directory and an account-private environment; do not write credentials into public start commands or into the machine-wide environment. The install script only installs the artifacts; it does not mean these services are configured.

**Files that contain secrets must be readable only by the service account.** This covers `config.yaml` (`server.auth.token`, `a2a.token`, `mcp.clients[].token`), `watcher.yaml` (`token`, `result_token`), environment files, the node private key that `network.priv_key_path` points to, and TLS private keys. The node tightens the permissions of its own node private key, the task/delivery/A2A databases and their state-set backups (on Windows a protected DACL that allows access only to the current user, SYSTEM and Administrators, on other systems 0600; an existing private key is tightened when it is loaded, and this is logged), but **it does not change configuration files that operators manage**. The one exception is the node folder: when an editor or a tool replaced `config.yaml`, `cli.json`, `agent/config.json` or `env/openafp.env` there, `openafp start` and `openafp init --repair` make the file private again, as long as nobody else could have written it. On Windows, `0600` at file creation has no effect: the file inherits the directory's permissions, so a configuration placed in an ordinary code directory is readable by every user on the machine. Tighten it by hand:

```text
chmod 600 config.yaml watcher.yaml                      # Linux / macOS
icacls config.yaml /inheritance:r /grant:r "${env:USERNAME}:F" "*S-1-5-18:F" "*S-1-5-32-544:F"   # Windows PowerShell
icacls config.yaml /inheritance:r /grant:r "%USERNAME%:F" "*S-1-5-18:F" "*S-1-5-32-544:F"        # Windows Command Prompt
```

Run the same for `watcher.yaml`. `*S-1-5-18` is SYSTEM and `*S-1-5-32-544` the Administrators group, named by
their security identifiers because the names are translated on a Windows in another language;
`%USERNAME%` is the Command Prompt's form only, PowerShell passes it to `icacls` as it is.

7. Check `/health` and the sidecar's `/readyz`, and start the watcher once the latter returns 200. The watcher's `execution_control_url` points to the local sidecar, and its `gateway_url` points to the gateway. The chosen CLI's own login and its workspace permissions must also be ready; `/readyz` does not probe the external watcher, brand models or network-wide connectivity.

## 3. TLS without skipping verification

An example self-signed certificate (it covers only localhost/loopback; a public domain name needs an additional SAN):

```text
openssl req -x509 -newkey rsa:2048 -nodes -keyout localhost.key -out localhost.crt -days 365 -subj "/CN=localhost" -addext "subjectAltName=DNS:localhost,IP:127.0.0.1,IP:::1"
```

The generated private key has no passphrase and must be kept in a protected directory. Set `server.cert_file/key_file` to absolute paths. The CLI's `OPENAFP_GATEWAY_CERT` (on a node made by `openafp init` it is given by `<node>/cli.json`), the watcher's `tls_cert_file` and the adapter's `gateway_cert` point to the trusted certificate; curl uses `--cacert /absolute/path/localhost.crt`, not `-k`. When the gateway listens on a non-loopback address, the current TLS and auth startup checks must pass.

**The private channels on this machine do not use `server.cert_file`:** `server.cert_file/key_file` is used only for HTTPS on the public API (`server.port`). The sidecar (`tasks.sidecar_port`) and the gateway's private listener (`tasks.gateway_private_port`, default 51898) each generate a key in memory on every start and publish their certificates, `tasks-service.loopback.pem` and `gateway.loopback.pem`, in the directory that holds `tasks.database_path` (not writable by others). The gateway, the sidecar, the watcher (`execution_control_pinned_cert`) and the node's own checks re-read the file for every connection they open, and require the peer's certificate to be byte-for-byte identical to it. You do not need to configure a SAN, a chain or a validity period, and you do not need to rotate anything: a process restart switches to a new key. Old certificates left in the directory are harmless. For manual probes use `curl --cacert <that file>`. The optional A2A gRPC listener (`a2a.grpc_listen`) likewise serves only TLS, with the certificate `a2a-grpc.loopback.pem` in the same directory; external gRPC clients pin it or use it as their only root certificate (see `docs/A2A_INTEGRATION.md`).

The Go private loopback clients do not follow HTTP redirects and do not forward private requests through environment proxies. Rotating the public API certificate concerns only the clients of the public API (the `OPENAFP_GATEWAY_CERT` that the CLI trusts or the certificate registered in the node's `cli.json`, the watcher's `tls_cert_file`, and the adapter), not the private channels. The CLI does not read `SSL_CERT_FILE`.

## 4. liveness and readiness

`PORT` and `SIDECAR_PORT` are the node's `server.port` and `tasks.sidecar_port`: `openafp ports` shows them (`openafp init` picks them at random). On Windows a node made by `openafp init` reaches its sidecar over an owner-only named pipe instead of a port, so the two sidecar probes do not apply there; `openafp status` checks it.

```text
curl --fail --cacert /absolute/path/localhost.crt https://127.0.0.1:$PORT/health
curl --fail --cacert /absolute/path/tasks-service.loopback.pem https://127.0.0.1:$SIDECAR_PORT/health
curl --fail --cacert /absolute/path/tasks-service.loopback.pem https://127.0.0.1:$SIDECAR_PORT/readyz
```

The sidecar serves only TLS: on every start it generates a key in memory and publishes the certificate `tasks-service.loopback.pem` in the directory that holds `tasks.database_path`. Verify against that certificate; do not use `-k`. The gateway's private listener (`tasks.gateway_private_port`, default 51898) likewise publishes `gateway.loopback.pem`, which only the sidecar uses; you do not need to probe it by hand.

Ports follow the configuration. `/health=200` only proves that the process is alive. The sidecar's `/readyz` returns 200 or 503 for GET/HEAD, and its public body is only `{"ready":true|false}`. Only a request from a real loopback source with the correct `X-Internal-Token` also gets `reason`, `check_age_ms` and the scope; forwarding headers have no effect, and no paths, identity lists or credentials are returned.

The endpoint only reads the latest state from the existing background loop: it does not open the DB, does not probe the gateway and does not trigger a deep check. Any of the following means not READY: no check has run yet since startup, the check has not been updated for more than 10 seconds, the state set failed, the contract is incompatible, or execution reconciliation or worker startup failed. The private contract protection of the existing task routes is unchanged. READY does not promise that cross-node tasks, external executors and all future requests will succeed.

`/readyz` is a sidecar endpoint and is not in the gateway's task proxy list. Never add it directly to a proxy that injects `X-Internal-Token` automatically; otherwise external anonymous requests could be turned into loopback requests with diagnostic rights. The gateway itself still has only liveness for now; do not call sidecar READY network-wide READY.

## 5. Offline task database diagnostics, no automatic repair

Do not mix up the two delivery databases: `tasks.delivery_db_path` is tasks-service's task delivery database, and `notifications.runtime_hook.durable.database_path` is the gateway's runtime hook message queue. Both are bbolt files (not SQLite; `sqlite3` says not a database when it opens them), and each is opened by a different process. On nodes newly created by `openafp init` they are called `task-delivery.db` and `runtime-delivery.db`. On a node taken over from a manual deployment both may be called `runtime-delivery.db`, just in different directories; these are two independent databases, not a mismatch between the configuration and reality.

In a write-stopped window or on a consistent copy, use the expected state-set identity from the manifest:

```text
openafp-maintenance task-db-check --db /absolute/path/tasks.db --state-set-id <expected-state-set-id>
```

The command opens the existing file read-only: it does not create a database, migrate or write back. When the file is locked it fails clearly after about 1 second instead of waiting forever for a running sidecar. Task record validation errors include `member=tasks bucket=tasks record=...`, with keys and values escaped and length-limited; bodies and results are not output as diagnostics. Other structural errors do not necessarily carry a single task ID.

This command checks only a task database in the current schema and its state-set identity. It does not replace the checks of the delivery database, the gateway delivery database, the manifest and cross-member consistency; an old database is refused, not upgraded automatically. A failure still fails closed: the command does not skip bad records, lift a workers pause, or perform a recovery or rollback. A complete recovery plan has to be defined separately.

The business records of the A2A database use a separate read-only command:

```text
openafp-maintenance a2a-db-check --db /absolute/path/a2a-tasks.db --state-set-id <expected-state-set-id>
```

It likewise opens the file read-only and fails after about 1 second when it is locked. After checking the state-set identity, it reads the task records and the event log one by one (each task's own log since v0.74.0; both layouts while a conversion from the earlier single log is unfinished, each event once), and since v0.74.3 also the submission records (a new A2A task's message, kept until its first snapshot) and the records of which A2A task a client's message became, and reports the records the current version refuses: records that fail to decode, records whose message role is not user/agent (early versions stored any role as is), a submission record without its message, and a client message record without its task or with a key that is no digest. It outputs only counts and record ids (at most 20 of each; a client message record by its key in hex or its task id), not contents, and exits non-zero when such records exist, and also when its report could not be written in full (a full volume, say), whatever the database holds. It does not repair or quarantine anything: rewriting a role could only be guesswork. A2A is off by default; nodes that never enabled A2A do not need to run it.

The complete state set uses another read-only command:

```text
openafp-maintenance state-set-check --config /absolute/path/config.yaml --state-set-id <expected-state-set-id>
```

The configuration file and the tasks/delivery database paths in it must be explicitly absolute, and a separate gateway delivery path must also match the manifest. The command parses the YAML and applies the runtime hook and task defaults the tasks-service applies (an omitted `notifications.runtime_hook.mode` is `durable`, an omitted `durable.database_path` the default queue), for both `--state-set-id` and `--new-set`; the default queue path is that of the user running the command, so run it as the runtime identity. It does not fill in the task or delivery database paths, which must be explicit, and does not initialize or migrate. It checks the committed manifest, the exact member list, the immutable backup digests, every member's current schema and state-set identity, the task/delivery records and the protected execution links. For A2A it checks only the schema and state-set metadata, and does not claim to check all A2A business records. After normal operation, the live files no longer need to equal the TargetDigest from the migration.

You must use a complete, write-stopped set. Do not call separately and casually copied databases a consistent copy, and do not move bound paths and then skip the inventory check. The command opens each member briefly and read-only, fails after about a second of lock contention and names the member, and requires you to stop gateway/tasks-service writes first; it does not stop services, does not retry for the lock and does not modify databases. The check itself holds brief read locks and cannot promise to be completely free of races with a writer that starts at the same time. Passing is only an offline observation: it is not an atomic snapshot of several running databases, and it does not authorize a start, resume, repair or rollback, or lifting a fail-closed state. Structural failures report only the member and the category, and do not print task bodies, results, tokens or raw configuration values; when you need to locate a task record key, use the single-database command above.

Before the sidecar's first start, while no manifest exists yet, the same command with `--new-set` instead of `--state-set-id` tells what that start will do:

```text
openafp-maintenance state-set-check --config /absolute/path/config.yaml --new-set
```

It lists the stores the start creates and the existing ones it backs up and binds unchanged (with the number of runtime deliveries kept), or refuses with the reason the start would give, and writes nothing. On a node that ran without tasks and with the durable runtime hook, the gateway queue is the one store that exists: the start keeps it, with its messages, in the new set, provided it never belonged to another set. Any other mix of existing and missing stores is refused (point the missing paths at the files the node uses, or move the existing ones aside; when the queue is among them, move only the task databases, so the queue and its messages are kept). Stop the gateway first: the command opens the existing stores read-only and fails while one is locked.

A first start that is killed part-way leaves `<tasks.database_path>.state-set.json.new-set.json`, the record of the stores it created. The next start removes exactly those, provided they are unchanged since and no other program has them open, and starts again; this check counts them among the stores the start creates. A store in that record that changed since, or that is open, is refused by name and left as it is. Backup copies a killed start made are removed by the next start too.

On a node whose state set is already committed but has no gateway delivery member yet, to turn on the durable runtime hook you first register the gateway queue in the state set while the services are stopped:

```text
openafp-maintenance state-set-append-member --config /absolute/path/config.yaml --operation-id <uuid> --reason <description>
```

When the configuration registers admission, also add `--admission-dir`, `--admission-generation`, `--guard-dir` and `--guard-generation` (the same as for `state-set-relocate`). After an interruption, rerun with the same operation-id to finish the job. On a node without admission control, `openafp a2a on` runs the append for the A2A store itself, with the node stopped; admission-enrolled nodes retain the separate maintenance-identity sequence. A set migrated from an old schema is refused by the append, as by the start; `state-set-retire-rollback` was removed after release 0.83.x ([maintenance controls](MAINTENANCE_CONTROLS.md#retiring-migration-rollback-before-adding-a-member)).

Turning A2A on for a node whose state set was committed without it works the same way with `--member a2a`: the A2A store (`a2a-tasks.db` beside the task database) joins the set, otherwise the sidecar refuses the set because its inventory names a member the manifest does not list. For the subsequent manual append set `a2a.enabled: true`; on nodes without admission control, `openafp a2a on` does both: it adds the store and then writes the configuration (when the append fails it writes nothing and prints the command). An already listed A2A store needs no append, and stays a member whether A2A is on or off.
