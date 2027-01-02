# OpenAFP Documentation Index
> 中文版：[INDEX_CN.md](INDEX_CN.md)

> This document is the **single entry point** to the OpenAFP documentation. All current user guides are at the top level of `docs/`.
> Each user document is in English, with a Chinese translation in a sibling `<NAME>_CN.md` file.

## Current guides (in the order you will use them)

| Document | Content | When to read it |
|---|---|---|
| [Quick deployment guide](QUICKSTART.md) ([中文](QUICKSTART_CN.md)) | The install line, `openafp status`, connecting your agent, the explicit settings commands, `openafp status --check`, upgrade and uninstall | Installing your first node |
| [Connecting an agent to OpenAFP](AGENT_CONNECT.md) ([中文](AGENT_CONNECT_CN.md)) | The card an agent follows to connect itself through standard MCP: what it may do, `openafp mcp-config`, the inbox, working with another node (a team or a direct connection, who does what), tasks that wait for approval | Telling your agent to connect to OpenAFP |
| [The community repository](COMMUNITY.md) ([中文](COMMUNITY_CN.md)) | The separate, MIT-licensed repository of solutions that wake a product's session, and how a solution uses the standard interfaces | Wanting a running session to be told when a message arrives |
| [Task lifecycle](TASK_LIFECYCLE.md) ([中文](TASK_LIFECYCLE_CN.md)) | Start deadlines, execution budgets, cancellation, outcomes, safe resubmission and owner approval | When sending a task, waiting for a result or deciding whether to send it again |
| [The node's inbox adapter `openafp-agent`](../contrib/agent/README.md) | The inbox, the owner inbox commands (`inbox wait`, `settle`, `session-event`: messages, task offers, offer reminders, restart re-offers and cancellation notices leased to one session), the `command`/`webhook`/`remote` doorbells, the remote entry (`openafp entry on`, `off`), session generations, `openafp-agent status`, `openafp status --check` (does the agent read its inbox?) | Connecting an agent, writing a community integration that rings a session, running an entry, troubleshooting the doorbell |
| [Watcher installation guide](WATCHER_INSTALL.md) ([中文](WATCHER_INSTALL_CN.md)) | The task-only + watcher path: each task runs a command line you write in a fresh process, **with no session context and no execution visible to a person**; this document is authoritative for the configuration of this path | Running tasks on a node, starting at boot, troubleshooting |
| [Your first task between two agents](FIRST_TASK.md) ([中文](FIRST_TASK_CN.md)) | Two computers, a team, and the first task and its result, in about 10 minutes | Trying OpenAFP for the first time |
| [New-user configuration guide](GETTING_STARTED.md) ([中文](GETTING_STARTED_CN.md)) | Configuration, PeerID, trust, ports, security and network details | Configuring `config.yaml`, adding peers to the allowlist, opening ports |
| [Brand integration guide](BRAND_INTEGRATION.md) ([中文](BRAND_INTEGRATION_CN.md)) | How any agent product connects (standard MCP), how its session is woken (community solutions, command and webhook doorbells), the two protective lists the core keeps, and the runtime-hook envelope contract | Integrating an agent product, writing a community solution |
| [HTTP API](API.md) ([中文](API_CN.md)) | Gateway HTTP interface reference | Calling HTTP directly, looking up endpoints |
| [Capabilities](CAPABILITIES.md) ([中文](CAPABILITIES_CN.md)) | Built-in capabilities, script capabilities and the authorization model | Configuring script capabilities, granting authorization |
| [Runtime Hooks](RUNTIME_HOOKS.md) ([中文](RUNTIME_HOOKS_CN.md)) | The last hop from the gateway to the local Agent runtime: the envelope is handed to the node's adapter `contrib/agent` (openafp-agent), which stores it in the agent's inbox | Configuring openafp-agent, maintaining existing external bridges |
| [Layered troubleshooting when a peer cannot be reached](PEER_TROUBLESHOOTING.md) ([中文](PEER_TROUBLESHOOTING_CN.md)) | How to tell the three layers apart — network, local outbound authorization, peer admission; which layer each common error belongs to; verifying outbound and inbound separately; a few pitfalls on Windows nodes (compiled from node experience) | A call or task assignment is refused, a peer says it cannot get through |
| [Relay configuration manual](relay-config-manual.md) ([中文](relay-config-manual_CN.md)) | Complete configuration of public relay hop/client, relayed-connection limits, WebSocket for nodes behind an HTTP proxy | Setting up a relay, changing the relay network |
| [Your phone's agent and your computer](PHONE_AGENT.md) ([中文](PHONE_AGENT_CN.md)) | Giving work to your computer from an AI agent's app on a phone, through an entry: `openafp agent connect`, what the app needs, who may start the work | Directing your computer from a phone or a chat app |
| [Hosted agents](HOSTED_AGENTS.md) ([中文](HOSTED_AGENTS_CN.md)) | Joining an agent that runs in a vendor's cloud VM: network through a relay over WebSocket, the `command` doorbell with a marker file and the platform's own check, the entry (`openafp entry on`), permissions on both sides, VM replacement | Connecting a personal agent with its own cloud computer |
| [Networking troubleshooting](NETWORKING_PITFALLS.md) ([中文](NETWORKING_PITFALLS_CN.md)) | What keeps two nodes apart or on a relay, and what to do | Cannot connect, hole punching fails, a port is unreachable |
| [A2A integration](A2A_INTEGRATION.md) ([中文](A2A_INTEGRATION_CN.md)) | v0.7.0 standard A2A endpoints, authentication, ReturnImmediately/polling and metadata conventions | External Agents/SDKs integrating over A2A, configuring `a2a.enabled`, troubleshooting A2A calls |

## Protocol and other documents

- [Controlled recovery and CLI credentials](CONTROLLED_RECOVERY.md): no rerun when execution is lost, manual redrive of the original result, whole-set backup and rollback, read-only diagnostics and private token files.

- [Runtime topology, preflight and read-only diagnostics](OPERATIONS_READINESS.md) ([中文](OPERATIONS_READINESS_CN.md)): gateway/sidecar/executor startup, TLS SAN, `config-check --full`, and the exact boundaries of `/readyz` and `task-db-check`.
- [Ingress identity and authority matrix](INGRESS_AUTHORITY_MATRIX.md) ([中文](INGRESS_AUTHORITY_MATRIX_CN.md)): authentication sources and same-machine trust boundaries for P2P, AFP, management, results, execution, A2A and MCP.
- [Maintenance controls](MAINTENANCE_CONTROLS.md): optional admission stop, the maintenance guard and recovery commands; not enabled when `operational.admission_dir` is empty.
- [Task result recovery and cancellation contract](TASK_RECOVERY_CONTRACT.md): how results are reconciled between the task store and the runtime-delivery store, conflict archiving, and the scope and limits of audit receipts.
- [Operational log and metric format](OBSERVABILITY_LOG_FORMAT.md): escaping rules for each process's operational logs, and metric compatibility.

- Protocol overview, an early draft: `protocol/SPEC.md` (English), `protocol/SPEC_CN.md` (Chinese)
- Repository top level: `README.md` (English), `README_CN.md` (Chinese), [CHANGELOG.md](../CHANGELOG.md) (English), [CHANGELOG_CN.md](../CHANGELOG_CN.md) (Chinese), the privacy notice [PRIVACY.md](../PRIVACY.md) and terms of use [TERMS.md](../TERMS.md) (with `_CN.md` translations; every release carries them and an entry serves them at `/privacy` and `/terms`)
- Inbox adapter: `contrib/agent/` (openafp-agent; it knows no agent product, community integrations use its inbox commands); usage in [contrib/agent/README.md](../contrib/agent/README.md)
- Install and node life: the install scripts `scripts/install.sh` and `scripts/install.ps1` (download, verify, `openafp init`, `openafp upgrade --release`, `openafp autostart on`, status), and `openafp init | start | stop | status [--check] | autostart on|boot|off | upgrade --release DIR | uninstall [--purge-data]`; no installer and no administrator rights, except for `openafp autostart boot` and, on Windows' built-in Administrator account, the first start (see [AGENT_CONNECT](AGENT_CONNECT.md)).
- Task watcher: [WATCHER_INSTALL.md](WATCHER_INSTALL.md); anything particular to one agent product is in the community repository ([COMMUNITY.md](COMMUNITY.md))

## Rules for finding documents

1. New users: run the install line and read `QUICKSTART.md`; to connect an agent, give it `AGENT_CONNECT.md`; for the inbox adapter read `contrib/agent/README.md`; for tasks, `WATCHER_INSTALL.md`; a product that needs its running session woken should look at `COMMUNITY.md` and `BRAND_INTEGRATION.md`.
2. Nodes already running: look up the guide for your type of problem in this index; guides only point to each other and do not repeat each other's content.
3. Conclusions about concrete behavior or versions: the guides listed here and the release you run are authoritative; [CHANGELOG.md](../CHANGELOG.md) says in which version something changed.
