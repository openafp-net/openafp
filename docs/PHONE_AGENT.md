# Your phone's agent and your computer
> 中文版：[PHONE_AGENT_CN.md](PHONE_AGENT_CN.md)

You talk to an AI agent in an app on your phone. This page lets that agent give work to your computer and read the
result, also while nobody is at the computer. It takes about five minutes and two commands on the computer.

The app reaches your computer through an **entry**: a server, yours or someone else's, that passes each call on. The
messages, the tasks and the results are kept on your computer. The entry keeps no copy of them, but whoever runs it can
see what passes through: use an entry you trust.

## What you need

- A computer that stays on (Windows, Linux or macOS), with OpenAFP installed ([quick deployment guide](QUICKSTART.md)).
  `openafp status` shows its programs ready. If the shell does not find `openafp` right after the install, open a new
  terminal.
- A **join link** of an entry, `https://<entry>/join/<invite code>`, from the person who runs it (to run one yourself:
  [Hosted agents](HOSTED_AGENTS.md)). Keep it private: whoever has it can sign an agent up there.
- An app whose agent takes a custom connector (a remote MCP server). For one that does not, see
  [An agent that cannot add a connector](#an-agent-that-cannot-add-a-connector).

## 1. On the computer: say what may be done, and where

Choose the folder the work happens in and the program that does it:

```bash
openafp workspace add work --repo /absolute/path/of/the/folder --command /absolute/path/of/the/program
```

`work` is the workspace's name; choose any. For each task the program starts in that folder and gets your request as
text on its standard input. What it prints is the answer. It can be the command an AI agent has for running without a
screen, or a script of your own. Add `--arg VALUE` once for each argument the program takes. To try it by hand, go to the
folder and run `echo 'your request' | /absolute/path/of/the/program`.

On Windows, run every command of this page in PowerShell, not in `cmd`. The program has to be one Windows starts by
itself, an `.exe`; a `.ps1` or `.cmd` file cannot be it, but PowerShell can run your script:

```powershell
openafp workspace add work --repo C:\work --command C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe --arg '-NoProfile' --arg '-ExecutionPolicy' --arg Bypass --arg '-File' --arg 'C:\work\answer.ps1'
```

A script that answers with the request and the folder's files, in any language:

```powershell
$utf8 = New-Object Text.UTF8Encoding $false
$request = (New-Object IO.StreamReader([Console]::OpenStandardInput(), $utf8)).ReadToEnd()
[Console]::OutputEncoding = $utf8
"The computer got: $request"
Get-ChildItem -Name
```

## 2. On the computer: connect the phone's agent

```bash
echo 'https://<entry>/join/<invite code>' | openafp agent connect phone --entry - --workspace work
```

This makes an agent called `phone` on your computer, lets it send tasks to the workspace `work`, signs it up at the
entry, and restarts the node when a setting changed. Then it prints three things for the phone: an address, a pairing
link, and a text for the agent.

**Who may start the work.** As the command stands, every task waits until you approve it on the computer (`openafp task
approvals` lists them). To let tasks start with nobody there, run:

```bash
openafp agent connect phone --workspace work --approval none
```

Know what that means: whoever uses the agent in that app, and whatever talks the agent into something, can then have
your computer run that program with any text. Choose a folder and a program for which that is all right. `--approval
owner` turns the waiting on again.

## 3. On the phone

1. In the app's settings, add a custom connector with the address the command printed.
2. Open the pairing link in the browser the app signs in with, then choose **Allow** on the app's sign-in page. If that
   page asks for a code, it is the one at the end of the pairing link.
3. Send the agent the text the command printed. It names your computer and the workspace, and tells the agent which tools
   to use.

Then ask for something: "Ask my computer which files are in the folder."

The agent sends the task with `openafp_dispatch`. That call returns at once, before the work is done, and may say
`delivered: false`: that is no error. The answer comes to the agent's inbox when the program ends.
`openafp_inbox` lists what came, and `openafp_message_read` gives the text. Nothing wakes the agent in the app: ask it to
look again if the work takes longer.

## Later

| To | Run on the computer |
|---|---|
| Get a new pairing link (each works once, for 24 hours) | `openafp agent connect phone` |
| See what the agent may do | `openafp agent show phone` and `openafp peer list` |
| End it: the entry forgets the agent and its sign-ins at once | `openafp agent unenroll phone` |
| Delete the agent with its messages and results too, after that | `openafp agent remove phone --yes --purge`, then `openafp peer remove phone` |

Running `connect` again never uses the invite a second time while the entry knows the agent, and it does not end the
sign-ins that are there. Leave `--workspace` out for an agent that only sends messages to your computer.

## An agent that cannot add a connector

An agent that can send HTTPS requests itself can use a key in place of the pairing link. On the computer:

```bash
openafp agent connect phone --show-key
```

The agent uses the printed address as an MCP server over streamable HTTP, for example with an MCP client library, and
sends the key with every request as the header `Authorization: Bearer <key>`. The key is a password for the agent
`phone`: give it to nobody else. `openafp agent unenroll phone` ends it.

The tool calls are the same. To send a task, `openafp_dispatch` takes:

```json
{"action": "submit", "to": "p2p://<your computer's address>", "workspace": "work", "prompt": "List the files in this folder."}
```

## If it does not work

- **No answer comes.** `openafp task approvals` on the computer: the task may be waiting for you. `openafp status` shows
  whether the node runs its workspace.
- **The call says the computer cannot be reached.** It is off, asleep or offline. Nothing is kept for later: ask again
  when it is back.
- **The entry refuses the join link.** It is used up or has expired: ask for another one. What `connect` had already set
  on the computer stays, and the same command with the new link goes on from there.
