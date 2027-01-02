# OpenAFP Capability List
> 中文版：[CAPABILITIES_CN.md](CAPABILITIES_CN.md)

This document records the capabilities the gateway actually registers and advertises. The call entry point is HTTP `POST /afp`
JSON-RPC 2.0. To target a remote node, still send the request to your own localhost gateway and put the peer's
PeerID in `agent_id: "p2p://<PeerID>"`.

## Authorization model

`agent.local.enabled` has been removed. Low-risk built-in capabilities are registered by default; `system/exec`,
`system/shell` and `pull.file` are registered only after a local `builtin_capabilities` boundary exists.
Whether a given remote P2P node may call a registered capability is then decided by the **receiver's**
`trust.peers[].allow`:

```yaml
trust:
  default: deny
  peers:
    - peer: "12D3KooW..."
      allow: ["system/hostname", "system/notify"]
```

`allow: ["*"]` lets that Peer call every registered capability on this node except `system/exec`, `system/shell` and `pull.file`.
Give it only to fully trusted nodes. These three must be written out one by one in `allow` (exact grant); the wildcard does not include them (`pull.file` since 2026-10-16). Localhost calls need no node signature (on a node with `server.auth` on they must carry the gateway token; every node `openafp init` creates has it on). Remote HTTP write operations (`invoke`, `register`)
must carry a signature made with the node's private key. Whether information read endpoints allow anonymous access depends on the endpoint; do not read
"remote HTTP must be signed" as meaning that every HTTP request needs a signature.

A local call that carries the gateway token (or, on a node with `server.auth` off, any JSON call from this machine
that no browser sent for another site) is the node itself: `trust` does not apply to it, so it can call every
capability the node serves, `system/exec`, `system/shell` and `pull.file` included, within the limits the node sets
for them. Whoever can read the gateway token can therefore run commands as the node's account, and with
`server.auth` off so can any program of any account on the machine. On a machine several people use, keep
`server.auth` on and the token readable only by the node's account.

`trust.peers[].peer` names an agent. A node's ID names its default agent, the node itself, and also
covers that node's `operator` agents (the agents its owner added, which the node vouches for in their
signed hosting records), never its `tenant` agents: a tenant agent is trusted only by its own agent ID.
The same rule applies to exact grants. These lists are the grants of this node's default agent; the
node's other agents have their own (`openafp agent grant NAME notify-from|send-to|accept-from ...`; an
`accept-from` grant names its workspaces with `--workspace`), and an operator agent also takes messages
that `trust.peers` allows and tasks that `trust.peers` and `tasks.accept_from` allow. An agent other
than a node's default agent is addressed for messages (`system/notify`) and tasks (`task/run`,
`task/status`, `task/cancel`, `event/status`, and the question `task/accepts`) only; capabilities such as `system/exec` are addressed
to the node. Every agent calls capabilities as itself, a tenant agent
included: its own node lets it through by its own `send_to` (an operator agent or the default agent
also by `outbound_delegation`), and this node admits it by `trust.peers` keyed by its agent ID, as
above. An agent with no shell does it through the adapter's MCP tools (`openafp_invoke`,
`openafp_query` and `openafp_dispatch`; [capabilities and tasks from MCP tools](../contrib/agent/README.md#capabilities-and-tasks-from-mcp-tools)).

A node can also trust a whole team: `trust.teams` admits any caller holding a valid member card
of the team, up to the card's capabilities and the rule's `allow`, after `trust.peers` said no.
It is hot-reloaded with `trust.peers`; `system/exec`, `system/shell` and `pull.file` are never
granted through a team:

```yaml
trust:
  teams:
    - team: "team:12D3KooW..."   # the team's ID
      home: "p2p://12D3KooW..."  # the node that issues its cards
      allow: ["system/notify"]
```

## Built-in capabilities

| Capability | Input | Description | Risk and authorization advice |
|---|---|---|---|
| `system/discover` | none | Discovers the node's identity, version and capabilities | A registered local capability that returns the same content as the JSON-RPC `discover` method; exposes capability information |
| `system/list_agents` | none | Lists registered Agents | May expose topology information |
| `system/hostname` | none | Gets the host name | Low risk |
| `system/whoami` | none | Gets the current user | Low risk, but exposes host information |
| `system/ip` | none | Gets the egress IP | Low risk |
| `system/ifconfig` | none | Gets the network interface configuration (Windows `ipconfig`, other systems `ip addr` or `ifconfig`; runs as a process tree without opening a window, 10-second limit, an earlier deadline or cancellation from the caller takes precedence; output limited to 64 KiB, `truncated: true` when truncated) | Exposes network information |
| `system/notify` | `message`, optional `from`, `message_id`, `result_mode` (only `terminal`), `correlation_id` (required with `terminal`) | Sends a notification to one node. `agent_id` is required; there is no broadcast (without it the call returns `-32602`) | Low risk; a remote call can only target this node |
| `task/run` | Sent by a node, not written by hand | Stores a persistent task on this node and offers it to the local executor through a start grant; a `task/run` without the lifecycle clocks is refused with `task_clocks_required` | An authorized Peer can make this node run tasks, so grant it only to trusted nodes; requires the task subsystem (a durable task store) |
| `task/accepts` | none | Lists the workspaces and modes this node would accept a task in from the caller (for an agent it hosts when addressed to `p2p://<agent ID>?via=<node>`), from the same grants a `task/run` of the caller is admitted by; empty lists when none applies | Admitted exactly as `task/run` is, by the grants for `task/run` on both nodes; it has no grant of its own, and a caller that may not send tasks is refused. It tells that caller nothing about other senders' grants |
| `system/runtime_result` | Terminal task result | Receives the persistent terminal task result returned by the executor and returns an ACK with a fingerprint | Registered only when the persistent runtime hook supports terminal results. Received only directly over P2P, and accepts only results for correlations this node registered that come from that task's executor; HTTP `/afp` calls are refused |
| `pull.file` | `path` | Reads a file | Not registered by default; available only after absolute `allowed_paths` are configured |
| `system/exec` | `command`, optional `args` (a list of strings; anything else is refused) | Runs a command | Not registered by default; available only after exact `allowed_commands` are configured |
| `system/shell` | `command`, optional `args` (a list of strings; anything else is refused) | Runs a command | Not registered by default; available only after exact `allowed_commands` are configured |
| `system/list_capabilities` | none | Lists the capabilities registered on this node | May expose capability information |
| `system/team` | Sent by a node, not written by hand | Carries team member cards and revocation lists between a team's home and its members | Served to every authenticated peer without a trust grant; each operation applies its own rule: a home answers only its members and a node that presents a valid invitation into the team, a card or list is kept only from the team's home, a node that is shown a member card tells its own cards of that team alone, and nothing else is reachable through it |
| `system/agent_mcp` | Sent by a node, not written by hand | Carries one MCP method of an agent this node hosts from an entry node where the agent's chat app signs in; the agent adapter runs it as a call on its own remote entry | Admitted only when the target agent's own entry grant names the calling node (`openafp agent grant NAME entry p2p://<entry>`, or `openafp agent enroll`); never through `trust.peers`, a wildcard or a team, and the MCP data path never lists it. The node's default agent is not served. Needs the agent adapter (runtime hook with the http provider) |
| `system/agent_move` | Sent by a node, not written by hand | Hands one of this node's agents to the node moving it in (`openafp agent move-in`): the manifest of its bundle, the bundle's parts, and done with the agent's new hosting record | Admitted by the one-time move code alone, which this node's owner (`openafp agent move-out`) or the agent itself made, and only for the node the code names; no trust list, wildcard or team grants it, and a local program cannot call it. The bundle carries the agent's key and mail, so give the code only to the target node's owner |
| `node/health` | none | Reports this node's services: the node's own `gateway`, `tasks-service`, `agent` and `watcher` (only those; no other service can be named). Each line gives running/stopped/failed/starting (on Windows also restarting: the task runs while its launcher keeps starting a failed component again), since when, restart count, last exit code, and whether the service has a smooth restart | Read-only; not registered by default |
| `node/logs` | `service`, optional `lines` (1-200, default 100) | Returns the last lines of one service's log, with credentials masked and the answer capped at 8 KiB | Read-only; logs can still reveal how the node is configured, and their paths (with the account's user name) are returned as they are, so grant it only to trusted nodes |
| `node/start` | `service` | Starts a stopped or failed service; refuses while the service is starting, and allows one start per service in 10 minutes; when the start fails, the error carries the start command's own output, or the paths of the node's missing programs, as they are, which can name this machine's paths and user name | Changes the node; not registered by default |
| `node/restart` | `service` | Always refused for the node's own programs, which declare no smooth restart (stop and start the node with `openafp stop` and `openafp start`); also refuses a service that is starting, and shares the 10-minute limit with `node/start` | Changes the node; not registered by default |

Example:

```yaml
builtin_capabilities:
  system/exec:
    allowed_commands: ["hostname"]
    timeout_seconds: 10
    max_output_bytes: 4096
  pull.file:
    allowed_paths: ["C:/OpenAFP/shared"]
    max_file_bytes: 1048576
```

Command output is returned as text without losing bytes. Output that is already valid UTF-8 is kept as is (only when output reaches the limit and is truncated is a half character at the end written as an escape).
`ipconfig`, which `system/ifconfig` calls, is known to print in the OEM code page, so it is read in that code page first.
Other output that is not UTF-8 is converted character by character on Windows from the OEM code page (936 on Chinese systems), taking only characters that, once decoded and encoded back, are identical to the original bytes.
All remaining bytes are written as `\xNN` and never become the replacement character U+FFFD. Linux and macOS do no code page conversion.
Limits such as `max_output_bytes` truncate by the converted byte count and do not cut characters.
`max_output_bytes` of `system/exec` and `system/shell` (default 65536) is at most 786432 (768 KiB): a larger value still loads, the gateway uses 786432 and says so in a start-up warning.
The answer of a call is held to what a P2P answer may carry, 1 MiB once JSON-encoded (which grows `<`, `>`, `&`, quotes and control characters up to six times): output that would take it past that is cut on a character boundary, and `truncated` is `true`. Before 2026-11-13 a larger answer was refused by the caller's node after the command had run, and counted against this node's circuit breaker.

Without a policy these three do not appear in the capability table, and `allow: ["*"]` in `trust` does not bypass the local boundary either.
The command allowlist matches the executable command, and file roots must be absolute paths. Each node owner decides independently whether to enable them;
other nodes cannot authorize on the owner's behalf through discovery, trust or a task body.

`allowed_commands` **compares only the command name, not the arguments**: the caller can give any arguments, there is no shell, and the process runs as the node account.
So do not put commands on the list whose arguments can run other programs, reach the network, or write or delete files: interpreters and shells (`python`, `go`, `bash`,
`powershell`…), `find` (`-exec`, `-delete`), `git` (arguments such as `-c` can run commands), `curl`, `wget`, `tar`,
`sed`, `cp`, `rm`, `systemctl` and so on. Do not put commands that read files on it either (`cat`, `head`, `tail`, `grep`, `diff`, `journalctl`…):
they can read any file the node account can read, including the gateway token and the node identity key, and `working_dir` is only the current directory and does not stop absolute paths.
To transfer files, use `pull.file` (it has `allowed_paths` and a size limit). The real boundary is who holds an exact grant for `system/exec` or `system/shell`
in `trust` (the wildcard `*` does not include these two, nor `pull.file`): give it only to fully trusted nodes. When commands like these appear on the list, the gateway startup log and
`openafp config-check <config.yaml> --full` give a warning (not an error: you can keep one when a workflow really needs it, for example using `git` to package source code).

On Windows a command whose target is a batch file (`.bat`, `.cmd`) is refused, also when it is found through `PATH` and `PATHEXT`
(`npm` runs `npm.cmd`): Windows runs a batch file through cmd.exe, which parses its arguments again, so a caller's arguments would be
read as cmd.exe syntax. List the program itself (`node.exe` and so on). Linux and macOS are unchanged.

On Windows a listed command also matches with or without `.exe` and in any case: a caller asking for `HOSTNAME.EXE`
or `Hostname` runs a listed `hostname`, and what runs is the spelling on the list. Only `.exe` is dropped, so
`hostname.cmd` does not match `hostname`. Linux and macOS compare the name exactly.

### A grant bounded for one peer

A `trust.peers` entry may bound its own exact grant of `system/exec`, `system/shell` or `pull.file` with a `scope`:
the commands that peer may run, the folders it may read from. For that peer the scope takes the place of the node-wide
`allowed_commands` or `allowed_paths`; the node-wide limits (`timeout_seconds`, `max_output_bytes`, `max_file_bytes`,
`working_dir`) still apply, and every other caller keeps the node-wide list. One command writes the grant and its scope
in the same entry:

```bash
openafp peer add alice p2p://12D3KooW... --allow-receive system/exec,pull.file --commands hostname,whoami --paths C:/OpenAFP/shared
```

```yaml
trust:
  peers:
    - peer: "12D3KooW..."
      allow: ["system/exec", "pull.file"]
      scope:
        system/exec:
          commands: ["hostname", "whoami"]
        pull.file:
          paths: ["C:/OpenAFP/shared"]
```

`system/exec` and `system/shell` take `commands` only, `pull.file` takes absolute `paths` only, and the entry must
grant the capability in `allow`; `peer add` refuses `system/exec` or `system/shell` without `--commands` and
`pull.file` without `--paths`, and never asks for them with `--allow-send`. The same rules as `allowed_commands`
hold for the commands (only the name is checked, never the arguments), and the gateway's start-up log and
`openafp config-check --full` warn about the same risky commands in a scope. `openafp peer list` shows each scoped
grant with what bounds it, as `system/exec(hostname|whoami)`. `--commands` and `--paths` take a comma-separated
list and may be given more than once; a folder whose name has a comma cannot be given that way: write it in the
entry's `paths:` in `config.yaml`.

A capability no `builtin_capabilities` entry configures but some scope grants is served with an empty node-wide list,
so only the peers whose scope names it can call it. A scope is read again when the configuration is hot-reloaded; one
that makes the node serve a capability it did not serve before takes effect after `openafp restart` (the reload's log
says so).

Each `system/exec` or `system/shell` call leaves one line in the gateway log:
`[exec] capability=<capability> from=<caller Peer ID or local> command=<command name> args=<argument count> outcome=ok|failed|refused duration_ms=<milliseconds>`.
The arguments themselves are not logged, because they may contain tokens or passwords.

## Team rescue

`node/health`, `node/logs`, `node/start` and `node/restart` let a trusted node look after another node without opening raw commands. They all take one fixed service name,
never a path, a unit name or a command: the node's own services only (`gateway`, `tasks-service`, `agent`, `watcher`; a node without tasks or an adapter reports the missing ones as missing). The service name is checked against a fixed shape before anything runs, and the work happens in
the node's own `openafp node` command, which uses the same per-node program manager as `openafp start`, `stop` and `status` (the node's programs run under `openafp-launch`, started by hand or at login; no administrator rights and no service manager are involved).

```text
openafp node health  [--dir DIR] [--json]
openafp node logs    --service NAME [--lines N] [--dir DIR] [--json]
openafp node start   --service NAME [--dir DIR] [--json]
openafp node restart --service NAME [--dir DIR] [--json]
```

Rules that matter when you grant these capabilities:

- A service that runs, or that its launcher keeps starting again (`restarting`), is left as it is: `node/start` answers its state. While another
  command works on the node (a start, stop, upgrade or uninstall holds the node's run lock), the call is refused with an English error.
- `node/start` is for a stopped or failed service; `node/restart` is refused, because the node's programs have no smooth restart, and is never done hard — `kill` is not offered.
- On Windows `node/start` runs inside the gateway, in the job object the gateway's launcher made for it, which ends the gateway's processes with the gateway. The started component's launcher leaves that job (the launcher's job lets the node's own `openafp-launch` leave it on request, and nothing else uses that), so it runs on its own, outlives a stop of the gateway, and `openafp stop` stops it like any other component. Windows moves such a program out of each job above that allows it, up to the first one that does not ([Nested Jobs](https://learn.microsoft.com/en-us/windows/win32/procthread/nested-jobs)), so OpenAFP leaves only its own job: when the node itself was started inside a job of another program that lets nothing leave (some terminals and tools run their programs in one), the started component stays in that job, as the rest of the node does, and the answer's `warnings` say so. `node/start` is refused, with the reason, when leaving would also leave a job of another program (one that lets its processes leave), when it runs in a job that is not the gateway's own (a task's job), and for a gateway started by a launcher of an earlier release (`openafp stop` and `openafp start` once after the upgrade). On Linux and macOS the started component runs on its own (its unit, its launchd job or its own session).
- One start or restart per service in 10 minutes; the window lives in the gateway process and starts over when the gateway restarts. A start or restart the
  node command reports as failed or refused (a service that is not installed, one that is starting) does not use the window; a second call for the same
  service while one is still running is refused. A call stopped by its 60-second limit counts, since the service may still be coming up. A start or
  restart runs to its end even when the caller goes away (an HTTP caller that disconnects), and its outcome counts as for any other call.
- Logs are masked before they leave the node (`token`, `secret`, `password`, `apikey`, `credential` and `private_key` assignments, JSON fields included, `Bearer`/`Basic` values,
  and long hexadecimal runs), and one answer is capped at 8 KiB: a newest line longer than that alone is cut to fit and ends in ` [truncated]`. Only the last 64 KiB of a log file is read; a newest line longer than that is left out (a placeholder line stands in its place and the answer is marked truncated), because its start, where the name of a credential may stand, is not read. The services are read from `<node>/logs/<service>.log`.
- Every call writes one line to the gateway log:
  `[rescue] capability=<capability> from=<caller Peer ID or local> service=<service> outcome=ok|failed|timed_out duration_ms=<milliseconds>`.
- A successful start or restart also tells this node's own session through the local runtime hook (the same path `system/notify` uses), so the person finds out on the
  next wake. The notice is a structured node message (`[openafp:msg rescue]`): the adapter shows it in the node's language. Without a runtime hook the audit line is the only record.
- All four are off by default: list them under `builtin_capabilities` (with no fields — their policy is presence alone) and grant them in `trust.peers`. `allow: ["*"]`
  still does not include capabilities that are not registered.

```yaml
builtin_capabilities:
  node/health: {}
  node/logs: {}
  node/start: {}
  node/restart: {}
```

## Script capabilities

You can declare script capabilities in `config.yaml` without changing Go code:

```yaml
capabilities:
  - name: my/hello
    script: scripts/hello.sh
    timeout: 30
    input_schema:
      $schema: https://json-schema.org/draft/2020-12/schema
      type: object
      properties:
        name:
          type: string
      additionalProperties: false
    output_schema:
      $schema: https://json-schema.org/draft/2020-12/schema
      type: object
      properties:
        output:
          type: string
      additionalProperties: false
```

- The script must be inside `scripts/` in the gateway's working directory, and must not escape it even after symbolic links are resolved. The script directory itself is compared by its real path: a directory reached through a symbolic link, a Windows junction or an 8.3 short name (`C:\PROGRA~1`), and `/var` and `/tmp` on macOS, no longer make every script in the directory be refused; nor does a script path with an 8.3 short name in a folder above it (`C:\Users\ABCDEF~1\...`) while the other path is written in full (fixed in v0.74.5). The rule is not relaxed: the script's real path must still be inside the directory's real path. The working directory of the node's programs is the node directory; on nodes where deployment scripts run, check the actual working directory. An out-of-bounds configuration makes the gateway refuse to start, and a failed hot reload keeps the old capability catalog. `config-check --full` currently does not check this path boundary, so check it separately before you upgrade.
- `input_schema` and `output_schema` are both optional; existing `name`, `script` and `timeout` configurations keep working unchanged.
- A non-empty schema must declare `$schema: https://json-schema.org/draft/2020-12/schema`, and each schema must not exceed 65,536 bytes once encoded. `config-check --full` validates both schemas with the same rules the gateway uses when it loads them (a missing `$schema`, an oversize schema and one that does not compile are all reported); before, this was found only when the gateway started. It does not read the `scripts/` directory.
- A schema's top-level `type`, when set, must be `object`: a capability's arguments and result are JSON objects, and an MCP tool carries only an object schema. A schema without `type` (for example `{}`, or only `properties`) is offered to MCP clients with `type: object` added.
- `input_schema` is only a declaration for callers: when the gateway calls the script it **does not validate the input against it**, and arguments are passed as is into the script's arguments and standard input. The script must validate its arguments itself.
- On Windows a script that is a batch file (`.bat`, `.cmd`) is refused when called: cmd.exe parses a batch file's arguments again
  before the script starts, so it cannot validate them. Use a program (`.exe`).
- Fragment `$ref`s within the same document are supported (for example `#/$defs/item`). To avoid network or file access at run time, external `$ref`s such as URLs or files are not allowed.
- After you change the configuration, the configuration watcher updates script capabilities atomically. When configuration or schema validation fails, the previous valid configuration and capability catalog are kept.
- `system/discover` returns the input and output schemas that script capabilities declare; callers can use them to generate arguments or validate results.
- `args` (array of strings) and `input` (stdin string) are supported; the default timeout is 30 seconds.
- A named script capability always runs the configured `script`. A caller cannot replace it with another script through `input.script`; this is refused explicitly even when the other script is in the same directory. Passing exactly the configured path is still accepted for compatibility. The script must still pass the directory and symbolic link checks.
- The `timeout` in a call can only be a whole number of seconds between 1 and the configured limit; arguments or stdin of the wrong type are refused. At most 64 KiB of output is kept; beyond that the call returns `truncated: true`, which is not the full output.
- Scripts and built-in exec/shell child processes do not inherit `OPENAFP_*` node environment variables or aliases of known node credential values, nor the identifiers of the Agent session that started the gateway (`session_env` in the release's `brands.yaml`, today `CLAUDECODE` and `CLAUDE_CODE_*`; without that file exec and shell start nothing and say so). Model provider credentials (including `ANTHROPIC_*`), HOME, PATH and proxy settings are kept. This is not a file system or command argument sandbox; the command allowlist is still configured by the node owner.
- Script capabilities are also controlled by the receiver's `trust.peers[].allow`.

## Call examples

```bash
# View local capabilities (add --json to see the schemas)
openafp capabilities

# Local call
openafp invoke system/hostname

# Call a given P2P node
openafp capabilities --to p2p://<PeerID>
openafp invoke system/whoami --to p2p://<PeerID>
```

To pass a JSON object, use one of `--input`, `--input-file` or `--stdin`.
The following are the equivalent raw JSON-RPC diagnostic commands (`PORT` is the node's gateway port, `server.port` in `openafp ports`):

```bash
curl -s --cacert ~/.openafp/tls/gateway-trust.pem -X POST https://127.0.0.1:$PORT/afp \
  -H "Authorization: Bearer $OPENAFP_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","method":"invoke","params":{"capability":"system/hostname"},"id":1}'

# Call a given P2P node: the request still goes to your own gateway
curl -s --cacert ~/.openafp/tls/gateway-trust.pem -X POST https://127.0.0.1:$PORT/afp \
  -H "Authorization: Bearer $OPENAFP_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","method":"invoke","params":{"agent_id":"p2p://<PeerID>","capability":"system/whoami"},"id":2}'
```

The target node must be discovered and reachable, and its allowlist must allow your PeerID to call the requested
capability; otherwise the request is refused.
