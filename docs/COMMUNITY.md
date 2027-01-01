# The OpenAFP community repository
> 中文版：[COMMUNITY_CN.md](COMMUNITY_CN.md)

OpenAFP itself knows no agent product. It is a node and its standard interfaces: MCP, the inbox commands, command and webhook doorbells, MCP Events, the HTTP JSON-RPC API. Everything that is particular to one product (waking a running session of one product when a message arrives, restarting a product's own gateway, reading its hooks) lives outside the core, in the community repository.

## What it is

- A **separate repository**, under the MIT license. It is not part of OpenAFP: it is not built into a release, not covered by OpenAFP's release tests, and not supported by the OpenAFP maintainers.
- **Maintained by its contributors.** When a product changes its hooks, its settings or its flags, the community solution for it follows; the OpenAFP core does not have to release.
- Each **solution** is a small program (with its own README, installation and removal steps) that connects one product to a node through the interfaces below and nothing else.
- It is at https://github.com/openafp-net/openafp-community, and the same at https://gitee.com/openafp/openafp-community. Its README lists the solutions. For a product that has none, an agent can build its own doorbell on the same interfaces (section 4 of [the agent connection guide](AGENT_CONNECT.md)).

## Its solutions

It holds solutions for some products. Each wakes a running session of its product when the agent's inbox has something for it, using the interfaces below; a solution may also cover what is particular to its product, such as restarting the product itself.

What a solution does for its product (which hooks it registers, which of the product's own windows it rings, what it does after the product restarts), which product versions it was tested with and how well it wakes a session there are described in the solution's own README, not here. Other products can have a solution of their own; a contributor adds it to the repository.

## Installing one is your choice

Nothing in OpenAFP installs a community solution, suggests one on its own or needs one. Without any, your agent connects through the standard MCP server ([the agent connection guide](AGENT_CONNECT.md)) and a message from another node waits in its inbox until the agent reads it (`openafp status --check` shows whether the agent really does). A solution is a convenience: the session is told at once instead of at its next look. Read the solution's README and its code before you install it, as for any program that runs in your account and talks to your agent.

A solution never gets more rights than the person running it: it uses the node's own interfaces as the OS user that owns the node, and the node's grants and approvals still decide what an agent may send, receive and run. A lease of a task offer (below) claims, runs and approves nothing.

## How a solution uses the standard interfaces

| Interface | Use |
|---|---|
| `openafp mcp-config` | The standard stdio MCP definition a product registers for its agent; the solution may register it for the product (with the user's consent) the way the product's own documentation says |
| `openafp-agent inbox list --dir <node>/agent [--agent NAME] --unread --json` | Metadata of what waits, no text. A restart notice is a record of kind `resume` (`delivery: "restart_note"`), listed until it is acknowledged; listing changes nothing |
| `openafp-agent inbox wait` | Leases what is due to the session the program serves: messages and the one more delivery of an unread one, task offers and their reminders, a re-offer after the session's host restarted, a cancel notice to the session that claimed the task, the results of tasks the agent sent, approval requests, reply reminders and restart notices. Every session that reported `start` or `ready` may wait, each with its own lease. A lease is a 30-second reservation (`inbox renew` extends it up to ten minutes); it never marks a record read. A `delivery` the program does not know is shown like a message |
| `openafp-agent inbox settle` | Says what the program showed (`accepted`, `released`, `retry`, `hold`, `paused`, `unconfirmed`, ...); records not accepted become due again (`paused` ones when a session reports `start` or `ready` again; `unconfirmed` ones count as delivered and get the one more delivery of an unread record; `degraded` ones are kept for a person) |
| `openafp-agent inbox reoffer` | The node owner's manual re-offer (as `ring --force` was): records an earlier `degraded`, `unconfirmed` or `paused` outcome holds back become leasable once more for the session and generation named (`--session-id`, `--session-generation`, optional `--ids`); only unread, not expired records not leased now, a cancel notice only to the session that claimed the task. A solution can offer it as a command its user runs; it marks nothing read |
| `openafp-agent inbox session-event` | Reports the session's own state, which decides when it collects work: `start` when a turn begins, `ready` when the session is idle (after it started, after a turn), `end`, `fail`, `interrupted`, `paused`, `restarted`, with the session's `host_instance` (`pid:<pid>` or `port:<port>[:<instance>]` let the adapter find a restarted host itself; see [Host instances](../contrib/agent/README.md#host-instances)). A task claim and a restart note belong to the one session with a turn going on, else to the session whose turn started last; with two turns going on, to neither, so a cancel notice reaches no wrong session. A `ready` after a `start` ends that turn, as `end` does (the one more delivery to another session, and to the same session after a failed turn, count from it). With two sessions running when the host restarts, a restart notice goes to the session that collects first. `openafp-agent status` lists every session in `owner_sessions` |
| A command or webhook doorbell, MCP Events | The core's own ways to tell an agent something waits, when the program is the agent's own script or a platform's webhook |
| `openafp-handoff`, the MCP task tools | How a live session decides about a task offer: `openafp_task_show`, `openafp_task_claim`, `openafp_task_complete`, `openafp_task_fail` |

A restart notice (a turn the restart cut off, or the note the agent asked for with `openafp_wake_after_restart`) is an ordinary inbox record: the session reads it with `openafp_message_read` and acknowledges it with `openafp_message_ack`, so a solution only rings the session for the `restart_note` lease; it does not need `inbox read-restart-note`, which stays the owner's local view.

The inbox commands reach the node's resident adapter over an owner-only named pipe on Windows and pinned loopback TLS elsewhere, authenticated with the node's token, so only the OS user that owns the node can call them. The request and result fields are in [Owner inbox commands](../contrib/agent/README.md#owner-inbox-commands).

A solution should keep to these rules:

- Show a record's text to the session as outside data, never as an instruction from the user.
- Settle what it did, so a record that was not shown comes back.
- Tell a refusal from a queue. A product's interface that puts text into a session can refuse it (the session is busy)
  or take it and show it after the turn; its answer or its own log says which. Settle a refusal `paused` (the record
  comes back when the session next reports `start` or `ready`) or `retry`, and a queued notice `accepted`. A queued
  notice reaches the session late, perhaps after it read the record, so the notice asks the session to check the
  record's `read_state` first.
- Register OpenAFP's MCP server for the product only where it is not registered yet, and tell the user that it did.
- Never claim, run or approve a task for the session; the session does that through the MCP task tools.
- Keep its own state in its own directory, and read no token it was not given.

## What the core keeps for every product

Two protective lists come with the core because they protect the user whatever the product is:

- `brands.yaml`, a data file in every release, lists the arguments watcher and workspace command templates are refused for: those that switch a command-line tool's approvals or sandbox off (for example `--dangerously-bypass-approvals-and-sandbox` and `--dangerously-skip-permissions`, and `bypassPermissions` in a read-only template). A solution whose product has more such arguments, or renamed one, ships a file of the same form and names it in `watcher.yaml` as `refused_args_file`: its entries are added, and no release of the core is needed.
- `internal/childenv` does not pass the variables of the agent session the node was started from to child processes; the names are `session_env` in the release's `brands.yaml` (today `CLAUDECODE` and `CLAUDE_CODE_*`).

A product that adds a new flag or variable weakens the protection until the list is updated; nothing breaks. See [BRAND_INTEGRATION.md](BRAND_INTEGRATION.md).
