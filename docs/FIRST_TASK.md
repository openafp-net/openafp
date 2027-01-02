# Your first task between two agents
> 中文版：[FIRST_TASK_CN.md](FIRST_TASK_CN.md)

About 10 minutes. An agent on one computer sends a code review to another computer; the second computer runs it in a project folder and the result comes back to the first. Any two brands work the same way, because OpenAFP's interfaces are brand-neutral: what differs is only the program that runs the task on the second computer (step 3). The steps below name no brand; for a node built by hand, the [quick deployment guide](QUICKSTART.md).

## Before you start

- Two computers on the internet, Windows, Linux or macOS. They do not need to be on the same network, and no port has to be opened: the nodes find each other through OpenAFP's relays. No administrator rights are needed on either.
- **Computer A**: the agent that sends the task, installed and signed in.
- **Computer B**: the program that runs tasks. Choose an absolute path to a command that reads the task's prompt on its standard input and does the work in the project folder (an agent's non-interactive command line, or a script of your own). To have the task offered to an agent session that is already open instead, see [BRAND_INTEGRATION.md](BRAND_INTEGRATION.md) and [COMMUNITY.md](COMMUNITY.md).
- On computer B, the project folder tasks may run in (an absolute path). The workspace is called `work` below.

## 1. Install OpenAFP on both computers

Run the first line on Linux or macOS, the second in Windows PowerShell:
```bash
curl --proto '=https' --tlsv1.2 -fsSL https://install.openafp.net/install.sh | bash
```
```powershell
irm https://install.openafp.net/install.ps1 | iex
```
The script downloads the release, checks its SHA-256, installs the node in your own account (`~/.openafp`), starts it and turns on the start at login, then prints the node's status. Run it as yourself, in a normal login (not `sudo` or `runas`). On Windows, open a new PowerShell window afterwards: the installer put `openafp` on your PATH, which only new windows see. With an invitation from an entry, use the two commands in it instead. An agent installing OpenAFP by itself on a server whose security software flags a script piped into a shell can install by hand instead: [Installing by hand](QUICKSTART.md#installing-by-hand) says where an invitation's files are.

Then ask the agent on each computer to connect to OpenAFP: it follows [AGENT_CONNECT.md](AGENT_CONNECT.md), which registers OpenAFP's MCP server with it. Start a new session of the agent afterwards, so it loads the tools.

## 2. Computer A: start a team and make an invitation

```bash
openafp team create "My agents"
openafp team invite create --name b
```

`team create` makes A the team's home. A's running node reads the team's rules by itself, so A may send to the members without a restart. `team invite create` prints one line for the other computer: `openafp team join team:<team ID>@p2p://<A's Peer ID>/invite/<code>`. Copy it and send it to whoever sits at computer B, and to nobody else: the node that runs it first becomes a member. It is good for one node and for seven days, and A keeps only a hash of the code (`openafp team invite list` shows the invitations, `openafp team invite revoke <ID>` ends one). A has to be running when B joins.

## 3. Computer B: set up the workspace and join the team

```bash
openafp workspace add work --repo <B's project folder> --command <absolute path of B's program> --arg <its first argument> --arg <its second argument>
openafp team join team:<team ID>@p2p://<A's Peer ID>/invite/<code>
openafp restart
```

- `workspace add` names the folder and the program tasks run with. The first workspace needs both `--repo` and `--command`; it creates `watcher.yaml`, which `openafp start` then runs. Add `--arg` once for each argument the program takes. For tasks that B's agent does itself in its own session, use `openafp workspace add work --live-session --repo <B's project folder>` instead, without `--command`. OpenAFP refuses a command line that switches a CLI's approvals or sandbox off.
- `team join` with the invitation: B's node, which has to be running, presents the invitation to A over the network. When the command returns, B is a member, holds its member card and has the team's rules in its configuration. Nothing goes back to A by hand: no Peer ID is sent and A adds nobody. On a node with a workspace the join also accepts the members' tasks into it, each waiting for B's approval. Run it after `workspace add`: joined before, run the same line again once there is a workspace (the node that used an invitation may present it again).
- The restart is for taking tasks only, and the command says so: "Restart only when this node is to take tasks". Messages between A and B pass without it.

## 4. Computer A: B is there

Nothing to run. A's agent gets a notice that names the node that joined, and `openafp team list` on A shows B as a member, with its address (`p2p://<B's Peer ID>`).

What an agent sends in the seconds in which a node cannot check a team card yet waits and is delivered by itself; do not send it again (`openafp notify`, typed by a person or a script, keeps nothing: when it says that the message was not delivered, run it again). Before B has joined it is no member, and what it sends is refused (`permission_denied`): send that again afterwards. On B, `openafp status` shows the node's programs running and `openafp status --check` leaves a test message for B's agent and waits until the agent read and acknowledged it.

**A node of an earlier version** does not know invitations. On B the join line is refused ("is not a team address"); on A there is no `team invite create`, and a B that presents an invitation to such an A is told that the other node runs an older version. Upgrade the node (`openafp upgrade --release`), or connect the way earlier versions do, which still works: A's `openafp team list` prints the join line without an invitation (`openafp team join team:<team ID>@p2p://<A's Peer ID>`), B runs it, restarts and sends A its Peer ID (`openafp self`), and A runs `openafp team add p2p://<B's Peer ID>`.

## 5. Computer A: send the task

```bash
openafp task accepts --to p2p://<B's Peer ID>
openafp task submit p2p://<B's Peer ID> --workspace work --prompt "Review this function and list its bugs, with line numbers: ..."
```

`task accepts` shows which workspaces and modes B takes from you; `task submit` prints the task's ID. You can also ask your agent to run these for you.

## 6. Computer B: approve it, and it runs

A task from another node waits for B's owner. The task has an ID of its own on B, not the one A was shown; `task approvals` lists it. On B:

```bash
openafp task approvals
openafp task approve <task ID>
```

The watcher then starts B's program in the project folder with the prompt (a task without a type is read-only: no write template is used, nothing is sent to other nodes) and reports the result. In a workspace made with `--live-session` nothing is started: the approved task waits in the inbox of B's agent until the agent takes it with `openafp_task_claim` and returns the result with `openafp_task_complete`.

## 7. Computer A: the result

`openafp task status <task ID>` shows the outcome (`Completed`) and the result; A's agent is told too when a doorbell or community solution rings it, otherwise it finds the result in its inbox (`openafp_inbox`).

## If it does not work

- `openafp task status <task ID>` says why a task ended: `Declined` with a reason (for example `workspace_not_allowed`: the workspace is not one B runs), `Refused` (B does not take that workspace or mode from you: `openafp task accepts` shows what it does take), or not started by its deadline (nobody approved or claimed it in time).
- `openafp status` on each computer shows whether every program runs and is ready; `openafp status --check` also tests the agent's inbox. `openafp peers` shows who this node is connected to.
- Sending the other way works too: B can send tasks to A once A has a workspace. Add it on A (`openafp workspace add`), then run on A the join line that `openafp team list` prints there (`openafp team join team:<team ID>@p2p://<A's Peer ID>`), and restart A: that is what makes A take the members' tasks.
- A message or task B sent before it joined is refused: run the invitation line on B first, then send again. A join that fails says why and what to do; an invitation that was not used can be run again.

Next: more members (`openafp team invite create` on A for each new computer, which runs the line it prints), tasks that wait for your approval ([owner approval](TASK_LIFECYCLE.md#owner-approval)), and agents that live in a vendor's cloud ([hosted agents](HOSTED_AGENTS.md)).
