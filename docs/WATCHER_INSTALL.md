# OpenAFP Installation Guide for New Brand Agents (task-only + watcher + MCP)
> 中文版：[WATCHER_INSTALL_CN.md](WATCHER_INSTALL_CN.md)

> This file is the installation guide for the watcher path (task-only + watcher + MCP); it is authoritative for that path's configuration.
> **Capability boundary**: the watcher starts a new official brand CLI process for each task, **without session context, and no person sees the execution**.
> When a task should go into a live session that is in use, the watcher still takes the task and then hands it to the session to claim through the handoff tool `openafp-handoff` (for the configuration, see "Live-session templates" below);
> the runtime hook only delivers messages into the session (notifications, and results coming back for tasks this node sent), not tasks to execute (the node's adapter openafp-agent does not accept task/run, see `RUNTIME_HOOKS.md`).
> How a particular brand's session is woken for a task is a community solution, see [COMMUNITY.md](COMMUNITY.md).
>
> **Setting it up**: install the node with the install line ([QUICKSTART.md](QUICKSTART.md)), then name the workspace the watcher runs tasks for:
> `openafp workspace add <name> --repo <absolute-path> --command <absolute-path of the program> [--arg ARG ...]`
> (the program gets the task's prompt on its standard input; it is any command line you write, see "Templates" below). The first workspace creates `watcher.yaml`, which `openafp start` then runs together with the gateway and the tasks-service (three separate databases, private tokens, one launcher each). A peer that may send tasks into the workspace is named with `openafp peer add <name> p2p://<peer id> --accept-task <workspace>:<mode>`; `openafp peer add --allow-send` is for the peers this node calls. `openafp status --check` and `openafp config-check <node>/config.yaml --full --allow-no-outbound` check the result (`--allow-no-outbound` accepts the empty outbound list of a node that only receives). An upgrade is `openafp upgrade --release <dir>`; it keeps `watcher.yaml`.
> For a live session, the node offers each task to the agent's own session through `openafp-handoff` (below); how the session is woken is a community solution ([COMMUNITY.md](COMMUNITY.md)) or the command and webhook doorbells of `contrib/agent/README.md`. The rest of this document covers the files behind these commands and the reasons behind each item.

- Scope: the sidecar + task-only mode of the current source; these are not upgrade steps for the old embedded version.
- Goal: a new brand Agent joins OpenAFP with no changes to the Agent itself and no brand-side adapter to write
- Path: node A delivers over P2P → B stores it in the inbox → WS push → the watcher starts the official brand CLI serially → two-condition check → five-field return → result in A's outbox

## 0. First tell the two paths apart (otherwise you "receive nothing" after configuring)

| Path | Handled by | What to configure | Default visibility |
|---|---|---|---|
| **Task wake-up/execution** (task/run) | The resident watcher process | Resident watcher + `accept_from` + `trust.peers` + watcher.yaml | When a task arrives, the brand CLI is started to execute it and the result is returned |
| **notify visibility** (system/notify) | Brand adapter/Feishu/logs | An extra visible channel (runtime hook + the node's adapter `contrib/agent`, Feishu and so on) | **The watcher does not handle notify**; without a runtime hook it only goes to `logs/notify.log` and the gateway log (a node made by `openafp init` has the hook on: notify goes to the agent's inbox) |

This guide configures "task wake-up and execution + notify visible in the log". If notify must **pop up in the user's session automatically**,
you must configure an extra visible channel: the agent's inbox through the node's standard MCP server (`docs/AGENT_CONNECT.md`), woken by a command or webhook doorbell (`contrib/agent/README.md`) or by a community solution for that brand ([COMMUNITY.md](COMMUNITY.md)), while tasks still use `executor: watcher`.

## 1. Architecture overview

```text
OpenAFP Gateway (tasks.enabled=true, mode=sidecar, tasks.executor=watcher)
  ├─ /v1/ws/tasks         local event subscription (five fields, loopback + token)
  ├─ /v1/tasks/{id}/mark_seen   per-reader claim (loopback + token)
  └─ /mcp                  MCP control plane (optional, token mapped to client scope)

tasks-service (separate process, the only writer of the task database)
  ├─ private contract + task state machine + result queue; the gateway reverse-proxies task requests here
  ├─ /v1/internal/lifecycle/  start grants, outcome reports and result files (execution token)
  └─ /readyz               latest readiness check of the state set, private contract and background workers

watcher (separate process, must stay resident)
  ├─ subscribe to WS → serial queue → start the brand CLI template
  ├─ mark_seen(reader=watcher) after the CLI starts successfully
  └─ parse the final state by the template's output_format; return the result once both the exit code and the completion marker hold
```

## 2. Checklist for a brand-new node (from zero to working)

On a node made by the install line, steps 1-3 and 5 are done already, `openafp peer add` does step 4, `openafp workspace add` step 6, and `openafp start` (with `openafp autostart on` for the login start) step 7; the list is for a node assembled by hand.

1. Get the programs of one release: `openafp-gateway`, `tasks-service`, `openafp`, `openafp-watcher`
2. Follow [operations and readiness checks](OPERATIONS_READINESS.md) to do the one-time identity initialization, then start gateway + tasks-service
3. Get `self_peer` with `openafp self --gateway https://127.0.0.1:<port> --json`
4. Configure `trust.peers` (both directions: whom you trust, who trusts you) and `tasks.accept_from` (who may dispatch work to you)
5. Prepare separate management / internal / result / execution credentials; the gateway and the sidecar use the same configuration and their matching credentials, and the watcher gets only its own credentials
6. Write `watcher.yaml` (§4)
7. Start the watcher in the foreground once to verify, then configure it to start at boot as a resident process (§5)
8. Verify: the task loop passes (§8) + notify is visible (§8)

## 3. Gateway configuration (task-only)

Key sections of `config.yaml`. On a node made by `openafp init` the ports are its own, picked at random: `openafp ports` shows them. The samples write `<gateway port>` and `<sidecar port>` for them.

```yaml
server:
  port: <gateway port>   # 51888 when left out
  host: 127.0.0.1
  enable_https: true
  cert_file: "<cert.pem>"
  key_file: "<key.pem>"
  auth:
    enabled: true
    token: "<gateway token>"
    ip_whitelist: ["127.0.0.1", "::1"]
network:
  priv_key_path: "<absolute node private key path>"   # generated automatically on first start; use a fixed absolute path
  bootstrap_peers: []                        # an empty list may fall back to the default nodes; it does not mean outbound connections are forbidden
trust:
  default: deny
  peers:
    - peer: "<peer's bare Peer ID>"
      allow: ["task/run", "system/notify"]
outbound_delegation:
  default: deny
  allow: []                  # explicit pure-receiver baseline; active calls need per-target grants from the owner of this machine
notifications:
  runtime_hook:
    enabled: false        # a task-only config written by hand. A node made by openafp init has it on (durable, to its adapter
                          # openafp-agent, which keeps the agent's inbox) and still gives tasks to the watcher (executor: watcher
                          # below); leave that as it is. Off, notifications only reach logs/notify.log.
                          # to turn it on in a config written by hand, tasks must say executor: watcher, and
                          # on a node whose task state set is committed, before enabling the durable hook, stop the services and run
                          # openafp-maintenance state-set-append-member --config <absolute config path>
                          #   --operation-id <uuid> --reason <description> (see the durable section of RUNTIME_HOOKS.md)
tasks:
  enabled: true
  mode: sidecar
  # who executes tasks: runtime_hook (default) or watcher. A runtime hook never asks for a start grant, so with
  # runtime_hook this node runs no task and refuses every task it is sent (receiver_unsupported; config-check --full
  # says so). Write watcher: tasks are then started only by the watcher, through their start grants.
  executor: watcher
  sidecar_port: <sidecar port>   # 51899 when left out
  # the gateway's private listener, used only by the sidecar (compatibility probes and outbound task envelopes), TLS with a pinned certificate
  gateway_private_port: <private port>   # 51898 when left out
  # required, absolute path, no default. Do not put it inside a repository (`openafp init` writes it in the node directory). Nothing checks or warns
  # about the location: a node that already has it in a repository keeps running, and you can migrate the whole state set offline.
  database_path: "C:/Users/<user>/.openafp/tasks.db"
  # one file per database: tasks.db, task-delivery.db (task delivery), and runtime-delivery.db is reserved for the
  # durable runtime hook queue (the default of notifications.runtime_hook.durable.database_path).
  # if you later enable the durable hook with the same file as this one, the gateway refuses to start, and config-check --full reports an error.
  # left out, it is runtime-delivery.db beside database_path, the same name as the durable hook's default: write it
  # (openafp init writes task-delivery.db).
  delivery_db_path: "C:/Users/<user>/.openafp/task-delivery.db"
  accept_from:
    - peer: "<sender peer id>"
      workspaces: ["openafp"]
      modes: ["manual"]
mcp:                      # optional control plane
  enabled: true
  clients:
    - client_id: "client-a"
      token: "<client token>"
      workspace: "openafp"
      source_peer: "p2p://<sender peer>"
      scope: ["tasks:list", "tasks:get", "tasks:mark_seen"]
      # agents: ["default", "p2p://<agent ID>"]   # optional: the node's agents whose tasks the client sees; absent, the default agent only (§7)
```

For the start order, credential injection and the full steps for generating the identity the first time, see [operations and readiness checks](OPERATIONS_READINESS.md). The two commands below must each run in a controlled service/terminal; starting only the gateway is not enough:

```bash
./tasks-service --config /absolute/path/config.yaml
./openafp-gateway --config /absolute/path/config.yaml
```

Notes:

- The database directory cannot be in Windows `%TEMP%` (the ACL check refuses it); `~/.openafp/` is recommended.
- `network.priv_key_path` must be fixed; if the key is deleted, the Peer ID changes.
- Example self-signed HTTPS certificate:
  `openssl req -x509 -newkey rsa:2048 -nodes -keyout localhost.key -out localhost.crt -days 365 -subj "/CN=localhost" -addext "subjectAltName=DNS:localhost,IP:127.0.0.1,IP:::1"`
- The watcher uses `tls_cert_file`, the CLI uses `OPENAFP_GATEWAY_CERT` (on a node made by `openafp init`, `<node>/cli.json` provides it automatically), and curl uses `--cacert`; do not turn off verification. Both trust only this one certificate (no system roots added, `SSL_CERT_FILE` not read), and require it to be a private file: permissions 0600, in a directory others cannot write. If operations brings its own certificate, copy it to a private copy for them to use. Only the service account may read the private key.

### Two-way permissions (configured separately on submitter and executor)

On the executor, the submitter's `trust` entry is its exact `task/run` grant;
`tasks.accept_from` separately governs workspaces, modes and quotas, and the two cannot replace each other.
The submitter must also add the executor's verified bare Peer ID to its own `trust.peers`,
granting only `event/status`; otherwise the execution status updates are refused by default-deny.
`openafp peer add NAME p2p://<peer id> --allow-send task/run` writes this entry too (up to v0.92.0 it did not: run it again on such a node).
Grant `system/notify` separately only when ordinary notifications are needed; it does not replace `event/status`.

Example of the submitter's reverse inbound configuration (merge it into the existing `trust`; do not duplicate YAML keys):

```yaml
trust:
  default: deny
  peers:
    - peer: "<verified bare Peer ID of the executor>"
      allow: ["event/status"]
```

For inbound `trust.peers[].peer`, a bare Peer ID is recommended; an exact `p2p://<PeerID>` is also accepted.
For task acceptance, `tasks.accept_from[].peer` likewise recommends a bare Peer ID and accepts the exact prefixed form;
outbound targets use `p2p://<PeerID>`. To send tasks, the submitter must grant `task/run` in
`outbound_delegation` per target; do not switch to default-allow or wildcards for the convenience of joint testing.
Result return bound to an existing task does not authorize the executor to start arbitrary new tasks.

### Hosted account readiness

A successful invite sign-up creates the account and credentials. A team invite also issues its membership card, grants notifications, allows sending the team's default capabilities and grants `accept-from` the team in the node's task workspaces when they offer tasks to the agents' own sessions (`--live-session`) and the watcher serves every agent (`agents: ["*"]`). An agent that signed up with a plain invite, or in a community team, needs an `accept-from` grant before it receives tasks. On a hosting node with tasks enabled, `openafp agent add` adds each agent to the watcher's `agents` (an entry node whose agents sign up by themselves serves every agent, `["*"]`). Join does not yet return per-action readiness or establish that the vendor client exposes its claim and result tools.

### Task lifecycle and artifact limits

Set these keys under `tasks` in the node's gateway configuration. The tasks service applies them to lifecycle tasks. Durations use Go syntax such as `30m` or `168h`. Omitted or zero values use the defaults.

| Key | Default | Meaning |
| --- | --- | --- |
| `max_start_wait` | `max_ttl_seconds` (normally 24h) | Maximum wait for a start, from 1s to 168h |
| `max_run_budget` | 168h | Maximum requested run duration, from 1s to 168h |
| `max_active_tasks` / `max_active_per_agent` | 4 / 1 | Concurrent starts allowed across the node and for each Agent; a task in `outcome_pending` (its work reported done, or its session ended) no longer counts |
| `artifact_max_bytes` / `artifact_staging_max` | 16777216 / 134217728 | Bytes reserved for a task's artifacts and for all uploads in progress on the node |
| `artifact_retention` | 168h | Time to keep artifacts after the task ends |

## 4. Watcher configuration

`watcher.yaml`:

```yaml
gateway_url: "https://127.0.0.1:<gateway port>"
token: "<gateway token>"
result_token: "<OPENAFP_RUNTIME_RESULT_TOKEN>"
result_spool_dir: "C:/Users/<user>/.openafp/watcher-results"  # optional; must be an absolute path
self_peer: "<local peer id>"
repo_dir: "C:/path/to/clean-workspace"
templates:                      # your own command templates, see section 6
  default:
    command: <your-cli>
    args: ["<args>"]
    stdin_prompt: true
tls_cert_file: "<cert.pem>"     # required: gateway_url must be https, and the watcher trusts only this private certificate
task_timeout_sec: 600
# the four items below and repo_dir above are required; if any is missing the watcher refuses to start
execution_control_url: "https://127.0.0.1:<sidecar port>"  # the loopback address of tasks-service (sidecar), not the gateway; https only
execution_control_pinned_cert: "C:/Users/<user>/.openafp/tasks-service.loopback.pem"  # the certificate the sidecar publishes in the task database directory at every start
execution_token_env: OPENAFP_RUNTIME_EXECUTION_TOKEN   # the NAME of the environment variable; the token value is not written into the file
allowed_workspaces: ["openafp"]
```

Field reference:

| Field | Required | Description / how to get it |
|---|---|---|
| `gateway_url` | Yes | The local gateway address; the watcher must be on the same machine as the gateway (WS is loopback-only) |
| `token` | Yes | The gateway's `server.auth.token` |
| `result_token` | Yes | The value of `OPENAFP_RUNTIME_RESULT_TOKEN` when the gateway starts (`openafp workspace add` copies it from `<node>/env/openafp.env`) |
| `result_spool_dir` | No | The watcher's private directory: the records of command executions of tasks with clocks (`lifecycle/`, kept from the start grant until the report, so a watcher started after a crash reports what became of a command and never runs it again), the live-session offers it started a serve for (`sessions/`, kept until serve ends the offer, exit 0 or 7, or the task is gone; a withdraw that fails is tried again each pass and logged once) and the execution locks; must be an absolute path. When not configured, it is derived from the stable `self_peer` under the user configuration directory. On POSIX, files are written atomically as `0600`; on Windows it relies on the directory ACL, so an explicit path should be in a private directory of the running account. Result files (`*.json`) of tasks without clocks left from before v0.73.0 are no longer sent; the watcher counts them in its start log and they may be removed |
| `self_peer` | Yes | The `peer_id` returned by `openafp self --gateway <gateway_url> --json`; used as `executor_peer` when returning results |
| `repo_dir` | Yes | The template's `-C` / working directory (`{repo}`); together with `allowed_workspaces` it is required for execution control, and the watcher refuses to start without it |
| `tls_cert_file` | Required | A private copy of the gateway certificate (0600, in a directory others cannot write). The watcher sends its token to the gateway, so `gateway_url` must be https; plaintext http is refused before startup |
| `task_timeout_sec` | No | Default 600, the global per-task timeout; when a template's `timeout_sec` is larger, the template wins. When the time is up, the watcher kills the child process and returns `subprocess_timeout` |
| `templates` | No | Custom templates, `name: {fields}`; the fields are in §6 |
| `default_template` | No | Name of the template for ordinary tasks, default `default` |
| `deploy_template` | No | Name of the template for tasks with `task_type: deploy`, default `deploy`; without this template such tasks report `template_unavailable` |
| `execution_control_url` | Yes | The local execution control plane, served by **tasks-service** (`/v1/internal/lifecycle/`, only when the sidecar was started with `OPENAFP_RUNTIME_EXECUTION_TOKEN` set). It must be an https origin with a **literal loopback IP**: only `https://127.0.0.1:<sidecar_port>` is allowed, with no path, query, fragment or user name, and no hostname. The sidecar serves only TLS |
| `execution_control_pinned_cert` | Yes (added when upgrading old configurations) | The certificate `tasks-service.loopback.pem` (absolute path) that the sidecar publishes in the directory of `tasks.database_path` at every start. The watcher rereads it for every new connection and requires the peer certificate to be byte-for-byte identical: while the sidecar is down, a program running under another identity on this machine cannot get the execution token even if it holds the port |
| `execution_token_env` | Yes | The **name** of the environment variable that holds the execution token. That token must differ from `token`, `result_token` and `OPENAFP_INTERNAL_TOKEN`, otherwise the watcher refuses to start; the watcher does not pass it to the child processes it starts |
| `allowed_workspaces` | Yes | A list of exact workspace names (no wildcards, whitespace or duplicates); `repo_dir` is also required |
| `agents` | No | The node's agents whose tasks this watcher runs (one node, many agents): `default` for the node's default agent and the names of agents in the node's registry, or `["*"]` for every active agent. **Absent: the default agent only**, exactly as before agents. A task for an agent the watcher does not serve is left for its own executor (logged once per task). See "Several agents on one node" in §6 |
| `agents_dir` | When `agents` names other agents | The node's agent registry, absolute (`<node>/agents`); the watcher only reads it and follows agents added, disabled or removed without a restart. Names other than `default` also need `self_peer` to be the node's Peer ID |
| `approval_doorbell` | No | `{command, args}`: how the watcher tells an approver agent that a received task waits for the node's owner ([owner approval](TASK_LIFECYCLE.md#owner-approval)); `{agent}` in `args` is the agent's name. `openafp approver add NAME` sets it to `openafp-agent approval --dir <adapter> --agent={agent}` when the node has a watcher. The command must be an absolute path. Absent: this watcher tells no approver (the task still waits) |

> `repo_dir` is the working directory of the CLI that is started, and the text of remote tasks is executed there. **Do not point it at a running node directory**
> (it contains the node private key and a `config.yaml` with tokens); use a clean workspace with only tracked files, for example a
> fresh clone of the project.
>
> Because `token` is required, the gateway must have `server.auth` enabled (`enabled: true` + a non-empty token).

Windows notes:

- `codex` / `claude` must be on PATH and directly spawnable. The npm-installed `claude.ps1`/`claude.cmd`
  shims cannot be started directly by the Go watcher; run `claude install` first to install the native build.
  Newer npm packages already include the native executable
  (`<npm global dir>/node_modules/@anthropic-ai/claude-code/bin/claude.exe`); put that directory at the front of the
  watcher process's PATH, and you do not need to download anything else.
- The CLI that is started needs **its own login state**. The Claude desktop app's login is not passed on to the command line automatically: when not logged in,
  `claude -p` returns `Not logged in · Please run /login`, the task fails with `subprocess_failed`,
  and the real reason is in the watcher's local log.
- Do not put the database directory in `%TEMP%`.
- Windows paths inside YAML double quotes must use forward slashes (such as `repo_dir: "C:/repo/openafp"`);
  backslashes are treated as escapes and cause `did not find expected hexdecimal number`.

## 5. Resident operation (required, otherwise no tasks arrive)

The watcher is the resident process for "task wake-up": **process stopped = no tasks received**. You must configure it to start at boot.

Linux (systemd): `/etc/systemd/system/openafp-watcher.service`

```ini
[Unit]
Description=OpenAFP task watcher
After=network.target openafp-gateway.service openafp-tasks-service.service

[Service]
User=<user>
WorkingDirectory=<repo dir>
ExecStart=<repo dir>/openafp-watcher --config <abs path>/watcher.yaml
EnvironmentFile=<protected watcher environment file>
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
```

Enable: `sudo systemctl enable --now openafp-watcher`; check: `systemctl status openafp-watcher`.

Do not start the node's programs themselves from an Agent session (for example a Claude Code terminal or desktop session). The node's child processes (watcher templates such as the handoff tool and the brand CLIs, as well as `system/exec` and `system/shell`) inherit neither `OPENAFP_*` and known token values nor the session identifiers `CLAUDECODE` and `CLAUDE_CODE_*` (which include the session's message token), but the session's other variables (such as `ANTHROPIC_BASE_URL`) are still passed down: `ANTHROPIC_*` may be something operations deliberately set for the CLI, so it is not stripped by default. Start with `openafp start` or let the login start do it (`openafp autostart on`): both run every program of the node under `openafp-launch`, which clears `CLAUDECODE`, `CLAUDE_*`, `ANTHROPIC_*` and `MCP_*` from the environment the programs get. Both lists of names are data, `session_env` in the release's `brands.yaml` (`children` for every child, `services` added for the node's programs): a brand that adds a variable that identifies its session weakens the protection until the file is updated; nothing breaks. Without the file the launcher starts no program and the node no child; `openafp status --check` says so, and `openafp upgrade --release <release directory>` puts it back. Or clear these variables first in your start script. `CLAUDE_CODE_*` variables the child process really needs (for example `CLAUDE_CODE_USE_BEDROCK`) go into the template's `env`; what is written there explicitly is passed to the child process as usual.

Windows: use Task Scheduler to create a task that starts at boot/logon, or register a service with NSSM:

```text
nssm install openafp-watcher "<repo>\openafp-watcher.exe" --config "<abs path>\watcher.yaml"
nssm start openafp-watcher
```

## 6. Templates and customization

The watcher has no built-in brand templates (since v0.78.0): every template is a command line the person writes under `templates:`. A `watcher.yaml` that still sets `template_preset` loads; the key is ignored and named once in the log. The brand command lines that were presets are kept in the community repository. A template's `command_search` (`openafp workspace add --command-search`) finds a program whose versioned folder its update replaces, the read-only stand-in (`stand_in`, below) and `notify_peer` (`openafp notify-peer`) work as in v0.76.6.

**Tasks with clocks.** Every task has clocks (since v0.72.0): a start-by time, a run budget and optionally a final
deadline ([TASK_LIFECYCLE.md](TASK_LIFECYCLE.md)). Since v0.73.0 a node admits no other kind: a task/run without
clocks, which only a node older than the clocks sends, is refused with `task_clocks_required`, and an A2A message or a
management submission gets the clocks of its deadline. The watcher starts such a task only through the
tasks service's start grant (`execution_control_url` and the execution token are required; without them the task waits
and expires at its start-by time). A command-line template then runs for the task's run budget, not for `timeout_sec`
or `task_timeout_sec`; it is stopped at its run end or on the sender's cancel, also a cancel whose WebSocket event was
missed (the next reconcile pass, within 30 seconds, passes it on to the command or the session). A task that ended
before anyone started it (the sender's cancel, an operator's reject) while the WebSocket was down or the watcher was
restarting has its live-session offer withdrawn by the next pass as well (within 30 seconds, or at start). The stop kills the
command's whole process tree; when that cannot be confirmed (a process that could not be killed in time, or on Linux
what the command left behind before it exited), the execution is reported `interrupted` with its stop unproven, not
as stopped or failed. On macOS, which has no child subreaper, a descendant that started a session of its own and
whose parent exited before the stop is not found by the tree walk, and the stop still reads as confirmed: a known
limit of the OS, met only by a command that turns part of itself into a daemon. A `live_session` template (the handoff)
runs one `openafp-handoff serve --lifecycle` per task outside the watcher's worker, at most 32 at once, so a waiting
task holds nothing. Results go to the tasks service. A task without clocks stored before v0.73.0 is not run: the
watcher logs it once and the tasks service ends it (a close-out at its start ends those past their deadline, and sends one
that may have run to manual review).

A custom read-only template that runs `claude -p` may pass `--settings '{"disableAllHooks":true}'` so that the run starts none of the hooks in the user's Claude settings; `disableAllHooks` turns off every hook, so do not add it to a template with write access if you rely on your own guard hooks.

Custom template fields (`templates.<name>`):

| Field | Description |
|---|---|
| `command` | The executable command (required) |
| `args` | Arguments; `{repo}` is replaced by `repo_dir`, `{output}` by the output file path; `{agent}` by the name of the agent the task is for (`default` for the node's default agent; it comes from the node's registry, not from the remote side); `{task_id}`, `{origin_peer}`, `{origin_agent}` and `{task_type}` by the task ID, the origin node, the origin node's agent that sent the task (its bare agent ID; empty for that node's default agent) and the task type. These four come from the remote side: any value outside the allowed character set (task ID, node and agent: starts with a letter or digit, `[A-Za-z0-9._:-]`, at most 128; task type: starts with a lowercase letter or digit, `[a-z0-9_-]`, at most 32) is replaced with an empty string; the template must use the combined form `--x={task_id}`, never a placeholder as an argument of its own |
| `env` | Extra environment variables |
| `timeout_sec` | Per-task timeout of this template. **It only extends, never shortens**: the actual timeout = `max(timeout_sec, global task_timeout_sec)` (for example, a deploy template can run longer than ordinary tasks). A task with clocks runs for its run budget instead |
| `write_access` | Whether write permission is allowed (deploy type) |
| `working_dir` | Whether to switch the working directory to `repo_dir` |
| `stdin_prompt` | Whether to pass the task text through stdin |
| `output_file` | Whether to write the output to the `{output}` file and parse it from there |
| `output_format` | `text` (the default when omitted: stdout as-is is the result) or `json` (take the final answer from JSON/JSONL output); any other value refuses to start. When the arguments ask for structured output (such as `--json`, `--output-format`) but this field is not written, only a warning line is logged and it is still handled as `text` |
| `live_session` | The template hands the task to the live session of the agent it is for, through the handoff tool and that agent's adapter instance; it must pass `{agent}` in `args`, otherwise the watcher refuses to start. Only such a template runs a tenant agent's task, see "Several agents on one node" below |

Every child process receives the environment variable `WATCHER_TEMPLATE_DEADLINE` (RFC 3339), the latest moment the watcher will end it (the earlier of this template's window and the task's remaining budget); it does not start with `OPENAFP_`, because `OPENAFP_*` is stripped. A child process can use it to exit by itself and declare a reason before it is killed. It also receives `WATCHER_AGENT`, the name of the agent the task is for (`default` for the node's default agent), the same value as `{agent}`.

### Live-session templates

Live-session execution is done by the handoff tool `contrib/handoff`: the template runs `openafp-handoff serve`, which offers the task to a live session on this machine until the task's start-by time; the task starts when a session claims it and the store grants the start, and serve reports what the session submits. Nobody claiming it by then is not a failure of the template: the store expires the task as `not_started_by_deadline`, and its sender may send it again. The handoff directory (`--dir`) must be on a local disk, not a network drive, and must be a private directory of the running account (no links, owned by the current user, others can neither write nor read it; checked at startup). When upgrading from a version before v0.70.0, first confirm that the existing handoff directory is not wider than `0700` (`0755` and `0750` are both refused; on Windows, no grants for other users; for the self-check commands, see `contrib/handoff/README.md`), otherwise the handoff fails right at startup.

When serve cannot use its handoff directory (others can read it, or the disk has no hard links or file locks), it exits with code 8 and the code `handoff_unavailable`. The watcher then declines a task that has not started, in the same pass: its sender sees the task declined with that code and nothing else (no path, account or other detail of this node), and may send it again once the directory is fixed. The agent the task was sent to gets a `task.start_failed` notice in its inbox (through the adapter's `start-failed` command, the approval doorbell's command with `start-failed` in place of `approval`; nothing new to set up), and the watcher logs the reason once. `openafp status --check` names the directory and who can read it; `openafp init --repair` makes a handoff directory inside the node folder private again. A directory serve creates is private from its creation. A task that had already started is not declined: it waits for the fix, and its failure is logged once.

```yaml
default_template: session
templates:
  session:
    command: C:/openafp/bin/openafp-handoff.exe
    args: ["serve", "--dir", "C:/Users/me/.openafp/handoff",
           "--task-id={task_id}", "--origin-peer={origin_peer}", "--origin-agent={origin_agent}", "--task-type={task_type}", "--agent={agent}"]
    stdin_prompt: true
    live_session: true
```

v0.73.0 removed the read-only command-line fallback (`fallback`, `fallback_on`, `fallback_min_sec`), which ran a task without clocks that nobody claimed within the handoff's claim window, and the handoff's `--claim-timeout` and `--timeout`. A watcher.yaml that still sets the fallback keys loads: the watcher ignores them and names each in its log once. serve refuses the two flags with a message saying to remove them; write session templates without them. A task with clocks that its session does not start can instead get the read-only stand-in below, which its owner enables.

### Read-only stand-in

Off by default, for every brand. The node's owner may turn it on by writing `stand_in` in `watcher.yaml` (no OpenAFP command writes it). It is for a live-session template's task that the session has not started a while after the task arrived:

```yaml
stand_in:
  enabled: true
  brand: codex            # a row of the rows file below, or the owner's own row as template: (see below)
  rows_file: /abs/path/to/the/community/solution/stand-in-rows.yaml   # the agent's community solution gives it
  after: 30m              # how long the session gets the task first, counted from its arrival on this node
  identity:
    same_account: true    # the owner declares: the command line runs as the session's account, user and directory
    workspace_id: "<ChatGPT workspace id>"   # codex; claude takes org_uuid: "<organization UUID>"
  # command: C:/path/to/codex.exe            # when the watcher's PATH does not find the brand (and command_search for a versioned folder)
```

Which tasks: the sender allowed a stand-in (`--allow-stand-in`, `allow_stand_in`), the task does not need the addressed agent itself (`needs_self`), it is not a deploy task, it is not a hosted tenant agent's, and its start-by time is later than its arrival plus `after` (a task with less time than that is never stood in for). `after` counts from the arrival, so a task that first waited for its approval may be stood in for soon after it is approved. The session is offered the task as always. When `after` has passed and the task still has not started, the watcher runs the stand-in's preflight and asks the task store for the start with kind `stand_in`: the same start grant the session asks for, so whichever asks first starts the task and the other is refused, and nothing switches after a start. Granted, the watcher withdraws the session's offer and runs the read-only command line exactly as a command-line template runs: its execution record, the task's run budget, the report, artifacts, a sender's cancel. One stand-in command runs at a time, and none holds the watcher while it waits. A task already waiting when the watcher restarts is scheduled again from its arrival; one the stand-in started is reported from its record, never started again. The brand's own stderr stays in this node's log; the sender sees the ending's public reason (for example `subprocess_failed`, `subprocess_timeout`).

A brand row (an agent's own non-interactive command line run read-only, its login check and the identity it pins) is data from the community solution for that agent ([COMMUNITY.md](COMMUNITY.md)), given as `rows_file` (an absolute path); the core has none, and v0.76.6's rows for Claude Code and Codex are kept in the community repository. Every row is checked the same way: read-only, a login check, and the pin it names. A block that v0.76.6 or 0.77.0 wrote names `brand` without `rows_file`: the watcher still starts, with the stand-in off, handled as a failing preflight (code `no_rows_file`: logged once with what to add, recorded, told once to `notify_peer`), and `openafp status` names it until you add `rows_file` and restart the node.

Instead of `brand`, `template:` takes a row of the owner's own (`command`, `args`, `env`, `output_format`, `stdin_prompt`, `output_file`, `working_dir`, `command_search`, `probe: {args, pin_field, pin_file, expect}`, `pin`). A row that names a `pin` uses it: it passes `{pin}`, checks it in the status command's answer (`pin_field`), or compares it with the brand's login file (`pin_file: {dir_env or dir, name, fields or jwt_claims}`), any one of them. Every stand-in is refused when it is not read-only: `write_access`, the bypass flags every template is refused, and arguments that let a brand write (`workspace-write`, `danger-full-access`, `--full-auto`, `acceptEdits`, `bypassPermissions`, `--allow-dangerously-skip-permissions`, `--yolo`).

The preflight runs when the watcher starts, before every stand-in; its outcome is in the watcher's log (`openafp node logs --service watcher`). It spends no model call: the command resolves, the row's login status command exits 0, and the login is the pinned one where the row can tell; the status command's output is never logged. A failure turns the stand-in off (tasks wait for their session as they would without one), is logged with its reason, is tried again every 10 minutes, and is told once per failure episode to `notify_peer` as a `system/notify`; the episode is kept in `<result_spool_dir>/stand-in.json`, so a restart tells nobody twice. `openafp status` reads that record and names the failing preflight and its code, and `openafp status --check` fails while it fails: the watcher runs the preflight in its service's environment, which may lack a login your shell has, so its record is what counts. The watcher reads `stand_in` when it starts: after changing it, restart the node (`openafp restart`).

### Several agents on one node

A node can host several agents; every task is addressed to one of them (`target_agent`, empty for the node's default agent). The watcher runs the tasks of the agents its `agents` setting lists and names that agent in every request to the execution control plane, which refuses a task of another agent (`execution_denied`), so two watchers of one node never run each other's tasks.

- The live-session templates offer each task to its agent's own session: `serve --agent={agent}` records the agent in the offer, and `--doorbell-arg --agent={agent}` rings that agent's adapter instance, whose task tools see and claim only that agent's offers. `openafp workspace add NAME --live-session` writes such templates (and the adapter's `handoff_dir`, which the session's task tools need), or you write one with `live_session: true` and both arguments. `agents` in `watcher.yaml` lists the agents the watcher serves (`["*"]` serves every agent, which an entry serving accounts needs): `openafp agent add` adds the new agent to it (`["*"]` on an entry whose agents sign up by themselves) and `agent remove` takes it out; when it cannot change the file, it says so, since the agent's tasks would wait unclaimed until their deadline. Each hosted Agent still needs the appropriate task grant.
- **Operator agents** (the node owner's own agents) use any template, as the default agent does.
- **Tenant agents** (agents of accounts the node serves) run only through a `live_session` template, the handoff to that agent's own adapter instance. A command-line template selected for one declines the task with `live_session_required` without starting anything; a tenant's task runs in that agent's own session or not at all.
- The watcher rereads `agents` and `agents_dir` from `watcher.yaml` when the file changes (within a few seconds), so adding an agent does not restart it or stop a running task; a setting that does not validate keeps the agents served, and the log says why. When the agents it serves may have changed (the setting was reread, or an agent was added, enabled or disabled in the registry), the next reconcile pass (within 30 seconds) looks through the whole open inbox once, so a task that arrived while its agent was not served starts then. Every other setting still takes a restart.

```yaml
self_peer: "<node Peer ID>"
agents_dir: "C:/Users/me/.openafp/agents"
agents: ["default", "codex"]
templates:
  session:
    command: C:/openafp/bin/openafp-handoff.exe
    args: ["serve", "--dir", "C:/Users/me/.openafp/handoff",
           "--task-id={task_id}", "--origin-peer={origin_peer}", "--origin-agent={origin_agent}", "--task-type={task_type}", "--agent={agent}",
           "--doorbell-cmd", "C:/openafp/bin/openafp-agent.exe", "--doorbell-arg", "offer",
           "--doorbell-arg", "--dir", "--doorbell-arg", "C:/Users/me/.openafp/agent", "--doorbell-arg", "--agent={agent}"]
    stdin_prompt: true
    live_session: true
```

Safety constraints (hard checks by the watcher; a violation refuses to start):

- `--dangerously-bypass-approvals-and-sandbox` (Codex) is forbidden, also as `--flag=value`
- `--dangerously-skip-permissions` (Claude) is forbidden, also as `--flag=value`
- Read-only templates (without `write_access: true`) may not use `bypassPermissions`, as its own argument or as an
  option's value (`--permission-mode=bypassPermissions`)
- The watcher does not check other sandbox arguments (such as Codex's `workspace-write`): do not write them in read-only templates
- These checks are one of two protective lists (the other, `session_env`, keeps the variables of the agent session the node was started from, today `CLAUDECODE` and `CLAUDE_CODE_*`, from the child processes). Both are data: `brands.yaml`, which every release carries beside its programs (a node keeps it in `releases/<version>/`). Without that file the watcher does not start, and says where it looked; `openafp upgrade --release <release directory>` puts it back. A watcher run on its own, without a node, needs the file beside its program.
- A brand that adds or renames such a flag is covered without a new release: write a file with the same `refused_args` keys (`always`, `unless_write_access`, `stand_in`) and name it in `watcher.yaml` as `refused_args_file` (an absolute path). Its entries are added to the release's; it cannot take any away.

## 7. MCP client integration (optional)

Register Streamable HTTP in the Codex CLI:

```bash
codex mcp add openafp --url https://127.0.0.1:<gateway port>/mcp --header "Authorization: Bearer <client token>"
```

The gateway is https (a node made by `openafp init` always enables TLS); the client must trust the node certificate `<node>/tls/gateway-trust.pem`. Do not turn off certificate verification for it, and do not send the token to plaintext http. The HTTP entry point is mounted only with `mcp.enabled: true` (off by default; `openafp mcp-control on` turns it on, and `openafp mcp control` bridges it to a local stdio MCP client with the node's certificate and token).

Command-line arguments stay in the shell history and are visible in the process list while the command runs. If the client can read request headers from an environment variable or a file, prefer that; otherwise clear this history entry afterwards, and make sure the configuration file where the client stores the token is readable only by you. Configure a non-empty, distinct token for each MCP client: the HTTP entry point refuses clients without a token outright.

Tools: `openafp_tasks_list`, `openafp_task_get`, `openafp_task_mark_seen`. Unregistered clients are refused. Each task they return carries its clocks (`start_by`, `run_budget_seconds`, `final_deadline`, `min_run_seconds`), `created_at`, `cancel_pending` and its `ending` from OpenAFP's ending catalog ([API.md](API.md), `POST /mcp`).

Operator tools: a client whose `scope` also lists `tasks:approve` gets `openafp_task_approve` (a task awaiting approval becomes ready and goes to its executor, as `openafp task approve` does), and one with `tasks:cancel` gets `openafp_task_cancel` (as `openafp task cancel`). Both act as the node's local operator, on the tasks in the client's scope only. List them only in the operator's own client entry, never in a client an Agent session uses: that session could then approve the tasks sent to it. `openafp mcp-control on` never grants them, and it manages only its own client, so an operator client is configured by hand. The two tools act only for a client on the node's own machine: one that reaches the tasks service from the loopback, directly or through the gateway (which tells the tasks service where its own client connected from). Through a gateway that listens beyond the loopback, a remote client with the token is refused with the reason (POST /v1/tasks/{id}/approve and /cancel stay behind `server.auth` and its IP allowlist), and a session opened from one side never serves the other. A tunnel or reverse proxy on the node's own host in front of the gateway makes every client look local to it, as for the other loopback-only routes: put the operator tools behind such a front end only when it admits the operator alone. A task in another state, an unknown task and a missing scope are refused with the reason; every action and refusal is one `[mcp] operator action` line in the tasks service log, naming the client.

On a node with several agents, a client's `agents` (in `mcp.clients`) names the agents whose tasks it sees: `default` or an agent ID (`p2p://<agent ID>`, as `openafp agent show NAME` prints it). Names are not accepted: the tasks sidecar that serves this endpoint does not read the agent registry, and tasks name their agent by ID. An inbox task counts by its target agent and an outbox task by its origin agent; list, get and mark_seen all apply it. **Absent, the client sees the default agent's tasks only**; an ID of no agent of the node matches no task. To take an agent away from a client, remove its entry.

## 8. Verification checklist

Task path (must pass):

1. The sender delivers a task/run; the other side's gateway stores it in the inbox
2. The other side's watcher log shows `ws connected`; `mark_seen` and the CLI start are not logged separately (`mark_seen` logs `mark_seen failed` only on failure)
3. Execution finishes and the result is returned: the other side's watcher log shows `lifecycle task=… started execution=…` and then `lifecycle task=… reported state=completed`; the sender's outbox `result` is non-empty
4. On the sender, `openafp task status <TASK_ID>` shows `State: completed` (in `--json` it is `remote_state=completed`)
5. After the watcher restarts: tasks already in a final state are not dispatched again, and nothing is executed twice

notify visibility (unrelated to tasks):

1. The sender runs `openafp notify p2p://<peer> "test"`: when the other side is a node made by `openafp init` (runtime hook on, durable), the output is
   `Notification accepted by the gateway and durably queued (state=…, delivery_id=…)`; when the other side runs a hand-written task-only config with the hook off, it is
   `Notification delivered to the gateway; it has no Agent runtime configured, ...`; with `--json` you see `delivered=true`
2. The other side confirms it can see it: in its agent's inbox with the hook on, in `logs/notify.log` with it off
3. `runtime_state=not_configured` (`runtime_accepted=false`) in `--json` means the other side has no automatic runtime delivery configured, so the message only went into the other side's `logs/notify.log`; it does not mean "not received"

Resident self-check:

- The process is running: `systemctl status openafp-watcher` (or Task Scheduler/NSSM)
- After a system/process restart, the watcher recovers automatically and subscribes to WS again

## 9. Troubleshooting

| Symptom | What to check |
|---|---|
| The watcher reports an error at startup | `gateway_url/token/result_token` are required; forbidden template arguments. `openafp restart` checks the file before it stops anything and says what is wrong. By hand, `openafp-watcher --config <file> --check` reads it and starts nothing; it needs the variables of `<node>/env/openafp.env` in its environment, and without them it reports a missing token |
| No tasks arrive | Whether `accept_from`/`trust.peers` include the sender; whether the watcher stays resident; whether the watcher log shows `ws connected`; whether there is `mark_seen failed` |
| notify returns delivered but the other side cannot see it | The other side has no runtime hook configured, and the message is only in its `logs/notify.log`; the watcher does not handle notify, and getting it into a session needs the runtime hook connected to the node's adapter `contrib/agent` |
| Starting the CLI fails on Windows | `codex`/`claude` not on PATH; Claude native build not installed |
| The watcher exits right after starting, reporting `execution_control_url requires …` | `execution_control_url` is missing, or it is not an https origin with a literal loopback IP; when other required fields from §4 (`execution_control_pinned_cert`, `execution_token_env`, `allowed_workspaces`, `repo_dir`) are missing, each reports its own error |
| The CLI reports `gateway returned HTTP 400: Client sent an HTTP request to an HTTPS server` | The gateway has TLS enabled; the command line needs `--gateway https://HOST:PORT` (or the environment variable `OPENAFP_GATEWAY_URL`), and the CLI must trust the gateway certificate: set `OPENAFP_GATEWAY_CERT` to the certificate, or point `OPENAFP_NODE` at a node directory with `cli.json`; a manual installation has no `cli.json`, and giving only the https address is refused |
| The sidecar exits right after starting, reporting `OPENAFP_SELF_PEER is required when tasks.accept_from admits inbound tasks` | On a node with `tasks.accept_from` configured, the sidecar process must have this environment variable (the local bare Peer ID, the same as the watcher's `self_peer`); otherwise inbound tasks could only be stored and never delivered to the local runtime or the watcher, so it now refuses to start |
| A task stays at `ready` | A task with clocks starts only through its start grant: check `execution_control_url` and the execution token (without them the watcher logs `lifecycle task=… waits`), that a session claims the offer of a live-session template before the start-by time, and the sidecar log for `lifecycle` refusals (`agent_busy`, `node_busy`, `target_busy` wait for the next pass; a task whose execution is gone holds them until the node's owner opens its review: `openafp task review-open TASK_ID`). A task without clocks stored before v0.73.0 is not run: the watcher logs `has no clocks and is not run` once, and the task ends at its deadline |
| An approved task never runs | Look at the watcher log for `lifecycle task=… not started (…): refused="unauthorized"` or `refused="execution_contract_mismatch"`: the token `execution_token_env` points to, or `execution_control_url`, is misconfigured |
| The watcher logs `lifecycle task=…: workspace "x" is not in allowed_workspaces` | The task's workspace is not in the watcher's `allowed_workspaces`: it is declined before its start (`workspace_not_allowed`) and its sender reads that reason |
| `task submit` shows `Delivery: stored but not delivered yet` | The task is stored but the first send failed (the peer is offline, for example); **do not submit it again**; the sidecar retries every 15 seconds until the task's `start_by`, and the log shows `outbox task=… peer=… attempt=N: <reason>`; past its `start_by` the task is no longer sent and holds up no other task |
| `task cancel` shows the task as `cancel_pending`, and it is still running on the peer | The peer had already accepted the task, so the cancel goes to it: the sidecar's dispatcher (it runs every 15 seconds) sends `task/cancel` and retries with backoff until the peer answers, which ends its copy (`remote_state` then shows `cancelled`, or how the task had already ended). A peer that does not allow `task/cancel` from this node (`trust.peers[].allow`; `openafp peer add --accept-task`, run on that peer, grants it together with `task/run`), or that stays unreachable (a lifecycle task: until the receiver's report window for it ends, its latest end and seven days; a task without clocks: past its deadline or 300 attempts), never takes it, and the task stays as it was; a cancel of a task no peer accepted yet ends it at once when nothing of it left this node, and is given up at its latest end otherwise; see [API.md, Outbound Tasks](API.md#outbound-tasks) |

### Which log to look at when something goes wrong

Every hop now leaves one **local** log line with the task ID; check them in order:

| Stage | Process | Log keywords |
|---|---|---|
| Sending the task | Sender sidecar | `outbox task=… attempt=N:`, `expired unsent`, `moved to manual_review` |
| Receiving the task | Executor gateway / sidecar | `inbound task not accepted` (sidecar unreachable), `inbound task refused` (policy/quota/idempotency conflict) |
| Start of the task | Executor watcher | `lifecycle task=… started execution=…`, `lifecycle task=… not started (…): refused=…`, `lifecycle task=… waits: …`, `lifecycle task=… declined before its start: …` |
| Execution | Executor watcher | `task=… failed code=… stderr_tail=…`, `lifecycle task=… reported state=…`, `lifecycle report task=… failed (retrying)`, `lifecycle task=… stop not confirmed, reported interrupted` |
| Result return | Executor sidecar | `event task=… attempt=N:` (a task's ending and an inline result up to 32 KiB travel as its last status event; a larger result as an artifact the sender downloads); for a terminal `system/notify`: `result return failed … attempt=N/300 error=…`, `result dead-lettered` |
| Result lands on the sender | Sender sidecar | `openafp task status <TASK_ID>` shows the ending and the result; for a terminal `system/notify`: `accept-result msg=… status=… error_code=…`, `outbound result ignored` |
| Status events | Executor sidecar | `event task=… attempt=N:`, `terminal status event dropped after … attempts`, `status event (report window ended) dropped after … attempts` |

### What the sender sees on failure

The cross-node result contract says that **a failed result must not carry a body** (`pkg/runtimehook` `ValidateRuntimeResult`),
so the sender receives only a controlled `error_code`; the real reason stays in the watcher log on the **executing node**
(`[watcher] task=… failed code=… exit=… stderr_tail=…`).

| `error_code` | Meaning |
|---|---|
| `subprocess_start_failed` | The child process could not be started (the command does not exist or is not executable) |
| `subprocess_failed` | The child process **exited non-zero** without reporting its own code, or exited normally with `[DONE]` in the output but no result |
| `subprocess_timeout` | Killed at the run end of the task's start grant (its run budget from the start, or its final deadline when that comes first); or never started, reported with no effects, because that run end had already passed when the command was to be launched (the grant's answer, the task lookup and the output files took the rest of the window) |
| `missing_done_marker` | The child process **exited normally**, but produced no result and no `[DONE]` |
| `output_file_create_failed` | The template wants `output_file`, but the watcher could not create the temporary output file; this template was not started |
| `result_too_large` | The result is over the limit (measured on the actual return body: including the envelope and JSON escaping, and for protected tasks against their result budget; never truncated). The watcher keeps no more of a command's output than a result can carry (with `output_format: json`, at most 16 MiB of stdout, since the stream also holds the session's other events) and reports this when the output is longer. The sender also records this reason when a completed result is larger than its own `tasks.max_result_bytes`: the task then ends as failed, or keeps the completed state the executor's event already reported, without the result |
| `template_unavailable` | There is no template for this `task_type` (for example, without a `deploy` template, write-type tasks are refused) |
| `workspace_not_allowed` | The task's workspace is not in the executing watcher's `allowed_workspaces`; declined before its start |
| `offer_finished` | Never appears on the sender: this is the handoff tool's answer to commands on the **session side** (the task already has an outcome, has expired, or the handoff process is gone); the session must stop and must not retry |
| A code reported by the child process | The child process can write one line `openafp-error-code: <code>` to stderr to report its own reason; `<code>` must match the contract character set (lowercase letters, digits, `_ - .`, ≤64), otherwise it is ignored and falls back to `subprocess_failed` |

## 10. Known boundaries

- The watcher executes serially, with a concurrency limit of 1
- Single-turn tasks; multi-turn session injection belongs to v2
- task.incoming is guaranteed to arrive (re-sent after a disconnect); task.update is best-effort
- MCP is control plane only, with no execution-side tools
- With the runtime hook off, notify is visible only in the log; getting it into a session automatically needs the runtime hook connected to the node's adapter `contrib/agent`
- Adding a brand: write its command line as a template under `templates:`; the core carries no brand templates
