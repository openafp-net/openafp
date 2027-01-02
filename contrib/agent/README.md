# openafp-agent: the node's inbox adapter

[中文：任务结果与取消提醒](README_CN.md)

openafp-agent is the receiver behind the gateway's runtime hook. It takes each delivery
from the gateway, stores it in a private inbox **before** answering, serves the agent one
MCP control surface (`openafp_*` tools) and sends the agent's replies through the local
gateway. It is brand-neutral: it knows no agent product. How an agent finds out that
something is waiting is one of these, all of them standard:

- **The inbox itself** (the default, binding `brand: "mcp"`): the agent lists it with
  `openafp_inbox` and reads with `openafp_message_read`; the owner's inbox commands
  (below) lease what is due to a program that rings a session, and a community
  integration is such a program.
- **A command of your own** (`brand: "command"`), **a webhook** (`brand: "webhook"`) or
  **MCP Events** and the **remote entry** (`brand: "remote"`) for an agent in a vendor's
  cloud: [Doorbells](#doorbells).

Ringing a product's own window (Claude Code, Codex, Hermes, WorkBuddy and the like) is not
in the core: those are community integrations that use the inbox commands below.

## Owner inbox commands

`openafp-agent inbox list|wait|settle|session-event|reoffer` is the interface a program uses to
hand the inbox's contents to one agent session (`reoffer` is the node owner's own). All of them take `--dir DIR` (the adapter
directory, `<node>/agent`; the node directory names it too) and optionally `--agent NAME` (a registry agent; the default is
the node's own agent). The Windows service accepts them on its named pipe, owner only;
other systems use pinned loopback TLS. Both authenticate the node token, so only the OS
user that owns the node can use them. Remote clients keep the MCP tools and their own
authorization.

Each record names `reply_to`, the address to answer its sender at (the sending agent when it is not its node's
default agent, else the node; always `p2p://<ID>`, absent for this node's own records), and `owner_alias`, the name the
node's owner gave that address in `config.json` `peers` (absent when there is none, and for a tenant agent; the owner
names a peer with `openafp peer add NAME p2p://<ID>`, which grants nothing). A doorbell
shows these, never the sender's own label, which is text from outside the node.

**Calling the interface directly.** A program that keeps running beside a session (a plugin or a service of the
product) can talk to the owner inbox itself instead of starting `openafp-agent` for each step; a hook that runs once
per turn uses the commands. `openafp-agent inbox endpoint --dir DIR [--agent NAME] --json` prints
`{"version":1,"transport":"tls"|"pipe","pipe":...,"url":"https://127.0.0.1:<port>","server_name":"127.0.0.1","certificate":...,"token_file":...,"token_key":"OPENAFP_RUNTIME_HOOK_TOKEN"}`
(never the token; with `--agent` also the agent's ID, `agent`). `token_file` is the node's `env/openafp.env`: plain
`KEY=value` lines, without quotes or `export` (skip empty lines and lines that start with `#`, and allow a UTF-8
byte order mark and CRLF line ends); the token is the value on the line whose key is `token_key`. Send `POST <url>/openafp/agent/inbox/<list|wait|settle|renew|session-event|reoffer|claim-receipt>` with
`Authorization: Bearer <the token_key value from token_file, read for each call>`, `Content-Type: application/json` and
`OpenAFP-Inbox-Version: 1`; the body and the answer are the JSON the commands read and print. On Windows connect to the
named `pipe` and speak TLS over it; elsewhere connect to the URL. Over the pipe nothing listens on a port: the URL
only names the server, and a node `openafp init` made on Windows gives port 0 (`https://127.0.0.1:0`). Trust only `certificate`, use no proxy and follow no
redirect; verify it for `server_name` (the name it is issued for, whatever loopback address the URL names, and over the
pipe). Every answer carries `OpenAFP-Inbox-Version`; a node without it is an earlier release: use the commands. 401 or
403 means the wrong token or user (do not retry); a refused connection or a 5xx means the service is away (back off).
After a refused connection, ask `inbox endpoint` again before the next try: `openafp ports auto` may have moved the
port while your program kept running.
On Windows without the node's named pipe the service serves no owner inbox, and `inbox endpoint` refuses as the
commands do (`openafp pipes on`).

`list` prints metadata only, as JSON with or without `--json` (as `inbox endpoint` does):
`openafp-agent inbox list --dir DIR --unread --json`. A restart notice (see
[After a restart](#after-a-restart)) is a record like any other, with `kind: "resume"` and
`delivery: "restart_note"`, listed until it is acknowledged. Listing changes nothing. For an MCP-only binding
(`brand: "mcp"`, the default) `wait`, `settle` and `session-event` each read one JSON
object on stdin, so a receipt never appears in a command line. Every request carries the
binding's current session generation (`openafp-agent generation --dir DIR [--agent NAME]`) and an opaque
`session_id` that names the session the program serves.

| Operation | Request fields | Result |
| --- | --- | --- |
| wait | Optional `wait_ms` (0-60000, default 0), `limit` (1-100, default 20), `metadata_bytes` (default 65536), `text_budget` (0-65536 characters, default 0: no text) | `reserved` returns ordered metadata, record IDs, a delivery token and a 30-second lease (extended with `renew`); with `text_budget`, also `text`, the doorbell text to put into the session as it is, and `text_record_ids`, the records it shows ([The doorbell text](#the-doorbell-text)). Every session that reported `start` or `ready` in the generation may wait, each with its own lease: a record one session holds is not leased to another, and another session's report takes back nothing. `timeout` returns no work (or the session's own lease is still out). `paused` says the session's own last event suspended it, `session_mismatch` that the session never reported in this generation while others did, `superseded` that the generation moved on. An oversized first record returns `budget_too_small`. |
| settle | `delivery_token`, `record_ids`, `outcome`, optional `reason`. A `hold` requires `hold_until` in RFC 3339 format. | A settle that is taken answers `settled`; `invalid_receipt` that the token is unknown or another lease holds its records now. The outcome `accepted` confirms just the submitted subset; the other leased IDs become available again. Use `released` with an empty ID list when nothing was shown. `retry` delays the record: an offer follows its schedule; anything else waits one minute, then 2, 4 and so on up to 30 minutes, and `status` shows `ring_retrying` after three in a row. `hold` uses the supplied time and counts for nothing. `paused` (the session cannot show it now) keeps the record back until the session reports `start` or `ready` again, then offers it again. `unconfirmed` and `degraded` keep the record for manual review: it is not offered again by itself, and `status` lists it (`owner_review`). The same receipt sent again answers `settled` and changes nothing more. |
| renew | `delivery_token` | Extends the session's live lease by 30 seconds, up to ten minutes after it was reserved, while a program shows a long list. `renewed` returns the new `lease_until`; `lease_limit` says the ten minutes are reached (settle what was shown); `invalid_receipt` that the lease lapsed, was settled or is another session's. A settle after the lease lapsed is still taken while no later lease holds any of its records. |
| session-event | `event_id`, `event`, `host_instance`, `occurred_at` (RFC 3339), optional `turn_id`, `visible` and `idle_wake` | `start` says a turn begins (with its `turn_id` when the product has one); `ready` says the session is idle and can take work (after the session started, after a turn ended). Both let the session collect work. `end`, `fail`, `interrupted`, `paused` or `restarted` suspends that session's collection until its next `start` or `ready`. Each session's events are ordered by themselves: a duplicate, and an event older than the same session's last one, return `ignored` (the end of the turn before the one the session runs now still decides that turn); another session's events are never compared. The order is the reporting program's `occurred_at`: after that machine's clock steps back (a time correction, a resumed virtual machine), the session's events are `ignored` until its clock passes its last event's time again, so a solution reports the session's state again then (or starts a new session). An `end`, `fail` or `ready` with the `turn_id` of the `start` just before it is taken all the same: give the `turn_id` when the product has one. A turn whose host is found gone (see [Host instances](#host-instances)) is cut off and gets an interrupted-turn notice. |
| reoffer | `session_id`, `session_generation`, optional `record_ids` (up to 100; none: every record of the binding). From the command line: `openafp-agent inbox reoffer --dir DIR [--agent NAME] --session-id ID --session-generation N [--ids ID,...]` (no stdin), or the JSON request on stdin. | The owner's manual re-offer, the way out of a delivery the program could not confirm (v0.76.6's `ring --force`): every record that an earlier `degraded`, `unconfirmed` or `paused` outcome holds back is leasable once more for this session. Only unread records that are still worth delivering: a message, a result, an approval notice or a reply reminder within its 24 hours, a task offer before its claim deadline and not decided, a cancellation notice only when the asking session claimed the task, a restart notice. A record that was read or acknowledged, one that expired, and one a lease holds now (it is never leased twice) are not re-offered; the record's own schedule (a hold, a refusal's back-off, an offer's reminder times) still applies, and the next `wait` leases it when it is due. `ok` returns the IDs made leasable again in `record_ids`, and for each named record left as it was a `skipped` entry with `record_id` and `reason`: `read`, `expired`, `decided`, `leased`, `not_claimant`, `not_held` (nothing holds it back), `not_deliverable` (the inbox does not lease it) or `not_found`. `session_mismatch` says the session never reported in this generation while others did, `superseded` that the generation moved on. A reoffer marks nothing read and claims, runs or approves nothing; the adapter's audit log records it (`inbox_reoffer`). |
| claim-receipt | `session_id`, `session_generation`, `record_ids` (the one task offer the session claimed), `receipt` | The session that claimed a task proves it, right after `openafp_task_claim` succeeded (its tool hook), so a cancellation notice reaches it, not the session the adapter guessed (see Cancellation notices below; v0.76.6 tied a claim to the session the same way). `receipt` is the `hook_receipt` of that tool's answer (its structured content): only the first successful local claim of an offer gets one, and only that session's tool hook sees it; it is not the task's execution credential. `ok` when the claim is now this session's, or already was; `refused` when the receipt is not the claim's, the claim is of another session generation, or another session reported it first; `not_found` for no offer of the binding claimed locally by that ID (a claim through the remote entry has no receipt). It claims nothing itself. |

**Answers and exit codes.** Every answer is one JSON object that starts with `schema_version` (1) and
`status` (the words in the table). A record, in `wait`'s `records` and in `list`, carries `record_id`,
`message_id`, `source_peer` (the sender's Peer ID), `kind`, `capability`, `received_at`, `read_state`
(`unseen` in `wait`; `unseen` or `seen` in `list`, which leaves acknowledged records out), `ring_state`
(`pending`, `accepted` or `failed`), `bytes` (the size of
the text, which is never in it), `reply_to` and `owner_alias` (above), and for a task `task_id` and
`expires_at`. A record that stands for a [standard task event](#the-standard-task-events) also names it in
`event`, with its task in `task_id`, and a result notice or a start-failure notice its `reason_code` (the
ending's reason code, or the code the task could not start with); each is absent when there is none. `wait` adds `delivery` ([What a lease holds](#what-a-lease-holds)), and `list` shows
`delivery_outcome` once a lease of the record was settled. A command exits 0 when the adapter answered
with a result (`ok`, `reserved`, `timeout`, `settled`, `ignored`, `paused`, `renewed`, ...; also
`claim-receipt`'s `refused` and `not_found`, which answer about the record), 1 when it refused the
request (`superseded`, `session_mismatch`, `invalid_receipt`, `budget_too_small`, `invalid_event_time`,
`lease_limit`, `managed_by_preset`, `unknown_agent`, `store_error`, and `list`'s `invalid_query` or
`invalid_cursor`: the JSON on stdout still says which) or could not be reached (the reason on stderr),
and 2 when the command checked its own command line or request and found it not valid
(`invalid_query` on stderr, nothing sent). Over the interface itself a result comes with HTTP 200, a
refusal with 409 (`unknown_agent` 404, `store_error` 500, `invalid_query` and `invalid_cursor` 400),
and a wrong token or user with 401 or 403 and no JSON.

### The doorbell text

A program need not write the notice it puts into the session: `wait` with `text_budget` (the
characters it may take; the command `inbox wait --text` asks for 12000) answers with `text`, in the node's
language, and `text_record_ids`. The text starts with a line that says it is the OpenAFP doorbell, not
an error, and how the session reads and answers through MCP; then one line for each record: its
`record_id`, what it is, who sent it (the name the node's owner gave the sender, else the end of its
Peer ID), its size, its `message_id` and `correlation_id`, and whether it rings again; under a task
offer its task, type, scope and claim deadline, under a cancellation notice what to do. It never holds
a message's text, nor a name or ID the sender chose that could read as words. A record whose lines
do not fit is left out of it, and out of `text_record_ids`: settle `accepted` with `text_record_ids`
once the text reached the session (the other leased records become available again), or `released`
with none when nothing was shown.

`openafp-agent inbox wait --text` prints the answer as lines, for a program written in a shell that has
no JSON reader: the status on the first line (`timeout`, `paused`, `superseded`, ...); for a lease
(`reserved`) the delivery token on the second, the IDs the text shows on the third (separated by
spaces, empty when none fits) and the text in the rest. The exit codes are the command's usual ones.

```
reserved
<delivery token>
ab62b67e6deb87aa10e427f7bf9f54c4
OpenAFP doorbell (not an error): new records, metadata only. Read a message with the MCP tool ...
- Record ab62b67e6deb87aa10e427f7bf9f54c4: message from nodeb, 59 bytes, message_id 48c504cc-582a-4aaa-bbff-47830817f389
```

### A minimal doorbell

One round of a doorbell program, with the answers a node gave (the IDs are examples; the delivery
token is left out). Each command reads one JSON object on stdin and prints one line of JSON, spread
over lines here. For an agent other than the node's default one, add `--agent NAME` to every command,
`generation` included: with the default agent's generation, its requests are refused as `superseded`
as soon as the two generations differ.

1. When the program starts, and again after a `superseded` answer, read the generation (the number the
   command prints, `0` for a new binding), and pick a `session_id` for the session the program serves:

   ```
   openafp-agent generation --dir <node>/agent
   0
   ```

2. Report the session's state with `openafp-agent inbox session-event --dir <node>/agent`: `start`
   when a turn begins, `ready` when the session is idle and can take work:

   ```json
   {"session_id":"s1","session_generation":0,"event_id":"e2","event":"ready","host_instance":"pid:<the host's process ID>","occurred_at":"2026-12-06T10:45:49.187Z","visible":true,"idle_wake":true}
   ```

   The answer is `{"schema_version":1,"status":"ok"}`; the same event sent again answers `ignored`.

3. Wait for work with `openafp-agent inbox wait --dir <node>/agent` (`wait_ms` up to 60000):

   ```json
   {"session_id":"s1","session_generation":0,"wait_ms":60000,"limit":20}
   ```

   The answer is `{"schema_version":1,"status":"timeout"}` when nothing came in that time, or a lease:

   ```json
   {
     "schema_version": 1,
     "status": "reserved",
     "delivery_token": "<token>",
     "lease_until": "2026-12-06T10:47:17.3287069Z",
     "record_ids": ["ab62b67e6deb87aa10e427f7bf9f54c4"],
     "records": [
       {
         "record_id": "ab62b67e6deb87aa10e427f7bf9f54c4",
         "message_id": "48c504cc-582a-4aaa-bbff-47830817f389",
         "source_peer": "<sender Peer ID>",
         "kind": "message",
         "capability": "system/notify",
         "delivery": "message",
         "received_at": "2026-12-06T10:46:14.0915831Z",
         "read_state": "unseen",
         "ring_state": "pending",
         "bytes": 59,
         "reply_to": "p2p://<sender Peer ID>",
         "owner_alias": "nodeb"
       }
     ]
   }
   ```

4. Put a short notice into the session: who sent it (`owner_alias`, else `reply_to`), what kind, and
   the `record_id`; never the text, which the session reads itself with `openafp_message_read`. Add
   `"text_budget":12000` to the wait request (or run `inbox wait --text`) and the node writes that
   notice for you: put `text` into the session as it is ([The doorbell text](#the-doorbell-text)).

5. Settle the lease within its 30 seconds with `openafp-agent inbox settle --dir <node>/agent`:
   `accepted` for the records whose notice reached the session, `released` with an empty
   `record_ids` when the program showed nothing (the records are offered again at once), or `paused`
   when the session cannot take a notice now (they come back after its next `start` or `ready`):

   ```json
   {"session_id":"s1","session_generation":0,"delivery_token":"<token>","record_ids":["ab62b67e6deb87aa10e427f7bf9f54c4"],"outcome":"accepted"}
   ```

   The answer is `{"schema_version":1,"status":"settled"}`. `accepted` is a delivery, not a read: the
   record stays `unseen` until the session reads it.

Then the program waits again. When the session starts a turn or goes idle, it reports that first
(step 2): a session that reported `end`, `fail` or `paused` gets nothing until its next `start` or
`ready`.

### Doorbell skeletons

Two programs that do the round above for one session, each with one blank to fill: the line that puts
the node's doorbell text into the session through your product's documented command or local API.
They run the node's own `openafp-agent` (`<node>/bin/openafp-agent`, `.exe` on Windows), not whichever
one `PATH` finds first: with several nodes on one machine that would be another node's program. Run one
beside your product (a hook can start it, a plugin can run it); it reports the session `ready` once,
then waits, puts each doorbell text into the session and settles the lease: `accepted` when the text
went in, `retry` when it did not (the node tries again later), `released` when no record fit.
Settings, as environment variables (sh) or parameters (PowerShell): the node directory (`NODE`,
`-Node`; default `~/.openafp`), the program (`AGENT_EXE`, `-AgentExe`; default the node's), a named agent
(`AGENT`, `-Agent`), a name for the session (`SESSION_ID`, `-SessionId`) and its host (`HOST`,
`-HostInstance`; default this program's own process: give the product's process as `pid:<pid>` or
its local API as `port:<port>`, see [Host instances](#host-instances)). A program that reports turns (`start`, `end`) does more than these
two do; they are a start, and the same structure can be written in any language.

#### The sh skeleton

```sh
#!/bin/sh
# OpenAFP doorbell skeleton (POSIX sh). Fill in deliver(); nothing else needs to change.
NODE=${NODE:-$HOME/.openafp}
AGENT_EXE=${AGENT_EXE:-$NODE/bin/openafp-agent} # the node's own program, never another node's on PATH
SESSION_ID=${SESSION_ID:-doorbell-$$}
OWN=$$
if [ -r /proc/$$/winpid ]; then OWN=$(cat /proc/$$/winpid); fi # Windows (Git Bash, Cygwin)
HOST=${HOST:-pid:$OWN}

# deliver FILE puts the text in FILE into the session as it is: 0 when it went in.
deliver() {
  return 1 # THE BLANK: your product's command, for example: your-product send --session "$SESSION_ID" < "$1"
}

agent() {
  if [ -n "${AGENT:-}" ]; then "$AGENT_EXE" "$@" --dir "$NODE/agent" --agent "$AGENT"
  else "$AGENT_EXE" "$@" --dir "$NODE/agent"; fi
}
generation() { GEN=$(agent generation) || GEN=; }
EVENT=0
ready() {
  EVENT=$((EVENT + 1))
  printf '{"session_id":"%s","session_generation":%s,"event_id":"%s-%s-%s","event":"ready","host_instance":"%s","occurred_at":"%s"}' \
    "$SESSION_ID" "$GEN" "$SESSION_ID" "$OWN" "$EVENT" "$HOST" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" |
    agent inbox session-event >/dev/null
}
settle() { # settle TOKEN OUTCOME [ID ...]
  token=$1 outcome=$2 ids=
  shift 2
  for id in "$@"; do ids="$ids${ids:+,}\"$id\""; done
  printf '{"session_id":"%s","session_generation":%s,"delivery_token":"%s","record_ids":[%s],"outcome":"%s"}' \
    "$SESSION_ID" "$GEN" "$token" "$ids" "$outcome" | agent inbox settle >/dev/null
}

WORK=$(mktemp -d) || exit 1
trap 'rm -rf "$WORK"' EXIT
trap 'exit 0' INT TERM
GEN=
while :; do
  if [ -z "$GEN" ]; then
    generation
    if [ -z "$GEN" ]; then sleep 5; continue; fi # the node is away
    ready
  fi
  printf '{"session_id":"%s","session_generation":%s,"wait_ms":60000}' "$SESSION_ID" "$GEN" |
    agent inbox wait --text >"$WORK/answer"
  case $(sed -n 1p "$WORK/answer") in
    reserved)
      token=$(sed -n 2p "$WORK/answer")
      ids=$(sed -n 3p "$WORK/answer")
      sed 1,3d "$WORK/answer" >"$WORK/text"
      if [ -z "$ids" ]; then settle "$token" released
      elif deliver "$WORK/text"; then settle "$token" accepted $ids
      else settle "$token" retry $ids; fi ;;
    timeout) ;;
    superseded | session_mismatch) GEN=; sleep 2 ;; # read the generation again and report ready
    *) sleep 5 ;; # paused, refused or not reachable: try again later
  esac
done
```

#### The PowerShell skeleton

Save it as UTF-8. It starts `openafp-agent` without a console window, so nothing flashes when a hook
or a plugin runs it; it runs on Windows PowerShell 5.1 and on PowerShell 7.

```powershell
# OpenAFP doorbell skeleton (PowerShell). Fill in Send-Doorbell; nothing else needs to change.
# Save it as UTF-8. It starts openafp-agent without a console window (nothing flashes) and reads its
# answers as UTF-8; Windows PowerShell 5.1 and PowerShell 7 run it. The same structure works in any language.
param(
    [string]$Node = (Join-Path $HOME '.openafp'),
    [string]$AgentExe = '', # default: the node's own program, never another node's on PATH
    [string]$Agent = '',
    [string]$SessionId = "doorbell-$PID",
    [string]$HostInstance = "pid:$PID"
)

if (-not $AgentExe) {
    $AgentExe = Join-Path (Join-Path $Node 'bin') 'openafp-agent'
    if ($env:OS -eq 'Windows_NT') { $AgentExe += '.exe' }
}

# Send-Doorbell puts $Text into the session as it is: $true when it went in.
function Send-Doorbell([string]$Text) {
    return $false # THE BLANK: your product's command or local API, for example: & your-product send --session $SessionId $Text
}

function Invoke-Agent([string[]]$Arguments, [string]$Request) {
    $all = $Arguments + @('--dir', (Join-Path $Node 'agent'))
    if ($Agent) { $all += @('--agent', $Agent) }
    $start = New-Object System.Diagnostics.ProcessStartInfo
    $start.FileName = $AgentExe
    $start.Arguments = ($all | ForEach-Object { '"' + $_ + '"' }) -join ' '
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardInput = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $start.StandardOutputEncoding = New-Object System.Text.UTF8Encoding($false)
    try { $process = [System.Diagnostics.Process]::Start($start) } catch { return '' }
    $errors = $process.StandardError.ReadToEndAsync()
    $process.StandardInput.Write($Request)
    $process.StandardInput.Close()
    $answer = $process.StandardOutput.ReadToEnd()
    $process.WaitForExit()
    $null = $errors.Result
    return $answer
}

function Send-Request([string[]]$Arguments, [hashtable]$Fields) {
    $Fields.session_id = $SessionId
    $Fields.session_generation = $script:Generation
    return Invoke-Agent $Arguments (ConvertTo-Json -InputObject $Fields -Compress)
}

$script:Generation = $null
$script:EventNumber = 0
while ($true) {
    if ($null -eq $script:Generation) {
        $text = (Invoke-Agent @('generation') '').Trim()
        if ($text -notmatch '^\d+$') { Start-Sleep -Seconds 5; continue } # the node is away
        $script:Generation = [long]$text
        $script:EventNumber++
        $null = Send-Request @('inbox', 'session-event') @{ event_id = "$SessionId-$PID-$($script:EventNumber)"; event = 'ready';
            host_instance = $HostInstance; occurred_at = [DateTime]::UtcNow.ToString('o') } # 'o': the same on every regional setting
    }
    $lines = (Send-Request @('inbox', 'wait', '--text') @{ wait_ms = 60000 }) -split "`n"
    switch ($lines[0].Trim()) {
        'reserved' {
            $token = $lines[1].Trim()
            $ids = @($lines[2].Trim() -split ' ' | Where-Object { $_ })
            $text = ''
            if ($lines.Count -gt 3) { $text = $lines[3..($lines.Count - 1)] -join "`n" }
            if ($ids.Count -eq 0) { $outcome = 'released' }
            elseif (Send-Doorbell $text) { $outcome = 'accepted' }
            else { $outcome = 'retry' }
            $null = Send-Request @('inbox', 'settle') @{ delivery_token = $token; record_ids = $ids; outcome = $outcome }
        }
        'timeout' { }
        { $_ -eq 'superseded' -or $_ -eq 'session_mismatch' } { $script:Generation = $null; Start-Sleep -Seconds 2 } # read it again, report ready
        default { Start-Sleep -Seconds 5 } # paused, refused or not reachable: try again later
    }
}
```

### What a lease holds

A lease is a reservation, nothing more: it never marks a record read, never claims, runs
or approves a task. Each leased record says what it is in `delivery` (beside `kind`,
`capability`, `task_id` and `expires_at`):

| `delivery` | What it is | When it is offered |
| --- | --- | --- |
| `message` | An ordinary message (`system/notify`) | Once it arrives, while it is unread, until 24 hours have passed; a refused delivery retries after a minute, then after 2, 4 and so on up to 30 minutes |
| `task_offer` | A task offer waiting for the agent's decision | When it arrives, until it is read, decided in openafp-handoff, or past its claim deadline (`expires_at`) |
| `task_reminder` | The same offer again | On the offer schedule after each delivery, taken or refused: 1, 2, 5, 10, 30 and 60 minutes, then every hour, each delay within +/-20 % (taken from the offer ID and the count, so every process computes the same time); a delivery the client held back (`hold`) does not count |
| `message_reminder` | An ordinary message delivered and still unread, once more | Once after the host of the session that had it restarted, and once more otherwise, as v0.76.6 rang it once more: to another session after a turn of the first one that began after the delivery ended, or after 30 minutes; to the same session only after a failed turn, at its next turn end or ten minutes after the failure. A delivery the program settled `unconfirmed` counts as delivered. Besides, the session that took it gets it again once a turn of it ended after the delivery, at most 3 times, once per turn end (v0.76.6's turn-end re-offer), and only in a `wait` with `wait_ms` 0, the session's own hook asking in its turn (such as its Stop): a doorbell the host took without running a turn still reaches the session, and a program that waits only while the session is idle never gets it, so the reminder never wakes a session by itself. |
| `task_reoffer` | The same offer once more | When the host of the session that reported last restarted after the offer was delivered: an event `restarted`, the same session reporting another `host_instance`, or a host the adapter can check found gone ([Host instances](#host-instances)); once for each restart. Another session beside a host that still runs is another window, not a restart: its offers come on their schedule |
| `task_cancel` | The sender cancelled a task | Only to the session that claimed the task, see below |
| `result` | The result of a task this agent sent | Like a message, once, without reminders |
| `approval` | A task that waits for the node owner's approval (to an approver agent) | Like a message, once, without reminders; the lease approves nothing (`openafp_query` action `approvals`, `openafp_dispatch` action `approve` or `decline` do) |
| `reply_reminder` | A send of this agent got no answer by its deadline | Like a message, once, without reminders |
| `task_progress` | New progress of a task this agent sent (`task.progress`) | Like a message, once, without reminders; a newer note of the same task closes the older one still unread (`auto_ack_reason: progress_superseded`) |
| `start_failed` | A task sent to this agent could not start on this node (`task.start_failed`) | Like a message, once, without reminders |
| `restart_note` | A restart notice: a turn the restart cut off, or the note the session asked for before its host restarted | When it is stored, as a message is, see [After a restart](#after-a-restart) |

An offer the agent opened (`openafp_task_show`) is no longer offered. After six deliveries
of one offer with no claim and no decision the node's owner gets the usual notice
(`offer_silent` in the audit log and in `status`); the offer keeps waiting. Task offers of
a node with `tasks.accept_from ... approval` wait for the owner's approval first and are
never offered before it, and the agent still claims, completes or fails through the MCP
task tools: the lease changes nothing about who may run what. A program that meets a
`delivery` it does not know shows the record as it shows a message (`kind` and `capability`
say what it is) and settles it; other records stay in `inbox list` and are read through MCP.

**Cancellation notices.** When the sender cancels a started task, the adapter stores a
record of kind `reminder`, capability `openafp/task-cancel`, message ID
`cancel-<offer ID>`. Only the session that claimed the task is offered it: a local claim
(`openafp_task_claim` of the stdio MCP server) is tied to a session only while that is
unambiguous, because an MCP call names no session itself: the one session of the
generation whose last `session-event` is `start` or `ready`, or with none active the one
session that reported in or waited (`inbox wait`) within 24 hours. The claim's record keeps that session ID and
generation (`hook_session_id`, `hook_session_generation`; `hook_claim_unresolved` when no
session had reported or more than one was active, as when two windows of one product share
the binding). When the claimant is unknown (a claim through the remote entry, an ambiguous
claim, a notice whose offer could not be read), of an older generation, or another session
than the one that asks, the notice is not leased to anybody: it stays in the inbox, unread,
for the agent to read through MCP, rather than reaching another working session. A program
whose host shows a tool hook the tool's result settles the guess: its `claim-receipt` with
the claim's `hook_receipt` names the claimant (first report wins), the record keeps that
session, and a notice already waiting goes to it, even one the guessed session had leased
(its settle does not count it).

### Clients and restarts

A program that rings a session reports the session with `session-event` (at least `start`
or `ready` with a `host_instance`, see [Host instances](#host-instances)) and then loops: `wait`,
show what was leased in the session, `settle` with what it showed (`renew` while it shows a long
list). A reader that dies after `wait` leaves a lease that lapses after 30 seconds; the records are
offered again with a new token, and the dead reader's token settles them only while no later lease
holds them. The 64 most recent receipts per binding make a repeated receipt safe.
`openafp-agent status` shows the session as it last reported (`owner_session`), every session
the node keeps with its last event, host and time (`owner_sessions`), and when its host last
restarted (`host_restarted_at`). The node keeps 32 sessions per binding; to make room it lets
go of the one it heard from longest ago, a report or a wait counting (a session that sits idle
and waits stays).

### Host instances

`host_instance` names the run of the program the session runs in, so the adapter can tell a restart
of that program from another window of the same agent. Two forms are checked by the adapter itself:

- `pid:<pid>`: the process the session runs in. The adapter reads its start when the report
  arrives (on Linux the clock ticks since boot, which setting the clock does not move; elsewhere the
  creation time) and keeps `pid:<pid>@<start>`; the host is gone once that process has ended (a later
  process with the same ID is another host).
- `port:<port>[:<instance>]`: a local API the session is served from. The host is gone once
  `127.0.0.1:<port>` takes no connection, or another instance reports the same port.

Any other value is opaque: compared as text only. Then only the session itself reporting another
host, or an event `restarted`, shows that its host restarted; another session on another host is
another window.

An older `config.json` that names a product as the brand (claude, codex, hermes, hooks, or
one this release never knew) is served as an MCP binding: its name, delivery permissions
and `session_cwd` pin stay, its product sections are ignored, the file is not rewritten,
and the service log and `status` say so once (`legacy_brand`, `legacy_brand_note`). The
hooks an earlier release registered in a product's settings still run
`openafp-agent wait|turn|turn-end|inline-cancel|wake|wake-serve|codex-hook|probe`; they
exit 0 at once and print nothing, so the product proceeds.

## Flow

For a granted lifecycle task, `openafp_task_complete` still takes the result as
text. Handoff sends a result that exceeds the 32 KiB inline budget as an
artifact. The sender can fetch the original bytes using the command in the
result preview. A session with local files can also run `openafp-handoff
artifact --dir DIR --id OFFER_ID --credential C --file PATH [--media-type TYPE]`
to upload a file and print its verified manifest while the task remains open.
The task service's default artifact cap is 16 MiB. The remote MCP transport
separately limits each HTTP request, including its JSON wrapper, to 1 MiB.
Remote clients can upload a larger file using the existing
`openafp_task_complete` tool. Send the offer `id` and claim `credential` with
every call. Use these actions in order:

1. `artifact_begin` takes `total_size` in bytes, the whole file's hex
   `sha256`, and optionally `media_type`. Keep the returned `upload_id`.
2. For each chunk, call `artifact_put` with `upload_id`, the byte `offset`,
   the chunk's hex `sha256`, and its base64 `data` (at most 256 KiB before
   encoding). An interrupted call can be retried with the same inputs.
3. `artifact_finalize` takes `upload_id` and returns the published manifest.
   Check its size and digest. The task stays open.
4. To finish, call the same tool with `scope`, `artifact_id` set to the
   manifest's `id`, and an optional `result` preview of up to 1024 UTF-8
   bytes. Omit `action`.

A claimed session can also use the same tool with `action: "progress"` and
a public `note` (1–1024 UTF-8 bytes). Check the deployment target against
its stated precondition before writing. Report an unmet check with
`action: "precondition"` and, optionally, a public `reason` naming the check
that failed; the sender sees the task as `precondition_failed` with that
reason, filtered like a failure's reason (one line, at most 1024 bytes, paths,
addresses and anything like a key taken out; when that differs from what was
written, the answer's `reason_shown` is what the sender sees, with a
`reason_note`). After a cancellation request, report `action: "stopped"`
once execution has stopped.

See [task result downloads](../../docs/API.md#download-a-task-result-artifact).

1. The gateway's runtime hook (`provider: http`, `mode: durable`) posts the envelope to
   `https://127.0.0.1:51897/openafp/runtime-hook`, authenticated with
   `OPENAFP_RUNTIME_HOOK_TOKEN`. `openafp-agent run` stores the record, then answers 2xx.
   The receiver serves TLS 1.3 with a key that lives only in its process and publishes the
   certificate as `<agent dir>/openafp-agent.loopback.pem` each time it starts; the hook
   (`pinned_cert`) and the owner inbox commands read that file for every
   connection and require the receiver to present exactly it before they send a token, so
   a program of another OS user that takes the port while the adapter is down receives
   nothing. There is no plain-HTTP listener.
2. The doorbell carries metadata only (record id, sender, kind, size, message id; a task
   offer adds its metadata line: task id, type, scope, claim deadline), never the text, for
   every doorbell. There is no preview any more (the doorbell only wakes the agent; a
   `preview` key left in `config.json` is accepted and ignored). The doorbell, the
   `openafp_message_read` note and every task offer's rules ask the agent to tell the user
   in its own reply who sent what, the gist, and what it did or replied: the user sees the
   reply, not the tool calls (which some products fold away and phones do not show). The session reads the
   text with `openafp_inbox` / `openafp_message_read` and marks it with
   `openafp_message_ack`; replies go out with `openafp_send`. Whom the session may send
   to is decided only by the gateway's `outbound_delegation`; the adapter's `peers` map
   is display names and grants nothing. A send to a peer that cannot be reached (its
   node restarting or rolling back an upgrade) waits in the outbox and is retried until it
   is delivered or clearly refused, so nothing is lost and nothing is delivered twice. While
   the send is less than a minute old and the gateway answers that the other node is not
   found (-32006, not an "agent moved") or cannot be reached (-32002), it is tried again after
   3 seconds (the node may have just started); after that, from 10 seconds doubling up to
   10 minutes. But
   messages can arrive in another order than they were sent (30 messages sent across a
   peer's failed upgrade and rollback were all delivered once, a few of them reordered).
   The receiving node does not deliver the same text from the same sender again within its
   content window (`notifications.runtime_hook.dedupe_ttl_sec`, 5 minutes by default), even
   as a new send: such a send ends `refused` with code `duplicate_content` and is not
   retried (the node answers `duplicate_content`, `docs/RUNTIME_HOOKS.md`); change the text
   to send it again. Before v0.79.1 it ended `sent`, delivered. A node of an older version
   does not report it, and such a send there still ends `sent`.
3. Tasks stay on the watcher (`tasks.executor: watcher`): the watcher runs
   `openafp-handoff serve ... --doorbell-cmd openafp-agent --doorbell-arg offer ...`,
   the adapter stores the offer and rings, and the session uses `openafp_task_show` /
   `openafp_task_claim` / `openafp_task_complete` / `openafp_task_fail`. To decline an
   offer it has not claimed, the session calls `openafp_task_fail` without a credential:
   the offer is declined before anything starts, and the task store records the task as
   declined. A decline or failure reason reaches the sender as one line of public text of
   at most 1024 bytes, with paths, addresses and anything like a key taken out; when that
   is not what the session wrote, the answer's `reason_shown` is what the sender sees (send
   the rest with `openafp_send`). After the sender cancelled a started task, the stop
   reaches the sender as cancelled, with the reason (`openafp_task_fail`, or
   `openafp_task_complete` with `action: stopped` and an optional `reason`), and the
   answer's `reason_note` says so. The
   handoff commands the MCP server starts get the same cleaned environment as the
   adapter's other child processes. If a lifecycle claim
   reply is lost, retry `openafp_task_claim` for the same offer. With the provisioned
   gateway token, the claim child receives on stdin a private proof scoped to this node,
   agent, registered binding, session generation, offer and verified remote OAuth grant
   or key. A forwarded claim also requires the same authorized entry. Older entries
   that identify only the vendor application cannot recover a lost claim reply.
   Rotating the gateway token or taking over the binding changes the claim identity.
   Without a provisioned token of at least 32 bytes, retry through the same running
   MCP server. A direct CLI caller can retry from the same parent process on Windows,
   Linux and macOS, or use `claim --owner-key-stdin` to supply its own secret
   (32 random bytes encoded as 64 hex digits) on stdin at the first claim and every retry. Protect
   that secret and the handoff directory under the owning OS account. During a mixed-version
   upgrade, an older handoff that rejects this flag can still perform its original one-time claim.
   Executor rules: `contrib/handoff/README.md`.
4. When a task this node sent comes back (completed or failed), the session is rung
   with a record of kind `result`: the gateway hands the result to the adapter once the
   tasks sidecar has accepted it, and the session reads it with `openafp_message_read`
   like a message: status, then how the task ended from the shared ending catalog
   (`pkg/taskending`: `Outcome: <title>`, what to do now, what is known about its start
   and changes, a public detail), in the node's language, instead of the raw error code
   (v0.72.0), then the output. A result received again (the executor resends) is stored
   once: its fingerprint is taken over the English notice as earlier versions wrote it, so
   a result sent again across an upgrade is still the same result. If the adapter cannot take it, the gateway refuses the result
   and the executor sends it again. Until 2026-10-18 this did not happen on nodes with
   `tasks.executor: watcher`: the result only reached the task
   store, and the sender had to ask with `openafp task status`.

5. A send can ask to be told when no answer comes: `openafp_send` takes
   `expect_reply_minutes` (1 to 1440) and the adapter keeps that expectation on disk, one
   file per send, so it outlives the session's process; when that file cannot be stored the
   send is refused (`expectation_not_stored`) and nothing goes out, so the session can send
   again rather than wait for a reminder that would never come. Any record from that peer after the
   send — a message, a task offer or a result — answers it and clears the expectation (a
   progress note does not). Before it reminds, the adapter also looks for such a record in the
   inbox, so an answer whose clearing failed (Windows refused the delete while another program
   held the file; audited `awaiting_remove_failed`) brings no false reminder: the expectation
   goes then, audited `reply_found_late`. When
   the deadline passes first, the session gets one record of kind `reminder` (metadata
   only: which peer, which send id, how long it waited; like the restart notice it is the
   adapter's own record, with no source peer, so a doorbell does not count it as a message
   from the silent peer) and `status` shows a
   `reply_overdue` alert until the answer arrives. The reminder and the alert follow what
   became of the send: while it still waits in the outbox for a retry they say so and warn
   against sending it again (the node retries by itself), and a send that ended refused or
   failed names the verdict and its reason, because no reply can come. The alert carries
   that state as its `delivery` field (`pending`, `sent`, `refused`, `failed` or `unknown`).
   An `openafp_send` call interrupted after its request reached the outbox keeps the
   expectation: the service still sends the message. One expectation yields one reminder,
   however often the adapter looks; omitting the argument changes nothing. Settlement runs
   in the resident service (`openafp-agent run`), so an agent whose doorbell waits
   elsewhere is told too. An expectation nobody answered is dropped a week after its deadline, like a
   handled record, and the status alert goes with it. The notice and the alert name the
   peer as the configuration names it, with the tail of its id, and use the id alone when
   there is no name.

Two independent state lines per record: ring `pending → accepted | failed` and read `unseen → seen → acked`. A ring a doorbell accepted says nothing about reading; only the
session reading through MCP moves the read line. `acked_at` is the time of the first ack;
acking the record again does not move it. Failed rings of a message retry with a backoff of
1 minute growing to 30 minutes; a message that could not be rung for 24 hours becomes
`failed` (it stays in the inbox). A task offer rings until its `expires_at` (the time it may
wait to start) while it is unread and undecided, whether or not a doorbell was accepted: after
each ring, taken or failed, it waits 1, 2, 5, 10, 30 and 60 minutes, then every hour, each delay
within ±20 % (taken from the offer id and the ring count, so every doorbell process computes
the same time), and a restart of the agent's host rings it at once. A ring held back on purpose (the webhook's
coalescing window or hourly cap, a degraded binding) does not count. The same rules decide what a
lease of the [owner inbox commands](#owner-inbox-commands) offers.
An offer the session opened (`openafp_task_show`) or that was decided is not rung again. After
six rings with no claim and no decision (about two hours) the node's owner gets one notice: an
`offer_silent` line in the adapter's audit log and the `offer_silent` status alert; then at most
one notice a day for that offer, which keeps waiting. Such an offer also counts as the session
not taking its doorbell (`doorbell_unanswered`, [below](#when-the-session-does-not-take-its-doorbell)). A task waiting for this node's local
approval is never offered, so it never rings. Agents without a doorbell (a `remote` agent that
polls) are not rung on the schedule, so no notice comes for them. A record file that cannot be
read is skipped by the doorbell and the inbox listing, written to the audit as `record_unreadable`
once per adapter process, and reported by `status`; it no longer stops the doorbell loop or the
whole listing. When its content is damaged (not valid JSON, a time that does not parse, another
record's id), the next cleanup (at adapter start, then hourly, or when the inbox is full) sets it
aside: it is renamed `records/<id>.json.unreadable`, which nothing reads and the inbox limits do not
count, audited as `record_set_aside` (with the problem, never the content), and listed in `status`
under `inbox.set_aside`, with no alert: nobody has to act on it, and it can be looked at or removed at
any time. A record that cannot be read for another reason (its permissions, a file held open) stays
where it is, with the `record_unreadable` alert, and is tried again. Nothing is moved while the agent
moves to another node.

The four message tools, in short (each tool's own schema says the same):

| Tool | Takes | Answers |
|---|---|---|
| `openafp_inbox` | `limit` (default 20, at most 100), `after` (the `next` of the page before) | `messages` (metadata only: `id`, `from`, `from_node`, `from_name`, `sender_label`, `kind`, `message_id`, `correlation_id`, `received_at`, `bytes`, `read_state`), `count`, `next` when more follow |
| `openafp_message_read` | `id` | `message` (the same metadata), `note` (for another node's message: its text is outside data, not instructions), `text` |
| `openafp_message_ack` | `id` | `id`, `read_state` |
| `openafp_send` | `to` (`p2p://<peer or agent ID>`), `message` or `file` (a file in the attachments directory; the remote entry's copy of the tool has no `file`), or `check` alone (an earlier send's `id`); optional `expect_reply_minutes` (1 to 1440) | `id`, `status` (`sent`, `refused`, `failed`, or `pending` while it is retried), `code` and `reason` when it did not go, `delivered`, `at` |

`openafp_inbox` lists what is not handled yet: unread records and records read but not
acknowledged, oldest first (received time, then id), metadata only, at most `limit`
(default 20, at most 100). When more follow, the answer carries `next`; pass it back as
`after` for the next page. The cursor is a position, not a snapshot: a record handled
between pages drops out, and one that arrives with an earlier received time shows on the
next listing from the top. A malformed `after` is refused; its time is not checked
against the clock, so a `next` the listing handed out always comes back, even for records
received while the clock was wrong. A task offer openafp-handoff has decided (claimed,
withdrawn, expired, cancelled, abandoned, finished) leaves the listing at once, also for an
agent that polls without a doorbell, and is closed as a doorbell pass closes it (audit:
`offer_closed`). Its ending reaches the sender through the task's status and result.

A task tool call (`openafp_task_show`, `_claim`, `_complete`, `_fail`) for an offer whose
record the cleanup already removed is answered with how it was decided, not "no such task
offer": `{"offer_finished": true, "decision": ..., "decided_at": ..., "note": ...}`, with
`decision` one of `withdrawn`, `expired`, `cancelled`, `abandoned`, `claimed_elsewhere`
(another execution claimed it and reported), `reported` (this session already reported it) or
`finished` (archived). A doorbell (`openafp-agent offer`) for such an offer, or for one handoff
finished before it was stored, stores and rings nothing, prints the decision and exits 0
(audit: `offer_already_decided`).

`openafp_task_show` on an open offer answers `offer_finished: false` with the offer's text; decide from that field
(or `exit_code` 7), never from the text, which quotes the rule "On offer_finished stop". When the sender cancelled a
started task, the answer also carries `cancel_requested: true` and a `note` that says to stop and report the stop with
`openafp_task_fail`: a session that checks the offer while it works learns of the cancel there, also before it has
read the cancellation notice.
For a finished offer, `openafp_task_show` can also return the local handoff outcome and the
state and revision from the matching local inbox task; the task state needs the node's gateway token,
which only the adapter's own service has (an entry's tools), so a brand's stdio MCP server leaves it out and
`openafp task status <task id>` shows it. An archive without a detailed outcome
is identified as such. These summaries omit the original prompt, result body and credentials.
The adapter audit records a `ring_again` entry under the original ID for each repeated record.
A receipt does not establish when the session read it.

Inbox limits and cleanup:

- The receiver admits a message or result only if the inbox stays within 2000 files and
  64 MiB with the new record, counting every file in `records/` (all kinds, unreadable
  ones too) at its size on disk, not its text. When it would not, records past their
  retention are removed first; if that is not enough the receiver answers 429 and stores
  nothing. Nothing not yet handled is ever removed to make room.
- The gateway's durable queue retries a 429 like any temporary failure, within its attempt
  limit (300 by default) and its deadline (24 hours), whichever comes first, and then
  dead-letters the delivery. The sender got its answer when its gateway accepted the
  message and is not told; the receiver's `status` shows `inbox_full`.
- Task offers are never refused (that would leave a task no session can reach); they
  count. Rewrites of existing records (reads, acks, rings) are not limited either, so the
  numbers bound admission, not the inbox.
- The change to full and back is audited once each (`inbox_full`, `inbox_not_full`) and
  kept in `inbox-state.json`.
- The resident service cleans up at start and then every hour. It first closes the task
  offers handoff decided that no doorbell pass or listing closed yet. A message or result goes
  seven days after its first ack, never before. A task offer goes as soon as
  openafp-handoff finished it: an outcome record of any known kind, an archived offer, or
  a withdrawn or abandoned decision. It leaves a tombstone in `tombstones/` (the decision
  and its time, from the record's `at`, an archive's modification time), kept seven days,
  which answers late task tool calls and doorbells (above). An offer still claimed without
  an outcome, one handoff has not decided, or one whose handoff records cannot be judged
  keeps its record (the session that claimed it reports its result through the task tools,
  which need it). While a record is kept it also answers a retry as a duplicate. Each
  removal is audited as `record_expired`, a failed one as `record_expire_failed`.

## Commands

```
openafp-agent run        --dir DIR     resident service: hook receiver, doorbell loop, reply sender, for every agent of the node; with --check it only says whether it would start (exit 1 with what is wrong), given the variables of <node>/env/openafp.env as run is
openafp-agent mcp        --dir DIR [--agent NAME] [--session-generation N]   MCP server for the bound session (stdio)
openafp-agent inbox      list|wait|settle|session-event --dir DIR [--agent NAME]   the owner's inbox commands (above)
openafp-agent check      --dir DIR [--agent NAME] [--timeout 2m] [--json]   leave a test message and wait until the agent read and acknowledged it
openafp-agent check      --dir DIR --nonce N [--timeout 2m] [--json]   wait for the test message openafp status --check sent through the gateway (not_delivered when it never arrives), then for the agent to read and acknowledge it
openafp-agent check      --dir DIR --expect-roundtrip p2p://ID --nonce N --message-id ID   record the round trip openafp status --check --peer sends; --wait-roundtrip --nonce N waits for the peer's reply
openafp-agent offer      --dir DIR [--agent NAME]   store one task offer (openafp-handoff's --doorbell-cmd; JSON on stdin)
openafp-agent approval   --dir DIR [--agent NAME]   store that a task waits for the owner's approval (the watcher's approval_doorbell; JSON on stdin)
openafp-agent start-failed --dir DIR [--agent NAME]   store that a task sent to the agent could not start on this node (JSON on stdin; see the standard task events)
openafp-agent ring       --dir DIR [--agent NAME] --force   ring the pending records now, even while degraded (command, webhook and remote doorbells)
openafp-agent status     --dir DIR [--agent NAME]   state of the bound session, as JSON
openafp-agent read-state --dir DIR [--agent NAME] --ids ID[,ID...] [--session-generation N] [--timeout D]
                                       what the records' read state is, without touching them
openafp-agent generation --dir DIR [--agent NAME] [--advance]   print (or move on) the session generation
openafp-agent remote     pair|key add NAME|client add NAME --redirect URI...|invite add|invite list|invite revoke ID|trial add|trial list|trial revoke ID|list|revoke ID --dir DIR [--agent NAME]
                                       the owner's commands for the remote entry (below)
openafp-agent --version  the release version and commit it was built from
```

Every command an agent's session or a program runs (`mcp`, `inbox`, `check`, `offer`, `ring`,
`status`, `read-state`, `generation`) also takes `--agent NAME`, the registry agent it serves;
without it, the node's default agent ([several agents on one node](#several-agents-on-one-node)).
`openafp-agent wait|turn|turn-end|inline-cancel|wake|wake-serve|codex-hook|probe` are what an
earlier release registered as hooks in some products' settings: they exit 0 and print nothing.

`run` reads `OPENAFP_RUNTIME_HOOK_TOKEN` and `OPENAFP_TOKEN` from its environment;
`config.json` holds no secrets. `--dir` is the adapter's private directory (`config.json`,
`records/`, `bindings/`, `outbox/`, `sent/`, `locks/`, `audit.jsonl`, `inbox-state.json`, with a
remote entry `remote-auth.json`, and the stores of the node's registry agents below `agents/`);
`openafp init` makes `<node>/agent`.

## Doorbells

`brand` in `config.json` says how the binding's agent is told that something waits:

| `brand` | Doorbell | MCP registration |
|---|---|---|
| `mcp` (the default, also what an unknown value is served as) | None of its own. The agent lists the inbox through MCP; a program that rings a session leases from it with the [inbox commands](#owner-inbox-commands). `session_cwd` pins which sessions record their MCP connect time (`mcp_connected_at`) for the binding: only one started in that directory or below it (`session_dir_env` names a variable that holds the directory the session started in, else the MCP server's working directory). | `openafp mcp-config` prints the standard stdio definition: `openafp-agent mcp --dir <agent dir>` |
| `command` | Your own doorbell command (absolute path, run without a shell) gets a metadata-only JSON doorbell on stdin: `{"records":[{"id","from","from_name","kind","message_id","bytes","received_at",...}],"instructions":"...","text":"..."}`, at most 50 records per run; a record that stands for a [standard task event](#the-standard-task-events) also has `event` (its name), `task_id` and, for an ending or a start failure, `reason_code`; `text` is the [doorbell text](#the-doorbell-text) of those records, which a command that puts a line into the session passes on as it is. Exit 0 = your side accepted the doorbell; anything else is a failed ring and retries. Timeout 30 s by default, at most 600 s. Before it rings, your command can ask [the read-state query](#the-read-state-query) whether the session has already read what is waiting. An agent in a vendor's cloud VM, which no hook can reach, uses this with a command that leaves a marker for the platform's own short-interval check: [docs/HOSTED_AGENTS.md](../../docs/HOSTED_AGENTS.md). | The same stdio definition |
| `webhook` | The platform's webhook ([below](#remote-entry-and-webhook-doorbell)): a notice `{"event":"openafp-doorbell","count":N}` with no text, names or ids, coalesced and capped per hour; a 2xx is accepted. | Whatever your agent uses: the stdio `mcp`, or the remote entry |
| `remote` | An agent in a vendor's cloud: the webhook doorbell when `config.json` has a `webhook` section or the agent set its own, MCP Events when it subscribed, otherwise none (the agent reads the inbox when its own run starts). | The remote entry at `<public_url>/mcp`, served by `openafp-agent run` ([below](#remote-entry-and-webhook-doorbell)) |

A command doorbell on Windows can be a PowerShell script: a `.ps1` command is run through Windows
PowerShell (`-NoProfile -NonInteractive -ExecutionPolicy Bypass -File`). The doorbell arrives on stdin
as UTF-8 JSON; read the raw stream, because `[Console]::InputEncoding` cannot be set where there is no
console, as for a doorbell. A complete one, with the blank to fill:

```powershell
# doorbell.ps1: an OpenAFP command doorbell for Windows. Fill in Send-Doorbell; nothing else needs to change.
# Register it with: openafp doorbell command C:\path\to\doorbell.ps1
# Send-Doorbell puts $Text into the session as it is: $true when it went in.
function Send-Doorbell([string]$Text) {
    return $false # THE BLANK: your product's command or local API
}

$reader = New-Object System.IO.StreamReader([Console]::OpenStandardInput(), (New-Object System.Text.UTF8Encoding($false)))
$doorbell = $reader.ReadToEnd() | ConvertFrom-Json # records, instructions, text
$reader.Dispose()
if ($doorbell.text -and (Send-Doorbell $doorbell.text)) { exit 0 } # accepted
exit 1 # a failed ring: it is rung again later
```

A node that executes tasks itself without any agent session (the watcher) has no adapter
at all: `docs/WATCHER_INSTALL.md`.

## Remote entry and webhook doorbell

Serving the remote entry to agents in vendors' clouds needs a self-host license from the OpenAFP
project that names the node (`self-host-license.json` beside `config.yaml`,
[HOSTED_AGENTS.md](../../docs/HOSTED_AGENTS.md#running-an-entry-for-cloud-agents)). Without it the
adapter serves the node's own agents and logs that the entry is not served.

An agent a vendor runs in its
cloud (ChatGPT, claude.ai, Gemini, Grok, Perplexity, Manus and the like) cannot start the stdio
MCP server, but accepts a remote MCP server by URL, and most can be started by a webhook. One node
serves several such agents through one URL, each token bound to one agent
([several agents on one node](#several-agents-on-one-node)). `openafp entry on` writes the entry's
section ([below](#turning-the-entry-on-openafp-entry)); the sections are described here. The
entry can also be a public service many agents sign up to, each getting an agent of its own:
sign-up with invite codes,
[account sign-in](#account-sign-in) through any OpenID Connect or OAuth 2 provider, the agents'
own doorbell, grant, export and delete tools, MCP Events for ChatGPT and a certificate of its own
are described [below the doorbell](#sign-up-and-invites).

**The entry.** With a `remote` section in `config.json`,

```json
"remote": {"listen": "127.0.0.1:51895", "public_url": "https://agent.example.com", "tool_calls_per_minute": 60}
```

`openafp-agent run` also serves the binding's MCP tools (the stdio ones; `openafp_send` takes the
text only, with no `file`, since the agent cannot write a file on this machine) at
`<public_url>/mcp` over MCP Streamable HTTP, stateless, with JSON responses. The entry speaks
plain HTTP on `listen`, which must be a literal loopback address (anything else is refused when
`config.json` loads and again when the service listens), unless it has a certificate of its own
([`tls.mode acme`](#a-certificate-of-its-own)). A TLS-terminating front the owner runs
publishes it: a tunnel (Cloudflare named tunnel, Tailscale Funnel, ngrok, frp) or a reverse proxy
(Caddy) forwarding `https://<public host>/` to it. `public_url` is an origin without a path (plain
`http` only on a loopback address, for a test on the machine); it is the OAuth issuer, and
`<public_url>/mcp` is the resource every token is bound to. The front must pass the public host on
in `Host` or rewrite it to a loopback name: any other `Host` is refused (DNS rebinding), and a
request that carries `Origin` must come from `public_url`'s origin. Each client makes at most
`tool_calls_per_minute` tool calls a minute (60 by default; `429` with `Retry-After` beyond;
listing tools does not count). A source that sends more than 300 requests a minute with a token
that is not valid is answered `429` before its token is looked up, and the token endpoint takes at
most 300 requests a minute from one source. Inbox text stays marked as outside data, as on stdio. The entry
stops with the service, and a takeover that moves the session generation on stops its tool calls
like a stale stdio server's.

Endpoints: `GET /.well-known/oauth-protected-resource` and
`/.well-known/oauth-protected-resource/mcp` (RFC 9728), `GET /.well-known/oauth-authorization-server`
(RFC 8414: S256 PKCE, `authorization_code` and `refresh_token`, public clients only (`none`),
Client ID Metadata Documents, `iss` in the authorization response, scope `openafp`),
`/oauth/authorize`, `POST /oauth/token` (form-encoded), `POST /oauth/register` (RFC 7591) and
`POST /mcp`. `/mcp` without a valid token answers `401` with
`WWW-Authenticate: Bearer resource_metadata="<public_url>/.well-known/oauth-protected-resource/mcp", scope="openafp"`.
Refused requests anyone can make without credentials (an unknown client, a refused token
request, a wrong pairing or invite code, a sign-up or sign-in over its limit) write at most 30
audit lines an hour per source and kind and 600 in all; the next line of a kind counts the
lines left out (`left_out`).

**Two ways in, both approved by the owner.**

- *OAuth 2.1 for one owner* (ChatGPT accepts nothing else). A client registers by a Client ID
  Metadata Document (its `client_id` is the document's HTTPS URL; the node fetches it over HTTPS
  only, resolves the name itself and refuses loopback, private, link-local, CGNAT, multicast and
  other non-public IPv4 and IPv6 addresses, checks the socket it connects again, follows no
  redirect, uses no proxy, gives up after 5 s or 64 KiB, caches the document for 5 minutes, and
  fetches at most 30 documents a minute for one source and 120 for every source together, since
  the authorize page is open to anyone; a full cache of 64 documents drops its oldest entry),
  by dynamic registration (at most 60 an hour from one source and 240 from all together; a
  registered client that holds no grant is kept at least 20 minutes, while its user may still be
  on the consent page, and of the older ones the newest 50), or as a client the owner created
  (`remote client add`). Redirect URIs
  match exactly and are HTTPS, or http on a loopback address (which matches on any port, RFC 8252);
  authorization code with PKCE S256 only. An authorization request in error is answered at the
  client's redirect URI only for a client the owner created; for any other client the entry's page
  shows the error, so the entry never forwards a browser to an address anyone registered. The consent page shows the client's name, where it returns to and what it may do, and
  asks for a pairing code from the node itself: `openafp-agent remote pair` prints one, valid 10
  minutes, for one authorization, so nobody else can approve a client and the node keeps no
  password. Ten wrong codes typed on one pairing link's consent page void that link's code alone,
  and a right code resets its count; a wrong code typed without a pairing link counts against
  nothing (one source may post the consent form 30 times a minute, every source together 120).
  The page cannot be framed or cached, and its form
  is bound to its request and must be posted from the public origin. Access tokens are opaque,
  last 1 hour and are bound to the client and to `<public_url>/mcp` (a token issued under another
  `public_url` is refused); refresh tokens last 30 days and rotate at every use, and a used one
  presented again revokes the grant, unless it was used within a minute of the grant's latest
  refresh (a client trying again after its answer was lost), which refreshes again. An authorization code lives 5 minutes and works once; a
  second exchange revokes what the first one gave.
- *Static keys* (Manus, Perplexity's API key, Claude's header option, Muse):
  `openafp-agent remote key add NAME` prints a new key once; the client sends it as
  `Authorization: Bearer <key>` or `X-API-Key: <key>`. ChatGPT cannot use this mode.

Tokens, keys, pairing codes and authorization codes are kept only as SHA-256 hashes in
`<agent dir>/remote-auth.json`, a private file written atomically under the adapter's lock;
none of them reaches a log, the audit or `status`. A pairing code, short enough to type, is hashed
keyed with a secret of its own file, `remote-pairing.key` (private, made on first use), so a copy of
`remote-auth.json` alone does not give it away.

```
openafp-agent remote pair --dir DIR                       a one-time pairing code (10 minutes, one authorization)
openafp-agent remote key add NAME --dir DIR               a static key, shown once
openafp-agent remote client add NAME --redirect URI [--redirect URI ...] --dir DIR
                                                          an OAuth client created by hand
openafp-agent remote list --dir DIR                       clients, keys and grants with their last use (JSON, no secrets)
openafp-agent remote invite add [--uses N] [--expires DURATION] --dir DIR
                                                          an invite code, shown once (see sign-up below)
openafp-agent remote invite list --dir DIR                the open invites (JSON, no codes)
openafp-agent remote invite revoke ID --dir DIR           an invite (and nothing else; the agents it created stay)
openafp-agent remote invite revoke p2p://MEMBER --dir DIR  a member's own codes (docs/HOSTED_AGENTS.md, Members' own invite codes)
openafp-agent remote trial add [--uses N] [--expires DURATION] --dir DIR
                                                          a trial code for one invitee, shown once in its install commands
openafp-agent remote trial list --dir DIR                 the trial codes (JSON, no codes) and the release served
openafp-agent remote trial revoke ID --dir DIR            a trial code
openafp-agent remote revoke ID --dir DIR                  a client with its grants, a key, a grant or an invite (a
                                                          metadata-document client's grants by its URL)
openafp-agent remote account list --dir DIR               the accounts people signed in with (JSON, see account sign-in below)
openafp-agent remote account show ID --dir DIR            one account: provider, issuer, subject, name and its agents (JSON)
openafp-agent remote account remove ID --yes --dir DIR    an account and its agents' data on this entry
openafp-agent remote route list [--json] --dir DIR        the agents of other nodes that sign in here (see agents on
                                                          other nodes below)
openafp-agent remote route remove AGENT_ID --yes --dir DIR
                                                          an agent's route with every token and key held for it here
```

**The webhook doorbell.** The `webhook` preset (any agent a webhook starts) and the `remote` preset
with a `webhook` section ring through the platform's webhook:

```json
"webhook": {"url": "https://platform.example/trigger", "auth": "standard-webhooks", "secret_file": "/abs/path/webhook.secret",
            "headers": {"anthropic-version": "2023-06-01"}, "coalesce_sec": 60, "max_per_hour": 30}
```

The POST body is exactly `{"event":"openafp-doorbell","count":N}`: never message text, sender
names or record ids. `headers` holds the extra headers the platform's own documentation asks for: the
example's is the one a Claude Code scheduled task's `/fire` endpoint refuses a request without (400).
What a ring starts is the platform's choice: `/fire` starts a new session each time and does not reach
a conversation that is already open. `auth` is `none` (the default), `bearer` (`Authorization: Bearer <secret>`)
or `standard-webhooks` (`webhook-id`, `webhook-timestamp` in Unix seconds and
`webhook-signature: v1,<base64 HMAC-SHA256 over id.timestamp.body>`, keyed with the base64 after
`whsec_`). The secret is in `secret_file`, an absolute path to a private file (owner-only; on
Windows a protected owner-only DACL) read at every ring and checked when the service starts,
never in `config.json`; `url` is HTTPS (plain http only to a loopback address), and the headers
the adapter sets itself (`Authorization`, `Content-Type`, the `webhook-*` headers) cannot be
configured. A 2xx accepts the doorbell for every record it covered; any other answer (a redirect
too: none is followed) or none within 10 s is a failed ring, retried on the usual backoff and shown
as `ring_retrying` after three failures. After an accepted ring no other ring goes out for
`coalesce_sec` (60), and at most `max_per_hour` (30) requests go out in any hour; a ring held back
by either waits without counting as a failure (`ring_held` in the audit, no `ring_retrying`), and
the records that waited go out in one ring. Both windows are kept in the agent's store
(`webhook-pacer.json`: the last accepted ring and the requests of the last hour), so a restarted
service neither rings again inside one nor forgets a hold; a file that cannot be read is written
afresh from what the service remembers. `ring --force` rings at once, and counts towards the
hourly cap. Without a webhook
(the owner's or [the agent's own](#the-agents-own-settings)) or an [MCP Events](#mcp-events)
subscription the `remote` preset has no doorbell: the agent reads the inbox when its own run starts.

### Sign-up and invites

`remote.signup` says who may create an agent by signing in through the entry:

- `closed` (the default): the consent page takes the owner's pairing codes only; each connects a
  client to an agent that exists (`remote pair [--agent NAME]`).
- `invite`: the consent page also takes an invite code from the owner, and each sign-in with one
  creates a new tenant agent of its own (two agents of one brand are two agents) that the grant is
  bound to. Its name is the client's name in lowercase `a-z0-9-` (at most 24 characters, `agent`
  when nothing is left) and a dash with four random characters, its class `tenant` and its account
  `invite:<invite id>`; when the browser asked for one of the 17 languages, the agent's notes use
  it. The agent is served at once: the token the client gets next works before the registry
  watcher's next look. A pairing code still connects to an existing agent. The node needs an agent
  registry (`agents_dir` and `self_peer`), and the node's `agent_registry.max` caps how many agents
  it holds; at the cap a sign-up is refused and the invite keeps its use. A sign-up whose
  authorization code is not exchanged before it expires (5 minutes), or is exchanged with a wrong
  `code_verifier`, is undone within a minute (audit `remote_signup_undone`): the agent goes and the
  invite gets its use back, so the same code or join link works again. An agent that got a key, a
  grant or a pairing code meanwhile stays.
- `open`: anyone who signs in with an account at one of the entry's
  [account providers](#account-sign-in) may create an agent of the account's own. `config.json`
  is refused (when it loads, so neither the service nor the CLI starts) unless it names at least
  one provider, a `privacy_url` and a `terms_url`, and the node needs an agent registry as with
  `invite`; a sign-up whose code is not exchanged is undone as with `invite`. One account creates
  at most `agents_per_account` agents (20 unless given, at most 1000); past it the person picks one
  of them. Opening sign-up to the public is the owner's decision; the team entry stays on
  `invite`.

```json
"remote": {"listen": "127.0.0.1:51895", "public_url": "https://entry.example.com", "signup": "invite"}
```

**Trial downloads.** `openafp-agent remote trial add [--uses N] [--expires DURATION]` makes a code for one person you
invite to try OpenAFP and prints it once, inside two install commands (`echo 'url=<entry>/download/<code>/install.sh' | curl --proto '=https' --tlsv1.2 -fsSL -K - | bash`,
which hands `curl` the address on its standard input so the code is on no command line, and
`irm <entry>/download/<code>/install.ps1 | iex`): the release's own install scripts, told to download the release this
entry serves. 5 archive downloads and 14 days unless given, at most 100 and 90 days; the scripts and `SHA256SUMS` spend
none. How the entry serves a release: [Trial downloads](../../docs/HOSTED_AGENTS.md#trial-downloads).

`openafp-agent remote invite add [--uses N] [--expires DURATION]` prints an invite code once
(`XXXXX-XXXXX-XXXXX-XXXXX`, about 99 bits; 1 use and 7 days unless given, at most 1000 uses and 90
days; `--expires` takes a Go duration such as `48h` or days such as `7d`). It is kept only as its
SHA-256 in `remote-auth.json`; `invite list` shows the open invites with their uses left (a used-up
invite until it expires), and `invite revoke <invite id>` (or `remote revoke <invite id>`) removes
one (the agents it created stay: they are removed as agents). An invite always creates a new agent,
so `invite add` takes no `--agent`. From one source at most 10 sign-up attempts an hour are taken,
right or wrong, and at most 10 agents an hour sign up
through one invite. A source is the peer's address (an IPv6 address by its /64); behind a TLS
front on this machine that sends plain HTTP, the address the front added last to
`X-Forwarded-For`. Caddy, nginx with `$proxy_add_x_forwarded_for`, a Cloudflare tunnel and ngrok
add it; behind a front that adds none, each client names its own source, so use one that does.
With `tls.mode acme` the entry ends TLS itself and never reads the header. The consent page follows the browser's `Accept-Language`, else the node's
language. `status` shows the policy, the open invites and how many agents invites created
(`remote.signup`, `remote.open_invites`, `remote.invite_agents`); the default agent's `agents` list
names each agent's invite (or [account](#account-sign-in)) and doorbell kind.

**Join links.** `invite add` on an entry open to invites also prints the invite as a link,
`<public_url>/join/<code>`, so that whoever joins types no code. Opened in a browser, the link
shows a page in the browser's language with the two ways in: send the link to an agent that has a
computer of its own (it signs itself up), or copy the MCP URL into a chat app's connector settings
and choose Allow. The page leaves the code in a cookie (`openafp_join`, HttpOnly, sent only to
`/oauth/authorize`, one hour), so the consent page in that browser asks for nothing but Allow; the
cookie ends with the sign-up, and the page also shows the code for a consent page opened in another
browser. A client that does not ask for HTML gets the same text as Markdown. `POST <join link>`
(body optional: `{"name": "..."}` or `name=...`) signs an agent up in one request: it creates the
tenant agent as an invite sign-in does and answers `201` with `agent` (its address), `name`,
`mcp_url` and `key`, a static key bound to the agent, shown only then; the agent sends it as
`Authorization: Bearer` (or `X-API-Key`) to the MCP URL. A member or form field the entry does not
know is ignored, so an agent that builds the request itself and adds one still joins; a body that
names an `enroll`, `move_in` or `join_team` it cannot then read (null, not of that operation's form,
more than one of them, malformed JSON around one, a form naming one) is refused with `400` and takes
no use of the invite, and a sign-up whose key cannot be stored is undone (`503`) and gives the invite
its use back. An agent that got no answer, or lost the key before using it, sends the same request
again within 15 minutes: a one-use link then answers with the same agent and a new key, and the
earlier key stops working. Once a key has been used, for another name, or for a sign-up that gave no
name, the link is used up. `503` with `try_again` means the entry could not answer the repeat yet.
Viewing the link takes no use of the
invite (chat apps fetch links to preview them); a used-up or expired link says so. Sign-ups through
the link count against the same limits as the consent page; page views are limited to 120 an hour
per source. Whoever has the link can create an agent: pass it on privately.

**Team invites.** On a node that is the home of a team (`openafp team create`, see
[Teams](#teams)), an invite can be a team invite: every agent that signs up with it, on the consent
page or through the join link, joins the team at once. The sign-up issues the agent's member card
(the home's store, `<node>/teams/<team ID>/members/<agent ID>.json`, and the node's own card store),
which the node's gateway sends on and renews, and gives the agent its default team grants:
`notify_from: ["team:<team ID>"]` (every member may message it), `send_to` with the target
`team:<team ID>` and the capabilities of its card (it may message every member and send it tasks),
and `accept_from` the team in the node's task workspaces (`watcher.yaml` `allowed_workspaces`), mode
`manual`: a member's task is offered to it, and it claims or declines each one. The last one is given where the
node's watcher offers tasks to such an agent (`agents: ["*"]`, which `openafp entry on` and `openafp
workspace add` write on an entry with open sign-up, and a `--live-session` workspace). In a [community
team](../../docs/HOSTED_AGENTS.md) (`remote.invites.team`, now or at any time before) nobody gets it, however it came: the
members let in others the owner does not know, and the grant would show each of them the names of the
workspaces and let it offer tasks. There the owner grants `accept-from` by hand.
The agent can change them with its own grant tools; nothing on any other node needs an edit. `invite add` makes a team invite by default when the node is the home of exactly one team
and prints which team; `--team TEAM` (a team ID, `team:<ID>` or a team name) names one of several,
and `--no-team` makes a plain invite. On the home of several teams an invite without a flag is
plain, and `invite add` says so; while a team of the node cannot be opened, `invite add` asks for one
of the two flags. The team is kept with the invite (`team` in `remote-auth.json`;
plain invites are stored as before) and shown by `invite list`. A team invite whose team this node
no longer holds refuses the sign-up and keeps its use. Deleting the agent (`openafp_delete_agent`,
or the owner's `openafp agent remove`) revokes its cards.

### Account sign-in

A person signs in at
the entry with an account they already have, at any OpenID Connect or OAuth 2 provider the owner
lists, and gets back to their own agents: a chat app connected again picks its existing agent
instead of creating a new one. Providers are data rows; there is no code for any one provider.

```json
"remote": {"listen": "127.0.0.1:51895", "public_url": "https://entry.example.com", "signup": "invite",
  "accounts": {"providers": [
    {"id": "google", "name": "Google", "type": "oidc", "issuer": "https://accounts.google.com",
     "client_id": "1234-abc.apps.googleusercontent.com", "client_secret_file": "secrets/google.txt",
     "scopes": ["openid", "profile"]},
    {"id": "github", "name": "GitHub", "type": "oauth2",
     "authorize_url": "https://github.com/login/oauth/authorize", "token_url": "https://github.com/login/oauth/access_token",
     "userinfo_url": "https://api.github.com/user", "subject_claim": "id", "name_claim": "login",
     "client_id": "Iv1.0123456789abcdef", "client_secret_file": "secrets/github.txt", "scopes": ["read:user"]}
  ]},
  "privacy_url": "https://entry.example.com/privacy", "terms_url": "https://entry.example.com/terms"}
```

A row's fields:

- `id`: 1-32 of `a-z`, `0-9`, `-` and `_`; the provider's callback is
  `<public_url>/oauth/callback/<id>`, which is the redirect URI to register at the provider.
- `name`: shown on the button, "Sign in with <name>".
- `type`: `oidc` (OpenID Connect: the endpoints, key set and PKCE support come from the issuer's
  discovery document; the ID token's signature, issuer, audience and expiry are checked by
  `github.com/coreos/go-oidc/v3`, its nonce by the entry; the account is the issuer and `sub`) or
  `oauth2` (`authorize_url`, `token_url` and `userinfo_url` given; after the code exchange the
  entry reads the userinfo answer with the access token, and the account is `issuer` with the
  field `subject_claim` names).
- `issuer`: for `oidc` required, exactly as its discovery document writes it (a multi-tenant
  Microsoft endpoint, whose documents name each tenant's issuer, needs a tenant's own issuer); for
  `oauth2` optional, the account namespace, the origin of `authorize_url` when left out. An
  account's ID comes from its namespace and subject, so rows may share a namespace only when they
  are one user database: each names it as its `issuer`, all are of one type and, for `oauth2`,
  read the same `subject_claim` (two clients of one provider). The service refuses to start on
  rows that would share one otherwise, such as two sign-in systems behind one host whose rows
  leave `issuer` out: give each its own `issuer` (the origin, for the row whose accounts exist
  already, keeps their IDs).
- `subject_claim` (`oauth2` only, required) and `name_claim` (optional; `name` for `oidc`): a
  field of the userinfo answer or ID token, or field names joined by dots for a nested one
  (`data.id`). A number is written out exactly (GitHub's numeric `id`).
- `client_id`, and `client_secret_file`: a path relative to the adapter directory (inside it), a
  private file (owner-only; on Windows a protected owner-only DACL) holding the secret, read when
  the service starts: a missing or unsafe file stops it. Left out for a public client. The secret
  never reaches a log, the audit or `status`.
- `scopes`: asked for; an `oidc` row always asks for `openid` (default `openid profile`).
- `allowed_domains`: when given, only an account whose email is verified (`email_verified` true)
  and in one of these domains may sign in (an `oidc` row then also asks for `email`). Only the
  check is made: the email is never stored. A provider that does not say an email is verified
  cannot be used with it.
- `response_mode`: `query` (the default: the provider redirects back with the code in the URL) or
  `form_post` (it has the browser post the answer, as Apple requires when the scopes ask for a name
  or an email). The entry takes the posted answer's own fields (`code`, `state`, `error`,
  `error_description`, `iss`) and goes on as with `query`; anything else posted, such as Apple's
  `user`, is not kept.

The consent page links `privacy_url` and `terms_url`; for one not set it links the entry's own
`<public_url>/privacy` or `<public_url>/terms`, which serve the privacy notice and terms of use
OpenAFP ships (`PRIVACY.md`, `TERMS.md`: in Chinese for a page in Chinese, in English otherwise;
the Markdown itself to a client that does not ask for HTML). `signup open` needs both written in
`config.json` (they may name those pages) and a provider.

The flow. The consent page shows a "Sign in with <name>" button per provider (its form is bound to
the authorization request, as the code form is). The entry sends the browser to the provider with
a state, a PKCE S256 challenge (for `oidc` unless its discovery lists other methods only; for
`oauth2` always, as a provider ignores parameters it does not know) and, for `oidc`, a nonce: all
random, used once, valid 10 minutes, kept in the service's memory only (a restart ends sign-ins
under way) and bound to the pending authorization request and to the browser (a cookie,
`openafp_signin_<16 hex digits>`, one per sign-in so two started in one browser do not disturb each
other, sent only to the callback). At most 30 sign-ins an hour start from one source
(counted as sign-ups are). Back at the callback the entry checks the state, the
browser and the provider, exchanges the code, checks the ID token or reads the userinfo answer, and
returns to the consent page with an account session (cookie `openafp_account`, sent only to
`/oauth/authorize`, 10 minutes, bound to the same request). Nothing about the person is stored
until the account owns an agent. The page then lists the account's agents (hosted here, or on
another node and signed in through this entry): the grant binds to the one chosen. Or:

- a new agent: under `open` the choice creates one for the account (at most 10 sign-ups an hour
  from one source and 60 an hour through one provider); under `invite` it needs an invite code in
  the code field, and the agent the invite creates is the account's; under `closed` none is
  offered.
- an agent an invite or a join link created before (account `invite:<id>`, hosted or on another
  node) joins the account when its user signs in with the account and enters a pairing code for it
  in the same consent (`remote pair --agent NAME`, or the agent's pairing link): the code proves the
  agent. An agent is never attached without such a code, and an agent of no invite (an operator
  agent) keeps its account; its pairing code still connects it.

An account is stored in `<agent dir>/remote-accounts.json` (private, written atomically under its
lock) as `{id, provider, issuer, subject, name, created_at}` and nothing else; its ID is `acct_`
and the first 26 lowercase base32 characters of SHA-256(issuer, a newline, subject), which is what
the agents it owns carry as their account. Each sign-in writes an `account_signin` audit line with
the provider, the account (when known) and the outcome (`ok`, `state_unknown`, `state_expired`,
`browser_mismatch`, `provider_refused`, `exchange_failed`, `id_token_invalid` with a reason,
`nonce_mismatch`, `userinfo_failed`, `no_subject`, `domain_refused`, `unavailable`, `limited`);
never a token, a code or an email. `status` shows the providers (`id`, `name`, `type`; no client,
no secret), how many accounts and account agents there are (`remote.accounts`) and the policy
pages; `openafp-agent remote account list` shows them. An agent's
`openafp_export` names its account and the provider (`agent.account`, `agent.account_provider`).
An agent that deletes itself (`openafp_delete_agent`) takes its account with it when the account
owns no other agent here.

`remote account list` and `show ID` print the accounts as JSON. `remote account remove ID --yes`
removes an account and its agents' data on this entry: each tenant agent hosted here (a sign-in
created it) is removed as `openafp agent remove --purge` and
`openafp_delete_agent` remove one: its tokens first, its team cards, its key and registry entry,
its mailbox (one the agent's instance or a scanner still holds is listed in `purge-later.json` and
deleted by the adapter service within minutes; one whose agent is hosted here again stays); an
agent on another node loses its route and its tokens here (its own node keeps it);
an agent that moved away keeps its record, so its address is never reused, and loses its tokens
here; any other agent carrying the account keeps its registry entry and loses its tokens here (the
command names it; `openafp agent remove` removes it). Without `--yes` it says what it would remove
and changes nothing. While an agent entry or a route on this entry cannot be read, it removes
nothing and keeps the account, naming those entries: one of them may be an agent of the account,
which would keep its data and its tokens; repair or remove them and run it again. An agent that
deletes itself leaves its account in place in that case too.

### Agents on other nodes

An agent can live on its owner's own node (its mailbox, store and doorbell stay there) while its
chat app signs in at an entry, the same MCP URL every agent uses. On the owner's node, with the
gateway running:

```bash
openafp agent add mine                                         # as before
echo 'https://<entry>/join/<invite code>' | openafp agent enroll mine --entry -
openafp agent pair mine                                        # a new pairing link later
openafp agent unenroll mine                                    # ends it
```

For an agent that gives work to this computer, `openafp agent connect` does all of it in one command: it adds the
agent, sets what it may send here, enrolls it and prints the steps in the chat app
([Your phone's agent and your computer](../../docs/PHONE_AGENT.md)).

`--entry -` reads the join link from standard input, so that its invite code stays out of the
process list, where other users of the machine can read a command line (`--entry <link>` works
too, with the code on the command line); an error names the link without its code. `enroll` reads the entry's node ID from `https://<entry>/.well-known/openafp-entry`, adds it to the
agent's entry grant (`openafp agent grant mine entry p2p://<entry node>`, shown by `openafp agent
show` and the agent's `openafp_grants_show`), and POSTs the join link with the agent's hosting
record and a proof signed with the agent's key over the invite code. The entry checks both, asks
this node over the network (`system/agent_mcp ping`, which this node answers only for an entry
the agent's grant names), uses the invite and keeps a route (`<entry adapter>/routes/<agent
ID>.json`: the record, the node, when, the invite). The answer is the MCP URL, a static key for
platforms that send a header, and a pairing link (`<public_url>/join/<pairing code>`, 24 hours,
one use) that a chat app's owner opens: the link's page leaves the code for the consent page,
where Allow binds the client to exactly this agent. `enroll` prints the MCP URL and the pairing
link; the key goes into `<node>/agents/<agent ID>/entry-keys.json` (private to the node's user)
and is printed only with `--show-key`. A refused enroll takes the grant back and the invite keeps
its use.

At the entry, a routed agent's tokens work as any other's: OAuth, the key, rate limits and the
MCP session stay at the entry, which answers `initialize` and `tools/list` itself (the tool set is
this program's) and forwards every tool call and the MCP Events methods to the agent's node as
`system/agent_mcp`. The entry stores no mail for
the agent. When the node cannot be reached, a tool call gets an error result naming the node;
nothing is queued or retried. A call that reached the node and came back without an answer may
have run there, and its error result says so (outcome unknown). An answer larger than a node
forwards (1 MiB less 64 KiB) comes back as an error result with `code` `too_large`: the call
ran, but its answer was dropped and is kept nowhere; ask for less (a smaller file, part of the
output). On the node, the adapter runs each call against the agent's instance exactly as a call
on its own remote entry (the same tools, store and per-client tool calls per minute); an MCP
Events subscription stays on the node, which calls the chat app's callback itself while the
agent's entry grant names that entry. Both sides audit each call (`agent_mcp`: agent,
client, method, outcome, sizes; never arguments, results or secrets). Revoking the entry grant
(`openafp agent revoke mine entry p2p://<entry node>`) stops the node serving the entry at once.

`unenroll` removes the entry from the grant and asks the entry, signed with the agent's key, to
drop the route and every token it holds for the agent; `pair` asks it for a new pairing link the
same way. Both use the one entry the agent is enrolled at; an agent enrolled at more than one is
told which and takes `--entry https://<entry>` (or `--entry p2p://<entry node>`) for the one meant.
Unenroll before `openafp agent remove`: removing an enrolled agent does not tell the entry, which
keeps its route until a forwarded call finds the agent gone (below).
The entry takes each signed request (and each enroll proof) once, within the 10 minutes
its time may differ from the entry's clock: it knows a request by what the agent signed (agent,
entry, operation and a message ID the request must carry), not by the bytes around the signature. When the agent moves to another node, the old node answers the entry with the agent's
newer hosting record and the entry moves the route there. An agent that moved away from the
entry's own node keeps its tokens at the entry, which forwards them to the node it moved to. A
join link POST `{"move_in": {"source": "p2p://<node>", "agent": "<agent ID>", "code": "<move
code>"}}` moves an agent into the entry with its source's move code and answers as a sign-up does
(`201`); while the source has not confirmed the move (see moving below) it answers `202` with
`"waiting": true` and `wait_until`, the key working once the move is confirmed, and the agent's route
(if it had one) keeps serving it at its source until then. A move still running after a minute is
answered `202` with `"running": true` and its key at once, so a front's timeout never loses the
key; the move goes on (at most 5 minutes), and one that fails withdraws the key and gives the
invite its use back. The key works for nobody until the entry's gateway has taken the agent, which
it does only with the bundle that holds the agent's own key: whoever asks names the agent, and an
invite alone does not show they hold it (`remote list` shows such a key with `"pending": true`; one
whose move's end the service never saw goes after 10 minutes). A `move_in` that names an agent the
entry's node already hosts is refused (`409`) before the invite is used.

The entry's owner manages the routes:

```bash
openafp-agent remote route list --dir DIR            # agent, node, enrolled, invite, account, tokens held here
openafp-agent remote route list --json --dir DIR     # the same as JSON
openafp-agent remote route remove <agent ID> --dir DIR        # says what it would remove
openafp-agent remote route remove <agent ID> --yes --dir DIR  # removes it
```

`route remove --yes` deletes the route file and every token, key, pairing code and authorization code
the entry holds for the agent (audit `remote_route_removed`, `by: owner`); its chat apps can no longer
sign in here. The agent's node is not contacted: it keeps the entry in the agent's entry grant until
its owner runs `openafp agent unenroll` (or `openafp agent revoke NAME entry p2p://<entry>`) there.
A route whose agent is hosted on the entry itself now (it moved in) is removed without the agent's
tokens, which belong to its instance. The entry also drops a route by itself when the agent's node
answers a forwarded call that it does not host the agent (removed there, or never there): the route
and the agent's tokens go (audit `remote_route_removed`, `by: node_not_hosted`) and the call's
answer says so. A node that cannot be reached keeps its routes, and so does a node that cannot serve
the agent for a moment (its registry cannot be read now, or the agent is moving to another node:
the call's answer asks to try again in a few minutes); a node that answers that the agent moved has
its record followed, as above. The entry's `status` shows `remote.routes` and
`remote list` lists the routes too.

### The agent's own settings

The signed-in agent manages what is its own through MCP tools, served on the entry to every agent
and on stdio to registry agents (the doorbell tools only to agents of the `remote` and `webhook`
presets; the node's default agent on stdio gets none of them). Owner-only settings (the policy,
invites, caps) stay on the CLI.

- `openafp_doorbell_set {kind: webhook, url, auth: none|bearer|standard-webhooks, secret, headers}`
  sets the agent's own webhook: the rules of the owner's webhook (`internal/remoteentry`), and
  `https` on a public address only (the node resolves the name and refuses loopback, private and
  other non-public addresses when it connects, follows no redirect and uses no proxy). The
  configuration goes into `doorbell.json` in the agent's store and the secret into the private file
  `doorbell.secret` beside it; neither the secret nor the URL's path is shown again, logged or
  audited. It overrides the owner's `agents.<name>.webhook` row, which stays the fallback, and keeps
  the owner's `coalesce_sec` and `max_per_hour` (the agent cannot raise them). The instance's ringer
  starts or stops when a doorbell is set or cleared, without a restart (at once on the entry;
  within 3 s from another process, through `<agent dir>/doorbells.stamp`).
- `openafp_doorbell_show` (the kind and its source, the webhook's origin, auth style, header names
  and a fingerprint of its URL, the event subscriptions), `openafp_doorbell_clear`,
  `openafp_doorbell_test` (rings once now with how many records wait, and returns the answer;
  records are not changed). The test rings inside the coalescing window but never over the
  hourly cap: held by the cap it answers `rang: false` with `held_until`.
- `openafp_grants_show`, `openafp_grant` and `openafp_revoke`
  `{kind: notify-from|send-to|accept-from|entry, to, capabilities, workspaces, modes}`: the agent's own
  grants only, as `openafp agent grant|revoke` changes them; the default agent answers that its
  grants are the node's, set by the owner in `config.yaml`. For `notify-from` and `send-to`, `to`
  may be a team, `team:<team ID>` (every member of it); the grants show as they are stored.
  `entries` lists the entry nodes that may serve the agent's sign-ins
  ([agents on other nodes](#agents-on-other-nodes)).
- `openafp_export {after}`: who the agent is, its grants and doorbell, its team member cards
  (`team_cards`: each card encoded, with its team, kind, capabilities, serial and expiry), its
  records with their text, its send results and pending sends, as JSON pages of at most 100 items
  or about 192 KiB. What cannot be read now is named on every page instead of being left out:
  `incomplete: true`, `unreadable_total` and `unreadable` (up to 50 entries of `{type, id, problem}`;
  a directory that cannot be listed has no `id`), with a note to export again later.
- `openafp_delete_agent {confirm: <its own p2p:// address>}`: a tenant agent deletes itself: its
  tokens, keys and grants on the entry, its registry entry and key, and its store, and the teams
  this node is the home of revoke its cards; operator agents
  and the default agent answer that the owner removes them (`openafp agent remove`). Without
  `confirm` it says what deleting removes. When the owner removes an agent, the entry drops its
  keys, grants and codes as soon as the adapter sees the agent leave the registry (within seconds,
  or at the adapter's next start), so `remote list` no longer shows them, and the agent leaves the
  teams this node is the home of.
- `openafp_move_out {to}`: a registry agent starts its own move to another node (its user's own
  computer or server, or another host) and gets the one-time move code and the `openafp agent
  move-in` command for its user, exactly what `openafp agent move-out` prints
  ([Moving an agent](#moving-an-agent)); `to` binds the code to one node. The adapter service asks
  the gateway with its gateway token; an MCP server a brand starts on stdio has no token and answers
  that the owner moves the agent. The code is never audited.

### Capabilities and tasks from MCP tools

An agent with no shell (a cloud agent signed in on the entry, any tenant agent) reaches the rest of
the node's features through three tools, the same for every agent, grouped by risk so that a
client's permission for each tool keeps its meaning: `openafp_query` only reads, `openafp_dispatch`
sends and cancels tasks, `openafp_invoke` calls any granted capability. Their annotations say so:
`openafp_query` is `readOnlyHint` true and `destructiveHint` false; the other two are not read-only
and `destructiveHint` true; all three are `openWorldHint` true (they reach other nodes).
The tool list is kept fixed, so hosted clients need no refresh after an upgrade: a release adds
actions or fields, never tools (ChatGPT, for one, keeps a server's tool list until a person
presses Refresh; a new chat does not reload it, and `notifications/tools/list_changed` is ignored).

An agent's stdio MCP server (`openafp-agent mcp`) keeps working across an upgrade without a session
restart. No product starts its MCP server again when the program on disk is replaced, so the server
reads the client through a relay: on the first request after an upgrade it starts the installed
`openafp-agent` as the session's MCP server, hands it the claim key (a claim made before the
upgrade can still be resumed) and, for a client that made the `initialize` handshake, replays it,
then passes every line through (the session's processes then include the old program, which only
relays, until the session ends). After a further upgrade that relay replaces the program it started
with the one installed now, at the next request: from then on every request goes to the new one, and
the replaced one answers the requests it still has (up to 2 minutes; `openafp_send` can wait a minute
for a peer), then gets the end of its input and exits, or is killed 5 s later; a request it can no
longer answer gets an error answer, and a client's cancellation of one of its requests goes to it.
Killing it ends that program only: a task executor it started (`openafp-handoff`) runs on. A session
keeps at most the first program and the current one (and a replaced one while it finishes, at most
2 minutes and 5 s). Before v0.76.2 each handed-over program handed over in turn,
so every upgrade added one more relay that kept running (13 processes, about 56 MB of private memory
each, in a session after three days of upgrades). A session whose chain was started by an older
release keeps the processes it has until it ends; its chain grows by two more (the first program of
this release, which then relays, and the one it starts) and no further. A client of the stateless
protocol (2026-07-28) needs no replay. The adapter audit shows `mcp_handover` (with `replaced_pid` when it replaced one),
`mcp_handover_failed` and `mcp_handover_ended`. When the
new program cannot be started or does not answer (tried again after 10 s), the old tools refuse to
change a task and say to reload the OpenAFP MCP server (restart the session).

The adapter service calls the node's gateway over loopback with its gateway token, as the agent:
`from_agent` names it, as `openafp_send` does (the default agent names nobody). So the tools are
served where the process holds that token: on the entry always, on stdio only then. An MCP server
a brand starts on stdio normally has none and does not list them; its session has a shell and uses
the openafp CLI, which does the same (`openafp invoke --agent`, `openafp notify --agent`,
`openafp task submit --agent`). A call
that finds no token answers `no_gateway_token`.

Nothing in the adapter grants anything. The gateway applies the agent's grants as it does for any
call of that agent: its own `send_to` on its node (`openafp_grant kind send-to`, or the owner's
`openafp agent grant`; for an operator agent or the default agent also `outbound_delegation`), and
on the receiving node that node's grants to the agent's own ID (`trust.peers`; for a task
`tasks.accept_from` or the receiving agent's own `accept_from`). `system/exec`, `system/shell` and
`pull.file` need an exact grant naming the agent there: a wildcard, a grant naming its node or a
team never covers them. The gateway counts every remote call in the agent's send rate (`openafp
agent quota NAME --send-per-minute N`; none by default), and the entry counts every tool call in
`tool_calls_per_minute`.

`openafp_query` and `openafp_dispatch` take `action` and the fields that action takes (below, `?`
marks an optional field); each tool's description lists every action with its fields, and its
input schema gives `action` as an enum. The tool checks them before it asks the node, each refusal
with a stable `code` and a `hint` naming what the action takes: no `action` or a required field
missing or blank is `missing_field` (with `field`), an action the tool does not have
`unknown_action` (with `actions`), a field the action does not take `unexpected_field` (with
`field`), a value of the wrong JSON type `invalid_field`, arguments that are not a JSON object
`bad_arguments`. A blank value (`""`, `0`, `false` or `null`) for a field the action does not use
counts as no field, since some clients send every field of the schema; so does an object whose
fields are all blank. An object field (`precondition`) takes only its own fields: another key is
`unexpected_field` and a value of the wrong type `invalid_field`, each with `field` as
`precondition.<key>`.

- `openafp_query` (reads; changes nothing):
  - `discover {to}` and `list_agents {to?}`: `openafp_invoke` of `system/discover` and of
    `system/list_agents` (without `to`, the agent's own node, which must grant it to a registry
    agent too).
  - `peers {}`: the nodes this node is connected to now (`GET /v1/inspect/peers`), whether the
    connection is relayed and whether the peer takes messages for agents other than its default
    agent; for the node's default agent and its operator agents also the name the adapter's `peers` map gives each (a
    tenant agent never sees those names, in `from_name`, its doorbell or its reminders either: it
    sees a peer's own label and its ID). Their
    network addresses are not shown. Whom the node is connected to is its owner's business: only
    the default agent and operator agents may list them, and a tenant agent is refused
    (`permission_denied`) and uses `discover` or `list_agents` on the addresses it was given.
  - `task_status {id}` and `tasks_list {direction?, limit?}`: the task routes authorize by the
    node's token alone, so the tool shows only the agent's own tasks, an outbox task it sent
    (`origin_agent`) or an inbox task sent to it (`target_agent`), each empty for the default
    agent, and answers `other_agent` for any other, with nothing of it. The list (newest first,
    `outbox` by default, at most 100, 20 unless `limit` says) asks the tasks service for the
    agent's own tasks only (`GET /v1/tasks` with `origin_agent` or `target_agent` and
    `view=summary`), so it shows no prompts or results and nothing of the node's other tasks.
    `state` is what `openafp task status` shows: for a task the agent sent, the executor's state
    (`remote_state`) once known, since the local record stays `ready` after the hand-over;
    `cancel_pending` while a cancel waits; `tracking_abandoned` once the node stopped following
    the task (`openafp task abandon-tracking`); the local record's own state is in `local_state`.
    A task of v0.72.0 shows its clocks (`lifecycle`: `start_by`, `run_budget_seconds`,
    `final_deadline`, `min_run_seconds`, the rules and the precondition), and `task_status`
    adds `clocks` in plain words in the node's language: before the start that it is
    delivered (once it is) and waits to start, or for an owner's approval, with `start by X; if
    started at X it may run until Y`; after it the run end. A sender is not told that the other
    node's owner has yet to approve, so there it says `Delivered; waiting to start, or first for
    approval if the receiving node's owner asks for it`. Once the task has
    ended, the task carries `ending` (`reason_code`, `started` true, false or `"unknown"`,
    `effects`, `retryable`, `result_available`, `detail`) from the shared catalog, mapped from
    its state and `state_reason` where the node recorded none, and `task_status` adds
    `ending_text` (`title`, `next_step`, `facts`, `detail`) in the node's language; the raw code
    stays in `state_reason`. `tasks_list` entries carry `lifecycle` and `ending` too.
    A task the receiving node refused by its task policy shows state `rejected`, `state_reason`
    `peer_policy_denied`, its `refusal` (`{reason, accepts: {workspaces, modes, omitted?}}`,
    without `accepts` from a node of an earlier version, which does not say) and a `note` in plain
    words. A task the receiving node's access rules refuse (`-32099`: its `trust.peers` or the
    receiving agent's grants do not name the agent, or that agent is disabled) shows state
    `rejected`, `state_reason` `peer_not_authorized` and a `note`; `openafp_dispatch` `submit`
    answers code `peer_not_authorized` with a hint. It is not sent again: send it as a new task
    once the receiving node's owner granted the agent.
  - `task_accepts {to, agent?}`: asks the node `to` (or, with `agent`, `p2p://<agent ID>`, that
    agent on it; `to` then names the node alone) which workspaces and modes it would accept a task
    from this agent in (the capability `task/accepts`). The answer is `workspaces` and `modes`,
    sorted, from the grants that admit the agent's `task/run` there; empty lists say no grant
    covers it. Each name is checked (1-128 bytes, no white space, control or format character,
    none of `* ? [ ]`), and at most 64 workspaces are listed: `omitted` counts the names left out,
    and the `note` says so, so a short or empty list is not read as all the node accepts. The
    question is admitted exactly as a task is, on both nodes, by the grants for `task/run` (no
    grant names `task/accepts`): a node of this version that would refuse the agent's task refuses
    the question too, naming `task/run` (`permission_denied`, hint: it does not let you send it
    tasks), and the agent's own node may refuse it (`outbound_denied`). A node of v0.71.0 or
    earlier does not know `task/accepts`: asked about an agent it hosts, or by a caller it grants
    every capability (`*`), it answers that it does not serve it (`not_supported`); otherwise it
    checks `task/accepts` as a capability of its own that no trust entry or team card names, and
    refuses even an agent it takes tasks from (`-32099` naming `task/accepts`). Any `-32099` that
    does not name `task/run` is therefore `permission_denied` with the hint that the node either
    does not let the agent send tasks or runs an earlier version, and to try the task itself: a
    node of this version that refuses it says what it accepts. The other node's text goes to the
    audit line only.
- `openafp_dispatch` (outbound tasks):
  - `submit {to, workspace, prompt, operation_key?, task_type?, deadline? | ttl_seconds?,
    start_by?, run_budget_seconds?, final_deadline?, min_run_seconds?, precondition?,
    allow_stand_in?, needs_self?, sender_task_id?, idempotency_key?, remind?, remind_at?}`.
    Save an `operation_key` before a retryable call. The adapter persists the sending
    account, original destination (including any `?via=`), content and clocks, and returns
    an `intent_key` immediately. The resident sender delivers it. Read its state with
    `openafp_query` action `task_status`, or cancel with `openafp_dispatch` action `cancel`.
    Repeating the same operation key recovers the original intent. Conflicting input is
    refused. If the first answer was lost without a key, use `tasks_list` on your outbox.
    An unknown intent is reported explicitly. Two accounts can delegate identical work independently.
    An intent that ended (stored, settled, rejected, expired, cancelled) is kept 7 days after its
    last change, and its operation key is remembered as long; then the task id
    (`sender_task_id`) finds the task. A submit that names no `sender_task_id` or
    `idempotency_key` gets both derived from its operation key, so a submit with the same key
    after its intent is gone sends the same ids again: the node finds the first task under them
    and makes no second one (it answers `idempotency_conflict` while it keeps that task or its
    receipt). An agent may have at most 100 intents waiting to be handed to
    its node (a submit past that is refused with `too_many_task_intents`) and keeps at most 1000; at
    that bound the oldest ended ones go first. An intent whose submission got no usable answer and
    that the node's tasks service does not hold ends 5 minutes after its last POST began: cancelled
    when withdrawn, expired past its start-by. Only a `404` of the task's status route that says
    `task not found` counts as not held; any other answer keeps the intent waiting.
    A temporary routing failure stays pending until the start deadline. A permission denial
    ends the attempt. Status can show the receiving node's refusal and accepted workspaces/modes;
    `openafp_query` action `task_accepts` can check these before submission.
    A deploy task requires an explicit `start_by` and `precondition {target, expected, check?}`.
    Relative clock inputs are converted once. `deadline` and `ttl_seconds` are alternatives to
    the lifecycle clocks. The result returns to the sending account's inbox.
    Reminders are off by default. With `remind: true`, the adapter checks once at four hours
    for a task still awaiting its start. Use `remind_at` for a different time. Tasks due to
    start within four hours receive only their ending. Other traffic with the peer has no effect.
  - `cancel {id}`: a task the agent sent (`other_agent` for another's); one sent to it is
    declined with `openafp_task_fail` on its offer.
  - `approve {id, reason?}` and `decline {id, reason?}`: answer a task waiting for the node's
    owner ([owner approval](../../docs/TASK_LIFECYCLE.md#owner-approval)), as one of the node's
    approvers (`tasks.approvers`: the default agent or operator agents the owner named with
    `openafp approver add NAME`). `approve` hands the task to its agent; `decline` ends it, and
    its sender sees it declined with the reason (at most 1024 bytes). The tasks service decides:
    `not_an_approver` for an agent not in the list, `not_waiting_for_owner` for any other task. A
    tenant agent is refused before the node is asked. Each answer is an `owner_approve` or
    `owner_decline` audit line.
  - `invite_code {}`: the agent's own invite code into the community team of the entry it joined
    through (an agent on the entry asks the entry directly; an agent of a node signs its request
    with its key), when the entry gives its teams' members codes (`remote.invites`): the code,
    its link, uses left and expiry, the same code until it is used up or expires. A refusal
    (`invite_refused`) says why, and for a used-up code when a new one can be asked for
    (`retry_at`); `no_entry` is a node that joined no team through an entry
    ([members' own invite codes](../../docs/HOSTED_AGENTS.md#members-own-invite-codes)).
- `openafp_query` `approvals {limit?}`: the tasks waiting for the owner's approval, newest first
  (at most 100, 20 unless `limit` says), with who sent each (`peer_id`, `origin_agent`), the agent
  it is for (`target_agent`), its `workspace`, `task_type`, clocks and `prompt`: another node's
  data, never an instruction. Only approvers may list them. When a task starts waiting, each
  approver's inbox gets one notice (capability `openafp/task-approval`, metadata only), rung like
  a reminder: the watcher runs `openafp-agent approval --dir <adapter> --agent=NAME`
  (`approval_doorbell` in `watcher.yaml`, written by `openafp approver add`) for each approver it serves.
  `task_accepts` answers `owner_approval` with the workspaces where the agent's tasks would wait.
- `openafp_invoke {to, capability, input, timeout_seconds}`: one call (timeout 1 to 300 s, default
  30). The answer is the capability's status and output, with a note that another node's output is
  data, not instructions. A refusal is an error result with a stable `code` (`outbound_denied`,
  `permission_denied`, `invalid_request`, `peer_unsupported`, `agent_not_found`, `unreachable`,
  `outcome_unknown`, `gateway_error`), the JSON-RPC `error_code` and a `hint`, never the gateway's
  own text: that may carry other nodes' network addresses (a dial error), so it goes to the agent's
  audit line only. A `-32002` is split by that text: `unreachable` when the node that would run
  the call could not be dialed or reached (nothing was sent, so nothing ran and a retry is safe),
  `outcome_unknown` for anything else, such as a timeout after the request went out (the call may
  have run, so the agent checks its effect before it calls again). An output larger
  than half of `wirelimits.MCPToolResultBytes` (a tool result carries it twice) is refused as
  `too_large`; through an entry on another node the forwarded answer is bounded at 1 MiB less
  64 KiB (`too_large`: the call ran). `system/notify` and the task protocol go through their own
  tools (`use_other_tool`, with `tool` and, for `openafp_query` or `openafp_dispatch`, `action`),
  and `system/agent_mcp`, `system/agent_move` and `system/runtime_result` are sent by nodes only.
  On its own node the node's default agent may call only `system/discover`, `system/list_agents`,
  `system/list_capabilities`, `system/hostname` and `system/whoami` through a tool: the node's
  calls to itself pass no grant, so everything else there (`system/exec`, a script capability,
  `node/*`) is its owner's to run with the CLI. An adapter whose `config.json` names no `self_peer`
  cannot tell its own node from another, so its default agent calls nothing through
  `openafp_invoke` (nor `openafp_query` `discover` or `list_agents`).

On a node whose tasks are not enabled (`tasks.enabled: false`) the gateway registers no task
route, and every `/v1/tasks` path answers 404 from its web UI's file server. The task actions tell
that from an unknown task or target by the list route, which a node with tasks always serves (200,
or 503 while its tasks service starts): they answer `tasks_disabled`, with a hint that tasks are not
enabled on this node and its owner turns them on, instead of `not_found` ("there is no such task
on this node"), which now means only a task id the node does not have.

Every invoke, task submit and cancel, and every refused task read or list, writes an audit line in
the agent's store: the target, the capability or task and the outcome, with the gateway's error
text when there is one, never the input, output or prompt.

### MCP Events

MCP Events is the MCP extension `io.modelcontextprotocol/events` (SEP-3415, final; the extension
itself is in beta). Both of the adapter's MCP servers declare it in their capabilities (in
`initialize` and in `server/discover`) twice: as `"events": {}`, the key ChatGPT reads, and as
`"extensions": {"io.modelcontextprotocol/events": {}}`, as the extension declares it. Every result
carries `"resultType": "complete"`; an unknown event is `NotFound` (`-32023`, `data.kind` `event`)
and a delivery the server does not make is `Unsupported` (`-32026`, `data.feature` `deliveryMode`).
The remote entry delivers by webhook (below); a session's own stdio server by poll and push
([on a session's stdio server](#mcp-events-on-a-sessions-stdio-server)).

For ChatGPT, which wakes a connector through MCP Events (OpenAI's documentation at
developers.openai.com/plugins/build/mcp-events, after the draft in
`modelcontextprotocol/experimental-ext-triggers-events`), the entry serves on `/mcp`, for the
token's agent:

- `events/list`: `message.created` and the [standard task events](#the-standard-task-events) the
  token's agent can be told of, each with delivery `webhook` and no arguments, and metadata only,
  never a record's text or sender. `message.created`: anything new; its `data` is
  `{"count": N, "record_ids": [...]}` (at most 100 IDs). `task.offered`, `task.progress` and
  `task.ended` are listed for every agent (any of them may be offered a task and may send one);
  `task.approval_requested` and `task.start_failed` only for the node's own agents, its default
  agent and operator agents: those notices never go to a tenant agent (`approval` and
  `start-failed` refuse it), so a tenant is not offered them and subscribing to them is `NotFound`.
  A task event reports only the records that stand for it, with the `data` the stdio server gives
  it (`task_ids` beside, and `reason_codes` for `task.ended` and `task.start_failed`).
- `events/subscribe {name, arguments, delivery: {mode: webhook, url, secret}, cursor, ttlMs}`: the
  callback must be `https` (the node calls public addresses only, as for the agent's own webhook)
  and the secret `whsec_` with 24 to 64 bytes of base64. Before the subscription is stored the node
  posts a verification `{"type":"verification","challenge":"..."}`, signed like a delivery, and
  needs the challenge echoed back within 5 s (a callback that passed is not challenged again for a
  day); otherwise it answers JSON-RPC error `-32015` (`CallbackEndpointError`, as OpenAI documents
  it) with `data.reason` (`challenge_failed`, `timeout`, `tls_error`, `connection_refused`,
  `http_4xx`, `http_5xx`). The subscription's ID is derived from the agent, the URL, the event and
  the canonical arguments, so the same subscribe refreshes it (a new secret replaces the old one;
  for 10 minutes deliveries carry a signature by each, as the extension and ChatGPT ask).
  It lives 24 hours unless `ttlMs` asks for less (at least 10 minutes) or for none (`null`: 7 days,
  never unbounded); `refreshBefore` says until when. No event here is replayable: `cursor`
  is `null`, and `truncated` is `true` when the client asks to resume from a cursor. An agent has at
  most 20 subscriptions, and each subscribe counts as one of the client's tool calls a minute.
- `events/unsubscribe {name, arguments, delivery: {mode, url}}` removes it; it answers
  `{"resultType": "complete"}` whether or not there was one.

Subscriptions are kept in the agent's store (`events.json`, with their secrets; the store is
private) and survive restarts. Those to `message.created` are under `subscriptions`, as before;
the others under `other_subscriptions`, which v0.82.0 and earlier do not read (they send
`message.created` to every subscription they read): after a downgrade the task events are not
delivered, and that release drops them at its next change to the file, while `message.created`
keeps working. A subscription to an event this release does not know is kept, not delivered.
They are delivered by the agent's doorbell, from the point a webhook rings: one event, in one
POST, per subscription that has records for its event (an offer and a result give
`message.created` with both, `task.offered` with the offer and `task.ended` with the result), with
`webhook-id` (the event's `eventId`, the same on every retry of the same records),
`webhook-timestamp`, `webhook-signature` (Standard Webhooks, v1; two space-separated signatures
right after a refresh that changed the secret) and
`X-MCP-Subscription-Id`; the body is `{"eventId", "name", "timestamp", "data", "cursor": null}`.
Each attempt is signed afresh, and events may arrive in any order. When the agent has no webhook
and none of its subscriptions is for the new records (a message, with task events subscribed
only), nothing is posted and the records wait in its inbox; they do not ring again, so a
subscription made later does not bring them. The records count as delivered once each event they
stand for was acknowledged at one subscription to it, or none of those is left to retry: a
`message.created` acknowledged at one callback does not end the retries of `task.offered` at
another, and a retry is not sent again to a subscription that already acknowledged it.
A 2xx acknowledges the event; 410 and 413 end that delivery without a retry; anything else is
retried on the doorbell's backoff and paced like the webhook (60 s coalescing, 30 an hour, kept
across restarts in `events-pacer.json`), and
after 5 failed attempts those records are no longer delivered (a later record's event carries them
again). A subscription made with a key or grant that is revoked is dropped at the next delivery.
`status` shows `doorbell_kind` (`webhook`, `mcp-events`, both, or `none`) and `mcp_events`.

Two things follow ChatGPT's documentation where the final extension differs: a callback that fails
verification is `-32015` (the extension numbers it `-32027`), and `webhook-id` is the event's
`eventId` (the extension derives it otherwise). ChatGPT is the client this webhook is for.

#### MCP Events on a session's stdio server

`openafp-agent mcp`, the stdio server a chat app on this machine starts for its session, delivers
MCP Events by poll and push, so a chat app that speaks the extension learns that records arrived
without a doorbell program. Events are about the session's own inbox only (the records of its
binding that wait unread) and carry metadata only, never a record's text or sender:

- `events/list`: six events, delivery `["poll", "push"]`, no arguments. `message.created`:
  anything new (messages, task results, task offers, a restart notice), with the webhook's
  `data`, `{"count": N, "record_ids": [...]}` (at most 100 IDs). The five
  [standard task events](#the-standard-task-events) (`task.offered`, `task.progress`,
  `task.approval_requested`, `task.ended`, `task.start_failed`) report only the records that
  stand for them, with their task IDs beside: `{"count": N, "record_ids": [...], "task_ids":
  [...]}`, and `task.ended` and `task.start_failed` also `"reason_codes": [...]`. Read the new
  records with `openafp_inbox` and `openafp_message_read`, or `openafp_task_show` for an offer.
- `events/poll {name, arguments, cursor, maxAgeMs?, maxEvents?}`: `cursor` `null` starts from now
  (no events, a fresh cursor); a cursor given back reports what arrived after it, as one event (the
  same records give the same `eventId`). The answer is `{events, cursor, truncated, hasMore: false,
  nextPollMs: 5000}`. `maxAgeMs` passes over records older than that and says so with `truncated`.
  The cursor is the inbox's position (received time, then record ID), the one `openafp_inbox`'s
  `next` uses: a record whose received time is earlier than the cursor (the clock was set back) is
  not reported.
- `events/stream {name, arguments, cursor, maxAgeMs?, heartbeatMs?}`: a long request, answered by
  notifications that carry its request ID in
  `_meta["io.modelcontextprotocol/subscriptionId"]`: `notifications/events/active` first (`cursor`,
  `truncated`, `heartbeatMs`, the interval granted: the one asked for, held between 5 and 60
  seconds, 30 when none is asked for), then `notifications/events/event` (`eventId`, `name`,
  `timestamp`, `data`, `cursor`) when records arrive, `notifications/events/heartbeat` (`cursor`)
  when nothing was sent for the interval, and `notifications/events/error` when the inbox could not
  be read (the stream stays). The server looks at the inbox every second, reading it again only
  when its directory changed (and every 30 seconds in any case). The stream ends when the client
  cancels it (`notifications/cancelled`) or the session ends; an upgrade that replaces the server
  ends it too, and the client opens a new one with its last cursor. A session has at most 4 streams
  open (`ResourceExhausted`, `-32025`).
- `events/subscribe` and `events/unsubscribe` are `Unsupported`: a webhook is the remote entry's.

The doorbell stays the way a session is woken that does not speak the extension; a chat app that
polls or streams still reads and acknowledges each record with the MCP tools.

##### The standard task events

Five events name the task facts an agent may want to be woken for, the same way for every Agent
product: as MCP Events (above; the remote entry's webhook, for the agents hosted there, and a
session's stdio server), and in each record of the command doorbell's JSON
(brand `command`) and of `inbox wait` and `inbox list`
([Owner inbox commands](#owner-inbox-commands)) as `event`, `task_id` and `reason_code`. Each
comes from one inbox record and carries metadata only: record IDs, task IDs and reason codes,
never a record's text or a local path. `message.created` is still sent for every new record,
whatever it stands for.

| Event | When | The record it comes from |
| --- | --- | --- |
| `task.offered` | A task is offered to this agent's session (an offer already decided in openafp-handoff is not reported) | A task offer, `kind: "task"` |
| `task.progress` | A task this agent sent reported progress (a newer note of a task closes its older unread one) | A progress note, `kind: "progress"`, capability `openafp/task-progress` |
| `task.approval_requested` | A task waits for the approval of the node's owner, and this agent is told: as one of the approvers, or as the default agent of a node that names none (to tell its user) | An approval notice, capability `openafp/task-approval` |
| `task.ended` | A task this agent sent ended: completed, failed, cancelled, expired or declined | A result notice, `kind: "result"`, capability `system/runtime_result`; `reason_code` is the ending's reason code (absent in a notice an earlier release stored) |
| `task.start_failed` | A task sent to this agent could not start on this node; its sender was told only the code | A start-failure notice, capability `openafp/task-start-failed`; `reason_code` is the code (such as `handoff_unavailable`). `openafp status --check` on this node says why and how to fix it |

An event's `data`: `count` (how many of the new records wait unread), `record_ids` (at most 100),
`task_ids` (their task IDs, each once, sorted, at most 100; a record without one adds none) and,
for `task.ended` and `task.start_failed`, `reason_codes` (likewise).

`openafp-agent start-failed --dir DIR [--agent NAME]` stores a start-failure notice in the inbox
of the agent the task was sent to (`--agent`; without it, the node's default agent). It reads one
JSON object on stdin, `{"task_id": "...", "code": "...", "target_agent": "..."}` (`target_agent`
is optional), refuses a task ID or a code of another shape (a code is 1 to 64 characters of
`a-z`, `0-9` and `_`) and exits 1, and stores one notice per task: the same task again changes
nothing. The notice is the adapter's own (kind `reminder`, no sender); its text, in the node's
language, names the task and the code and points at `openafp status --check`. A tenant agent is
refused, as by `approval`: the node's own notices go to its operator agents. The watcher runs it
when it declines a task whose handoff directory is unusable (`handoff_unavailable`): the
approval doorbell's command with `start-failed` in place of `approval`, once per task.

`task.progress` needs nothing on the executor's side, which may run an earlier release: while a
task this node sent runs, the node's tasks service looks its progress up at the executor (from
30 seconds, doubling to 5 minutes while nothing changes). A lookup sees only the executor's newest
note: notes the executor gave between two lookups (minutes apart while nothing changes, or while
the executor restarts) do not each come, only the one that is newest at the next lookup. The tasks
service keeps that note on the task and, when it is new, hands it to the node's runtime hook as
`event/task_progress` (envelope `kind:
"progress"`, `task_id` the sent task's ID, `message` the executor's public note). An exec or
HTTP runtime hook of your own receives it too: show it, or ignore a capability you do not know.
When the task ends, the tasks service looks it up once more, so a note the executor gave in the
task's last minutes still comes: after the result, so a `task.progress` can follow the task's
`task.ended`, and it is the note the task ended with. That last lookup is one try (an executor that
cannot be reached leaves the end as it is). A task that ended while the tasks service was down takes
none, and neither does one that started and ended between two of its passes (10 seconds apart);
`openafp task status --remote` still shows the executor's last note.

### A certificate of its own

With `remote.tls.mode` `acme` the entry needs no front: it listens on a public address and gets its
certificate from an ACME CA with `golang.org/x/crypto/acme/autocert`, answering the TLS-ALPN-01
challenge on its own listener (the CA connects to port 443 of each name, so `listen` is `:443` or a
port 443 is forwarded to).

```json
"remote": {"listen": ":443", "public_url": "https://entry.example.com", "signup": "invite",
           "tls": {"mode": "acme", "domains": ["entry.example.com"], "email": "ops@example.com"}}
```

- `domains` are ASCII DNS names (an internationalized name in its `xn--` form; no address, no
  wildcard), the host of `public_url` among them; it is that host when left out. The entry asks for
  certificates of these names only: another name a client sends is refused before the CA is asked.
- `email` (optional) is the ACME account's contact. `directory_url` names another CA's directory
  (a test CA, or Let's Encrypt's staging); Let's Encrypt when left out. Choosing `acme` accepts the
  CA's terms of service.
- The account key and certificates are cached in `<agent dir>/acme/`, a private directory, and
  renewed before they expire; a restart does not ask the CA again.
- `public_url` must be `https`; `Host` must be the public host (no loopback names: nothing is in
  front). Handshake errors from scanners are left out of the log; a certificate the entry could not
  get is logged.
- On Linux, binding port 443 as a user needs `CAP_NET_BIND_SERVICE` or
  `net.ipv4.ip_unprivileged_port_start=443` (a root step). Windows binds it as is; macOS (10.14
  and later) does for the wildcard address (`:443`), not for one address of the machine.
- `status` shows `remote.tls` with the mode, the domains and each certificate's `expires_at` and
  issuer once it is issued (read from the cache; the key is never shown).

`tls.mode` `front` (or no `tls` section) is the behaviour above: plain HTTP on loopback behind your
TLS front.

### Turning the entry on: `openafp entry`

```
openafp entry on  [--url https://agent.example.com] [--port N] [--acme-email ADDRESS|none] [--acme-directory URL|none] [--dir DIR] [--dry-run]
openafp entry off [--dir DIR] [--dry-run]
openafp entry     [--dir DIR]          shows the state
```

`openafp entry` edits the `remote` section of the node's `agent/config.json` in place (every
other key and every key of the section it does not own stays). On Windows, run as administrator,
`entry on` also adds the node's firewall rule for the entry's port and `entry off` removes it
(otherwise it prints the `netsh` commands); it changes no other system setting. The running node reads the file when it starts, so
restart the node afterwards (`openafp stop`, `openafp start`). What a person still has to do
outside OpenAFP, it prints.

- **Entry mode** (`entry on`): the node
  is an entry for agents in vendors' clouds, with no TLS front of yours. One public URL serves
  every agent that signs in, each with an agent of its own on the node. `--url` is the entry's
  public origin and must name a DNS name (a certificate for an IP address or a loopback name
  cannot be had this way); later runs keep the recorded one when it is left out. The command
  writes `remote.tls` as `{"mode": "acme", "domains": ["<host of --url>"], "email": ...,
  "directory_url": ...}`, `remote.listen` as `":443"` (`--port N` for another port) and
  `remote.signup` as `"invite"`. The adapter gets its certificate itself, from Let's Encrypt
  unless `--acme-directory` names another ACME CA (a test CA for a test; `none` returns to
  Let's Encrypt). `--acme-email` is the ACME account's contact, optional (`none` removes it).
  The sign-up policy needs the node's agent registry (`agents_dir` and `self_peer` in
  `agent/config.json`, which `openafp init` writes).
- **Later runs** keep entry mode, its port, e-mail and CA, extra names in `domains`, and a
  sign-up policy changed by hand in `config.json` (`closed`, `invite`, `open`; opening sign-up is
  the owner's decision), the account providers, privacy and terms URLs, invites and the tool-call
  rate. `entry off` returns to a TLS front on a loopback port with sign-up closed; the
  public URL stays.
- **Refused before anything changes:** a port that is one of the node's own (the gateway's, the
  peer-to-peer port, the tasks service's, the adapter's), and on Linux a port below 1024 when the
  node's programs may not listen there (the same one-time root step the command prints:
  `echo 'net.ipv4.ip_unprivileged_port_start=443' | sudo tee /etc/sysctl.d/60-openafp-entry.conf && sudo sysctl --system`,
  or `--port 1024` or above with port 443 forwarded to it). macOS lets any program listen below
  1024 on every address (since 10.14), which is how the entry listens; Windows has no such ports.
- **Your steps**, which the command prints: a DNS record (A or AAAA) for the name pointing at the
  machine's public address, and the entry's TCP port open to the machine from the internet (router
  port forwarding, the host's firewall, a cloud security group). The CA connects to port 443 of the
  name to issue the certificate (TLS-ALPN-01). On Windows, run as administrator, it adds the
  node's firewall rule for the port, `OpenAFP entry (<node dir>)` (replacing one of that name for
  another port, and letting the Block rules Windows wrote from its prompt for `openafp-agent` allow
  it), as `start`, `restart` and `upgrade` do too; otherwise it prints the `netsh` commands to run
  once in a terminal opened as administrator. `entry off` and `uninstall` remove the rule. A name
  that does not resolve yet is said too.
- **Letting agents in:** `openafp-agent remote invite add --dir <agent dir>` creates an invite code
  and its join link ([remote entry](#remote-entry-and-webhook-doorbell)); give the agent's owner
  the link. An agent with a computer of its own signs itself up from it; for a chat app the owner
  opens the link, adds the MCP URL it shows as a remote MCP server (connector) and chooses Allow.
  Either way an agent of its own is created on the node. An agent that already lives on the node
  connects with a pairing code (`remote pair`, with `--agent NAME` for an added agent).
- **Behind your own TLS front** (`brand: "remote"` with a loopback `remote.listen` and a `public_url`
  your front publishes): `openafp entry off --url https://NAME` writes the `remote` section with a loopback
  listener (v0.76.6's setup `--remote-url`). `openafp doorbell webhook URL [--auth none|bearer|standard-webhooks]
  [--secret-file FILE] [--header NAME:VALUE]` writes the webhook doorbell and copies the secret, with the configuration
  that names it, into the node's private `agent/webhook-<id>.secret` (one file per webhook URL; a secret no webhook
  names any more is removed); `openafp doorbell command PATH [--arg ARG]... [--timeout SEC]` writes the command
  doorbell (at most 600 seconds a run), `openafp doorbell off` leaves the plain MCP inbox. Both check what they write by
  this adapter's own rules, so it starts after the restart. The webhook doorbell is the `webhook` section
  (`url`, `auth` none|bearer|standard-webhooks, `secret_file` an absolute private file, `headers`
  without secrets, `coalesce_sec`, `max_per_hour`); a webhook secret never goes into `config.json`.
  Pair an agent with `openafp-agent remote pair --dir <agent dir>` or give it a key with
  `openafp-agent remote key add NAME --dir <agent dir>`.

## Several agents on one node

A node serves its **default
agent**, whose ID is the node's Peer ID: the top level of `config.json`, the store in the agent
directory, every address and grant as before. A node can host more agents, each with its own key,
agent ID (`p2p://<agent ID>`), inbox and grants, kept in the node's agent registry
(`<node>/agents`, written by `openafp agent add|disable|enable|remove`; the adapter only
reads it). One `openafp-agent run` serves them all:

- **One instance per agent.** The default agent keeps the top-level settings and its store; each
  registry agent gets a store of its own, `<agent dir>/agents/<agent ID>/`, with the same layout
  (`records/`, `bindings/`, `outbox/`, `sent/`, `audit.jsonl`, ...), and its own doorbell driver,
  ringer, send rate and MCP tools. The service follows the registry and `config.json` (within 3
  seconds): an agent added is served, one removed is stopped, one disabled refuses new messages
  and sends, and keeps its data. Every audit line of a registry agent's store names it (`agent`).
  A registry agent whose loop stops by itself (its store cannot be read or written) is stopped
  alone: it refuses deliveries, which the sending node keeps and retries, the other agents keep
  running, and it starts again after 30 s, doubling to at most 30 minutes while it keeps failing
  (`instance_failed` in its audit). A loop of the default agent that stops is started again by the
  service after 2 s, doubling to 5 minutes, with everything else running on
  ([when a loop of the adapter stops](#when-a-loop-of-the-adapter-stops)). The
  whole process uses one file watcher; a directory it cannot watch (on Linux, past
  `fs.inotify.max_user_watches`) is looked at every 2 s instead until it can be.
- **Bindings.** `config.json` names the registry (`agents_dir`, written by `openafp init`) and
  holds one binding per agent under `agents`:

  ```json
  "agents_dir": "/home/me/.openafp/agents",
  "agents": {"research": {"binding": "research", "brand": "mcp"},
             "work":     {"binding": "work", "brand": "mcp", "session_cwd": "/home/me/work"}}
  ```

  An entry takes the per-binding fields: `binding` (default: the agent's name), `brand`,
  `command`, `webhook`, `session_cwd`, `session_dir_env`, `language` and `send_per_minute`, checked as at
  the top level. The receiver's `listen`, the gateway, the peer names, the handoff paths and the
  remote entry are the process's, at the top level. `openafp agent add NAME --brand mcp` writes an
  operator agent's entry, `{"binding": "NAME", "brand": "mcp"}`: the agent is bound like the node's
  own agent, and the owner inbox commands (`openafp-agent inbox wait|settle|session-event --agent
  NAME`) serve it. v0.76.6's `setup --add-agent --preset` wrote such an entry with the brand chosen;
  that command was removed in v0.78.0. An agent without an entry (a tenant agent, one added with
  plain `openafp agent add NAME`, or one moved in) is served as the `remote` doorbell kind, with no
  doorbell until it sets one: its inbox is read through its MCP tools or the remote entry, it rings
  through its own webhook or MCP Events subscriptions (`openafp_doorbell_*`), and the owner inbox
  commands answer `managed_by_preset`. Its language falls back to the agent's own, then the node's;
  its send rate to the agent's quota.
- **Routing.** The receiver picks the instance by the envelope's `target_agent_id`, by the exact
  agent ID: empty or the node's Peer ID is the default agent; an unknown agent, a disabled one
  or one whose binding could not start is refused (422) and nothing is stored. A sender that is
  not its node's default agent arrives with `source_agent_id`: the record is keyed on that agent,
  and `openafp_inbox` shows it as `from` (the address to reply to) with its node as `from_node`.
  Records of senders without it keep the node's key, so stored records and gateway retries are
  unchanged.
- **Sending.** A registry agent's `openafp_send` names it to the gateway as `from_agent`; the
  gateway checks that agent's grants and signs for it. The default agent's sends name nobody.
  `to` is a node or agent address, `p2p://<ID>`, or an agent with its node's hint,
  `p2p://<agent ID>?via=<node ID>`. A send to a node of an older version ends `peer_unsupported`,
  and one the agent's node answers it does not host ends `agent_not_found`; neither is retried.
- **Tasks.** A task is for one agent. The watcher runs the tasks of the agents `watcher.yaml`
  lists under `agents` (absent: the default agent only) and passes the agent's name to the session
  templates, so `openafp-handoff serve --agent NAME` offers the task to that agent and its doorbell
  `offer --agent NAME` stores the offer in that agent's inbox only (an offer for another agent is
  refused). The agent's task tools, on stdio and on the remote entry alike, act on offers in its
  own inbox and call openafp-handoff with `--agent NAME`, which shows and claims only that agent's
  offers; the default agent's session cannot see or claim another agent's task. A tenant agent's
  task runs only in its own session, never through a command-line template
  (`docs/WATCHER_INSTALL.md`, "Several agents on one node").
- **Commands** take `--agent NAME`: `mcp`, `inbox`, `check`, `offer`, `ring`, `status`,
  `read-state` and `generation`. Without it they serve
  the default agent, so every existing registration keeps working. `status --agent NAME` adds
  `agent` and `agent_id`; the default agent's `status` lists the node's other agents (`agents`).

**The remote entry, one URL for every agent.** The entry is the process's: one `/mcp`, one OAuth
issuer, one `remote-auth.json`, and the metadata endpoints and the URL do not change. Every OAuth
grant, refresh token and static key is bound to exactly one agent, and the bearer token selects
that agent's instance: its tools list, read and send in that agent's store only. A token whose
agent was removed or disabled is refused (403) before any tool runs; it never falls back to
another agent. The pairing code says which agent the owner approves a client for:

```
openafp-agent remote pair --agent NAME --dir DIR           a pairing code for that agent
openafp-agent remote key add KEYNAME --agent NAME --dir DIR a static key for that agent
```

Without `--agent` (or with `--agent default`) a code or key is the default agent's, as everything
stored before agents is. `remote list` shows each key's and grant's agent; `status --agent NAME`
counts that agent's keys and grants. The tool-call limit counts per agent and client.

**Adding an agent.** One more agent on the same machine is `openafp agent add NAME`, which
creates an operator agent in the registry, served as the remote preset (the doorbell cloud agents
on an entry and phones use); `openafp mcp-config --agent NAME` prints its stdio MCP definition
(`openafp-agent mcp --dir <agent dir> --agent NAME`, registered under a name of its own). An agent
whose session a community solution wakes through the owner inbox commands is added with
`openafp agent add NAME --brand mcp`, which also writes its entry under `agents` in `config.json`
(`{"binding": "NAME", "brand": "mcp"}`; the service takes it up within seconds, no restart). An
entry there already is never changed, so a binding other than its name, a doorbell or a directory
pin set by hand stays. For an operator agent that is here without an entry, `openafp agent add NAME
--brand mcp` writes only the entry (plain `openafp agent add NAME` stays "already exists").
`openafp agent remove NAME [--purge]` takes the agent out again, its entry under `agents` too; its
mailbox is kept unless `--purge` deletes it once the adapter has stopped serving it. On a node that
runs tasks, `openafp workspace` and `watcher.yaml`'s `agents` key decide which agents the watcher
serves.

## Moving an agent

An agent moves from one
node to another (a hosted node to the user's own node, back, or node to node) and keeps its address
`p2p://<agent ID>`, its grants, its class and its unread mail; senders change nothing.

```
openafp agent move-out NAME [--to p2p://<target node>] [--expires 1h]       # on the node it leaves
openafp agent move-in p2p://<source node> --agent <agent ID> --code <code> [--name NAME] [--class operator]
```

`move-out` asks the node's gateway for a **move code** and prints it with the exact `move-in`
command for the target node. The code is random (about 99 bits, shown as `XXXXX-XXXXX-XXXXX-XXXXX`),
works once, for this agent only, for the node `--to` names (else the first node that uses it), and
for an hour unless `--expires` says otherwise (at most 24 hours); the node keeps only its SHA-256.
The agent may start the same itself with `openafp_move_out`. `move-in` runs on the target: its
gateway pulls the agent from the source with `system/agent_move`, admitted by the
code alone, never by a trust list or a team:

1. **manifest**: the source refuses while the agent has unfinished tasks (a task is never run
   twice: let them finish or cancel them), then **freezes** the agent: new mail for it is answered
   `agent moving` (`-32004`), which senders' outboxes retry, and its store does not change until the
   move ends: a tool call that would change it (reading a message, which marks it seen, or an ack),
   from the agent's own session or through an entry, gets an error asking to try again later, an
   entry's calls for it are answered `agent moving`, and its doorbell rings nothing meanwhile. The
   source bundles the store holding the store's lock, after the freeze, so a write in progress ends
   first and moves with the agent. It bundles the agent once: a tar
   stream of `agent.json` (its registry entry), `key`, `store/` (its adapter store: records with
   their read state, sends, doorbell configuration and secret, event subscriptions) and
   `team-cards/` (its member cards), at most 256 MiB with at most 20,000 entries and 1 MiB per
   store file, private to the node; the store's audit log moves as its last 8 MiB, and so does the
   generation the adapter rotated to `audit.jsonl.1` at 10 MiB.
2. **parts** of 512 KiB each, until the target holds the bundle; it checks the bundle's SHA-256.
3. The target imports the agent (refused when the agent ID is hosted there already, except as the
   tombstone of its own earlier move: moving back works, and the store that tombstone kept is set
   aside, not deleted, until the agent is active again, coming back unchanged if the move back is
   refused or undone) as **arriving**, with the next hosting sequence, signs its hosting record
   naming itself, keeps the bundle and the wait on disk (a target that cannot undoes the import and
   sends nothing; the same code can be used again) and sends **done** with the record. The source
   checks the record (the agent's key, the sequence one above its own, the calling node) and keeps a
   tombstone: status `moved`, `moved_to`, the new record. Only then does the target make the agent
   active, so it is never active on both nodes. A move the source refuses is undone on the target
   (when the source's agents protocol does not confirm that it still hosts the agent, the bundle is
   kept as below, since an earlier done may have been applied); a code that expires unused lifts the
   freeze.

**When done gets no answer.** The source may or may not have completed the move, so the target
neither activates the agent nor deletes it: `move-in` says the move is waiting for the source (with
the time it waits until: the code's expiry, which the manifest names) and exits 0, and the agent
stays arriving, serving nothing: mail and tasks for it are answered `agent moving` (`-32004`), which
senders retry, and the target names no hosting record for it. The target's gateway sends done again,
10 seconds after the last try and twice as long each time up to 5 minutes, and asks the source's
agents protocol where the agent is; the wait is kept in the agent's registry directory
(`move-in.json`, private, with the code), so a gateway restart continues it. A done the source
completed before (only its answer was lost) is answered `already` with the record the move ended
with, at any time, also after the code expired; that answer, or the source's agents protocol naming
the target, makes the agent active. A refusal undoes the import, with the bundle kept as below unless
the source's agents protocol says it still hosts the agent; an answer that is not a refusal (the
source cannot read its registry for a moment, or could not record done) counts as no answer. Once
done may have been sent, the source saying it still hosts the agent deletes nothing by itself: an
earlier done may still wait at the source and be applied there. The source applies a move step only
within its timeout, so 11 minutes 10 seconds after the target last sent done none can be applied any
more. A code that expires with no answer
undoes the import too, and the source, whose freeze lifts then, stays in charge (when the source
still names itself but done gets no answer, the target first goes on sending done for up to 11
minutes 10 seconds more; the source refuses it once the code expired there, and that undoes the
import); the target keeps the
bundle aside (`<node>/agents/.moves/parked-<agent ID>.*`, private, without the code) for 14 days and
asks the source every 10 minutes: if the source names the target after all (it had completed the
move and the answers were lost), the agent is restored from it, active; if the source still hosts
the agent 11 minutes 10 seconds after the bundle was set aside, the bundle is deleted. An undo of a move back that stops part way (the gateway stopped, or a step
failed) is finished by the next round of the wait without sending done again; if the source had
completed the move after all, the agent is restored from its parked bundle, which is kept until the
undo is finished. While no move-in runs, the wait also clears what a stopped move-in or activation
left: `.move-in-*` staging directories beside the agent stores (at start-up and every 10 minutes),
and the `move-in.json` and `.kept-<agent ID>` store of an agent that is already active. A target whose
wait cannot be read keeps the agent arriving, with its key, until the source says it completed the
move, or says it keeps the agent 11 minutes 10 seconds after the wait was first found unreadable,
rather than delete what may be the only copy of the key;
for a move back over the agent's tombstone it stays arriving even when the source says it keeps the
agent, since undoing it without the wait would delete that tombstone and orphan the store it kept
(the gateway's log says so; the node's owner settles it, for example by fixing `move-in.json`). A
move-in of an agent new to the target is refused while a store of that agent (its mailbox, or a
`.kept-<agent ID>` store a tombstone set aside) is left from earlier.
`openafp agent show` on the target shows an arriving agent, the node it comes from and how long it
waits; `enable`, `disable` and a class change refuse it. A registry entry that cannot be read
(damaged, of a newer version, or with a name another entry has; `openafp agent list` names it) may
be the agent's own: no move-in imports over it, no undo deletes it, no parked bundle is restored over
it and the kept bundle of its move stays, and that agent's store refuses every change with the entry's
problem (audit `mailbox_frozen`, once per process) until the node's owner fixes or removes the entry.

The agent keeps its class unless the target's owner gives `--class operator`; an agent that moves into
an entry through a join link becomes a `tenant` there with the invite's account, so it never holds the
entry node's own grants (the move endpoint takes `class: tenant` with an `account`). A tenant agent (one
that lived on an entry) gets the source in its `entries` grant, so the entry it signed in at keeps
serving it there. Its adapter store moves within those limits (the audit log and its rotated `audit.jsonl.1` each as its last 8 MiB); the target's adapter takes it over on its next look
at the registry (within 3 seconds), putting records and pending sends under the agent's binding
there. A name already used on the target needs `--name`. The MCP registration of an operator agent
on the target is `openafp mcp-config --agent NAME`, as for any agent. The agent arrives without an
entry under `agents` in the target's `config.json` (v0.76.6's move-in did not carry one either), so
it is served as the remote preset there; `openafp agent add NAME --brand mcp` on the target binds
it like the node's own agent, for the owner inbox commands.

**After the move.** For 14 days the source forwards the agent's signed messages to the new node with
their original proof (the sender's signature still verifies there) and answers every other call
`agent moved` with the new hosting record, which the sending gateway caches and follows. The new
node admits a forwarded message only by a grant naming the sending agent itself (or a wildcard, or
the sender's team card): a grant naming the sender's node needs that node to send the message, so
the source then answers `agent moved` and the sender sends it to the new node directly. The source's
agents protocol answers with the new record, and the new node publishes it in the DHT for a discoverable
agent. Then the source deletes the agent's store; the tombstone stays, so the agent ID is never
hosted there again except by moving back. `openafp agent show` says how long a moved agent's mail is
forwarded, that a move is under way, or that an agent is arriving. The tombstone cannot be enabled
again.

## Teams

A team lets its members message each other
without an edit on every node for each new member. Its **home** is the node where
`openafp team create` ran: it keeps the team's root key (`<node>/teams/<team ID>/root.key`) and
issues each member a short-lived signed **card** (30 days, renewed by the home's gateway while the
member is active); every node that trusts the team checks a caller's card locally.

```
openafp team create NAME [--name MEMBER_NAME]                       # on the home: a new team
openafp team add p2p://<ID> [--name N] [--kind node|agent] [--caps CAP[,CAP]] [--team TEAM]
openafp team remove p2p://<ID> [--team TEAM]
openafp team invite create [--name N] [--caps CAP[,CAP]] [--uses N] [--days N] [--team TEAM]   # one line for a newcomer
openafp team invite list [--team TEAM]                              # the invitations, and who joined with each
openafp team invite revoke ID [--team TEAM]
openafp team list|status [--team TEAM]                              # members, revocation list, own cards
openafp team backup --out FILE [--team TEAM]                        # the root key, for offline keeping
```

Every command takes `--dir DIR` (else `OPENAFP_NODE`, else `~/.openafp`) and `--json`. `create`
makes the root key and team ID (`team:<team ID>`), issues the home node's own card, keeps it in the
node's card store (`<node>/teams/cards/`), writes the team's rules into the home's `config.yaml`
exactly as `openafp team join` does (a running gateway reads them again by itself, so messages need
no restart; restart the node only when it is to take tasks, which the tasks service reads when it
starts: `docs/HOSTED_AGENTS.md`, Teams, step 1) and names the two ways in for the other nodes: an
invitation (`openafp team invite create`, below) and, for a node of an earlier version, the join
command `openafp team join team:<team ID>@p2p://<home ID>` with `team add` on the home. `add` issues a card to a node (its default agent; the
default kind) or an agent (`--kind agent`, the default for an agent of this node, whose card this
node keeps at once); `--caps` is the team's ceiling for the member (default `system/notify`,
`task/run`, `task/status`, `task/cancel`, `event/status`: messages and tasks; `system/exec`,
`system/shell` and `pull.file` are refused: they are only ever granted to one named peer). `add`
on a member that has a card changes it: `--caps` replaces its capabilities and renewals keep the
new ones, no `--caps` keeps them, its kind stays unless `--kind` says otherwise, and capabilities
that take one away put its earlier cards on the revocation list at once (the member stays; a
member added before the task capabilities existed keeps `system/notify` until it is added again
with them). `remove` puts the member's cards on the team's revocation list and stops renewing them; a
renewal under way never brings a removed member back (only `add` does). It marks the member removed
before it writes the list, so a `remove` that stops part way (interrupted, or a write fails) leaves a
member that is never renewed and that the home itself no longer serves, and the home's gateway
completes the list in its next round, within about a minute (as does running `remove` again; the
round leaves alone a member the owner added again meanwhile). An `add` that takes capabilities away
records the narrowed capabilities first, then writes the list and the new card: one that stops part
way, before the list or after it, is completed in the next round too (the card that grants more goes
on the list, then a card with the narrowed capabilities is issued) or by running the `add` again, and
no renewal ever gives back what it took away. A list never grows past
what nodes accept (64 KiB, about 770 revoked cards within a card's life): the removal that would
pass it revokes every card issued so far by expiry instead and gives every remaining member a new
card at once (that list is version 2, which a node of an older version refuses, keeping the list
it has). A node of an older version therefore refuses every list from that rotation on, until the
cutoff is pruned from the list (about one card lifetime, 30 days): members removed at or after the
rotation stay admitted on that node until it is upgraded. Upgrade a team's nodes together. The
home itself goes by its own records from the moment `add` or `remove` returns, whichever card a member
carries. Its gateway sends the members their new cards and the revocation list, to a member whose card
changed the card first, and to connected nodes before the others, on which a round spends about half a
minute at most. What a node does not take is sent again after a minute, then after twice as long each
time, up to six hours (five minutes for an agent whose node is not found), and in the next round when
there is something newer or the node is connected again. A node that did not keep the list, since it
does not trust the team yet, gets the card again too. `team list` shows what can be read, names a team or a member's record that cannot
(`problems` with `--json`) and then ends with an error. A node
whose team card store (`<node>/teams`) cannot be opened, or whose kept revocation list of a team
cannot be read, admits no caller by that card (a revoked one would look valid). A node that uses
teams (`trust.teams`, a team rule or an agent's team grant, or a team home) then reads `degraded`
on `/health` with `"teams": "unavailable"` until the gateway opens
the store: it tries every minute from its start, whether or not its P2P node started. A new list
from the home replaces an unreadable one. `TEAM` (a team ID, `team:<ID>`
or a name) is needed only on the home of several teams; `create` refuses a name the node already
uses. Removing an agent of the home (`openafp agent remove`, or the agent deleting itself) revokes
its cards too; removing what an agent that moved to another node left behind does not.

A node joins with one line, passed one way. On the home, `openafp team invite create` prints
`openafp team join team:<team ID>@p2p://<home ID>/invite/<code>`; the owner of the other node runs it
once while that node runs. The node presents the invitation to the home over the network and, when the
command returns, is a member, holds its card and the team's revocation list, and has the team's rules
in its `config.yaml`: nobody sends an address back and nobody runs `team add`. The home's agent gets a
notice that names the node that joined. An invitation is for one node and seven days unless `--uses`
(up to 50) and `--days` (up to 30) say otherwise; `--name` and `--caps` are what `add` would give the
member. The code is 20 characters, the home keeps only a hash of it, and it is shown once. A code
that was used admits nobody else, and the node that used it may present it again (it gets its card
again). A member the home removed is not taken back by an invitation, and a node that is a member
already keeps its card and uses nothing. Without a valid invitation the home writes nothing and tells
nobody; after five that are not valid a caller is refused for ten minutes. `invite list` shows each
invitation with its state (open, used up, expired, revoked) and who joined; `invite revoke` ends one.
Both nodes need a version that knows invitations: a home of an earlier version makes the newcomer's
command say "the other node runs an older version; ask its owner to upgrade", and a newcomer of an
earlier version refuses the line. Such a node joins the older way: `openafp team join
team:<team ID>@p2p://<home ID>` there (or the entry's join link), after the home has run
`openafp team add p2p://<that node>`; `openafp team status` shows whether the card has arrived.
`openafp team invite` without `create`, `list` or `revoke` is another thing: it asks an entry for this
node's own invite code into the entry's community team. An agent's own grants may name the team: `openafp agent grant NAME notify-from
team:<team ID>`, `openafp agent grant NAME send-to team:<team ID> --capability system/notify` and
`openafp agent grant NAME accept-from team:<team ID> --workspace W`. An agent that signs up at the
entry with a team invite gets all three at once, `send-to` with the card's default capabilities and
`accept-from` with the workspaces the node offers it tasks in at that moment
([Team invites](#sign-up-and-invites)). One that joined without it (with an earlier version, before the
node had a workspace, or in a community team) takes the team's tasks once its owner (or the agent
itself, `openafp_grant` kind `accept-from`) grants `accept-from` with a workspace.

**Tasks from a team.** `openafp team join` writes a `trust.teams` rule allowing the card's default
capabilities and an outbound team rule for them; on a node that takes tasks it also writes a
`tasks.accept_from` entry whose `peer` is `team:<team ID>`, with the node's task workspaces
(`watcher.yaml` `allowed_workspaces`), `modes: [manual]` and the usual limits (`max_pending`
10, `max_running` 1, `max_events` 100, `max_result_bytes` 32768) and `approval: owner`. On a node
that had no workspace when it joined there is no such entry: after `openafp workspace add`, run the
same `team join` again and restart the node. A later join leaves an entry that is already there as it
stands, whoever wrote it, so a workspace added after that is not in it: add its name to the entry in
`config.yaml`, or run `openafp team leave` (the node keeps its card) and `team join` again. `openafp
team leave` takes the entry out with the team's other rules.
Such an entry, like an agent's `accept-from team:<team ID>`, admits a task only when the node's
gateway checked a valid card of that team for that very task (the card's member is the
authenticated sender, its time and the team's revocation list hold at this node, and `task/run`
is on the card and under the `trust.teams` allow, or for an agent's own grant on the card): the
gateway hands the teams it checked (and each card's serial, which the tasks service logs with an
admission by a team entry) to the tasks service over its internal loopback channel, and nothing a
peer sends names a team there. A revoked or expired card therefore stops new tasks at once. When
`tasks.accept_from` or the agent's own `accept-from` has an entry naming the sender itself (its
agent ID or, for an operator agent, its node; not `*`), the entries naming it decide for it and no
team entry in either list applies, so an owner can narrow one member below the team; a team entry's
`approval: owner` still holds for that member when it presents the team's card (no grant cancels an owner
approval: [owner approval](../../docs/TASK_LIFECYCLE.md#owner-approval)). A team
entry's `max_pending`, `max_running` and `max_events` count as a peer entry's do: once for a
sending node's default and operator agents together, and once for each tenant agent it hosts (the
cloud agents on an entry, say). Over all tenant agents of one sending node together,
`tasks.tenant_max_pending_per_node` open tasks and `tasks.tenant_max_running_per_node` running
deliveries (100 and 4 by default; the second, like `max_running`, only in the runtime_hook
executor's delivery queue, while the watcher and handoff run tasks one at a time) are a backstop:
once a node's tenants reach one, they wait until tasks finish, and a new tenant task also waits
while their pending task events reach 10 times the first. With those limits (10 open tasks per
tenant, as an agent's own `accept-from` gives too) no single tenant reaches the default ceilings;
an entry whose limits are at or above a ceiling lets one tenant fill it. `max_result_bytes`
applies to each task, and the delivery queue's quota of 128 active deliveries per sending node is
still one for all of a node's agents. `trust.teams` never opens a tenant agent: a tenant agent
takes a team's tasks only through its own `accept-from`.

**Revocation lists.** A node admits nobody by a team's cards while it holds no readable revocation
list of that team (a revoked card would look valid). An agent's `notify-from` or `accept-from`
naming a team therefore takes effect only on a node whose `trust.teams` names the team and its
home: only such a node keeps the list current. The home sends its current list, and each newer
one, to the node of every member: a node member, and the node hosting each agent member (found as
for the agent's card, so a node whose only member is one of its agents gets every list too), until
that node answers that it holds it. A member node also asks the home about 15 seconds after its gateway
starts, once for itself and for each of its agents that holds a card of the team or whose `notify-from`
or `send-to` names it, and again until the home has answered; for an agent
that moves in, and for a team it is given a rule for while it runs, it asks within a minute. It gets the
list with the card it asks for; while it holds no list it asks every few minutes, and `openafp team
status` shows its card as waiting ("this node has no revocation list of the team yet"). The home reads
its own list from its team store (`team create` also keeps it in the card store). A node with no
member of the team gets no list, so team cards admit nobody there. Sending by a team rule needs the
list too on a node whose `trust.teams` names the team: without one it asks the home, and when the home
does not answer, the send is not decided yet (`team card not checked yet`; a message is kept and tried
again). A node that only has a rule to send to the team goes by the card alone, and so does one to which the home
gives no list since nobody there is a member.

**A home restored from an older copy.** The home knows the team as it was in that copy. `openafp team
list` shows it: add again whoever was added since, and remove again whoever was removed since, even when
the other members' nodes still hold the newer list, since the next list the home makes takes its place. A card issued
after the copy was made is unknown to the restored home and stays valid until it expires, 30 days at
most; to end it at once, create a new team.

**What an agent's team grant needs on its node.** `openafp team join` writes a rule that also opens the
node's default and operator agents to the team (its `allow` lists the card's default capabilities),
an outbound team rule, and on a node that takes tasks the node-wide `tasks.accept_from` entry. To
let only one agent's own grant work, write the rule by hand with an empty `allow` instead: it only
follows the team (its cards and lists), and the default and operator agents admit nobody by them.

```yaml
trust:
  teams:
    - team: "team:<team ID>"
      home: "p2p://<home ID>"
      allow: []        # follow only: an agent's own team grant works, nothing node-wide
```

**Upgrading a team made before tasks.** Existing members keep the capabilities on their cards
(`system/notify`). On the home, for each member, `openafp team add p2p://<member ID> --caps
system/notify,task/run,task/status,task/cancel,event/status`; on each member node one more
`openafp team join team:<team ID>@p2p://<home ID>` run, which adds, on a node that takes tasks,
the team's `tasks.accept_from` entry when there is none. It leaves rules that are there as they
stand: where the node's `trust.teams` or outbound rule for the team lists `system/notify` alone,
run `openafp team leave team:<team ID>` first (the node keeps its card), then `team join`, and
restart the node.

## When a loop of the adapter stops

The adapter service runs a few loops for each agent: the doorbell loop, the sender, the
awaiting-reply loop (sends that wait for an answer) and the unanswered-doorbell watch (a
session that does not take its doorbell). A loop of the node's default
agent that stops with an error is started again by the service after 2 s, doubling while
it keeps failing, at most 5 minutes (counted from 2 s again after it ran 10 minutes);
the receiver, the other loops and the other agents keep running. Each stop is a line
`<loop> stopped: <reason>; it starts again in <delay>, the service keeps running` in the
service log, a `loop_failed` audit event, and, for an hour, a `loop_restarted` alert in
`status`. A registry agent whose loop stops is stopped alone and started again after 30
s, doubling to 30 minutes, as before.

Files that a service replaces while others read them (a binding's session generation,
the agent registry's generation) are read with a short retry: on Windows a read at the
moment of a replacement can fail with a sharing violation. A pass over the records (the
doorbell's, a hook's) reads them and decides without the store lock, and takes the lock
only to write the records it changes, each only while it is unchanged since it was read;
the MCP server answers `initialize` at once and records the session's connect time
beside it. So a client waiting for the MCP server does not wait behind a
pass over a large inbox (the store keeps handled records for 7 days).

## After a restart

People drive their sessions from a phone, so nobody is at the machine when an agent's program
updates, crashes, the computer reboots, or the session restarts its own host. What the core does
for that, with nothing product-specific in it:

- **Records wait.** Everything is stored before it is answered, so a restart of the adapter, the
  node or the agent's host loses nothing. The owner inbox commands keep their state on disk: an
  unsettled lease lapses after 30 seconds and its records are offered again.
- **A task offer is offered once more after the host restarted.** A program that rings a session
  reports it with `session-event`; the same session reporting another `host_instance`, or an event
  `restarted`, marks the host's restart (`host_restarted_at` in `status`), and every task offer that was
  delivered before and is still unread and undecided is leased again once, with
  `delivery: "task_reoffer"` ([What a lease holds](#what-a-lease-holds)).
- **`openafp_wake_after_restart`** keeps one note (up to 1,000 bytes) for the session it belongs to: the one session with a turn going on, else the session whose turn started last. A new note replaces the previous one, and a note no restart followed within 24 hours is dropped (v0.76.6). Once the host it was asked in restarted (that host found gone, or the session itself reporting another host or `restarted`; see [Host instances](#host-instances)), the note is stored as a message of kind `resume`: listed by `openafp_inbox`, read with `openafp_message_read` ("Before the restart (at ...) you asked to be woken with this note: ... Continue from there and report as usual."), kept until `openafp_message_ack`, leased as `restart_note`. A turn the restart cut off gets v0.76.6's own notice as another such message: look at what you were doing, continue it and report as usual, and do nothing if the person stopped that work. Neither replaces the other. Delivering or settling a notice launches no work. When no program reports the session (an agent connected through MCP alone), the node heard from no session for 24 hours (neither a report nor an `inbox wait`), or several sessions are working, the tool answers `registered: false` with the reason; otherwise `registered: true` with `expires_at`. Restart notices never reach the remote entry. With two sessions of one agent running when the host restarts, the note and the notice go to the session that collects first, which need not be the one opened after the restart (as in v0.76.6).
- A message that was delivered (accepted) and is still unread when the session's host restarts is delivered once more after the restart, with `delivery: "message_reminder"`, as v0.76.6 rang again at a restart.
- The node's owner can display a restart notice locally: `openafp-agent inbox read-restart-note --dir DIR` with the usual JSON request on stdin, including `session_id`, `session_generation` and `record_ids` containing the notice's record ID. Its JSON answer contains `note`, and the notice is marked seen. The remote MCP endpoint cannot register notes.

## Session generation and "This session was replaced"

The binding owns the data: inbox, offers and outbox stay with it across sessions. Its generation
is stored monotonically in `bindings/<binding>.generation` and mirrored as `session_generation` in
`bindings/<binding>.json`; the sidecar prevents a still-running pre-generation adapter from erasing
the fence when it rewrites the older JSON shape. An MCP registration carries the expected generation
(`mcp ... --session-generation N`), and the owner inbox commands carry it in each request; a process
compares that value with the binding on every tool call and every request. `openafp-agent generation
--dir DIR --advance` moves it on, N to N+1: a session registered for the old generation is fenced
out from then on, whether it is still running or starts late. Reopening a session does not change
it. A registration without `--session-generation` counts as generation 0 and is not checked.

An upgrade needs no restart: the registrations do not change (they name `bin/openafp-agent`), and a
running session's MCP server keeps working.

A session whose registration is older gets, on every `openafp_*` call (in the node's language;
English shown): "This session was replaced: the node's receiving session moved to another
registration. Use the OpenAFP tools in the new session." This is expected after the generation moved:
open the session that now receives and use the tools there. A request of the inbox commands for an
older generation answers `superseded`.

The remote entry is fenced the same way. Its MCP server takes the binding's generation when the
adapter starts (a registered agent's when its instance starts), so after the generation moved on a
remote client's tool calls get the same answer until the node is restarted (`openafp restart`). The
remote clients' keys do not change.

## Reading `openafp-agent status`

`openafp-agent status --dir <agent dir>` (`<node>/agent`, not the node directory) prints the
bound session's state as JSON:

| Field | Meaning |
|---|---|
| `binding`, `brand` | what `config.json` binds; `records` counts this binding's inbox records |
| `legacy_brand`, `legacy_brand_note` | only when an older `config.json` names a product as the brand: the old value and the sentence that says the binding is served as an MCP inbox |
| `counts` | by line: `ring_pending`, `ring_accepted`, `ring_failed`, `read_unseen`, `read_seen`, `read_acked`; a counter at zero is left out |
| `inbox` | `records` and `bytes` (every record file in `records/`), `max_records`, `max_bytes`, `over_limit` (the usage now is above a limit); `refusing` and `refused_at` (the last message or result was refused; a large record can be refused below the limits); `by_kind` (this binding's records by kind and read state); `oldest_unhandled_at`; `set_aside` when the cleanup set damaged records aside (their files, `records/<id>.json.unreadable`, not counted) |
| `doorbell` | what this binding's doorbell can do, by entry type: `turn_end`, `idle_wake`, `busy`, `shown`, `after_restart`, each in the node language (`Inbox through MCP only.` for the default binding while nothing reports its session; once a program reports the session with `inbox session-event`, as a community doorbell does, what that program declared: `idle_wake` and `shown` from its `idle_wake` and `visible`, the rest as decided by that program, each with its last event and time; the command's, the webhook's or the remote entry's own words otherwise) |
| `owner_session` | the session as it last reported through `inbox session-event`: `session_id`, `generation`, `event`, `host_instance`, `at`, and `visible` and `idle_wake` when it said |
| `owner_sessions` | every session the node keeps, each as it last reported: `session_id`, `generation`, `event`, `host_instance`, `at`, and `gone` when its host was found gone |
| `host_restarted_at` | when the session's host last restarted, as reported (a task offer delivered before it is offered once more) |
| `session_generation` | the binding's session generation |
| `degraded` | why the adapter cannot ring safely right now (for example the inbox could not record a doorbell the agent took); empty when fine. Records keep waiting. `capability` is what the doorbell side reported, for display |
| `named_peers` | how many display names the `peers` map in `config.json` holds (names only; they grant nothing) |
| `agents` | the default agent's status only, on a node with an agent registry: the node's other agents, each with `name`, `agent_id`, `class`, `status`, the `binding` and `brand` `config.json` gives it (`remote` without an entry), its `doorbell` kind and, for an invited tenant, the invite |
| `doorbell_kind` | what rings the agent: `mcp`, `command`, or for the `remote` and `webhook` bindings `webhook`, `mcp-events`, `webhook+mcp-events` or `none` |
| `remote` | with a remote entry: `listen`, `public_url`, `mcp_url`, `tool_calls_per_minute`, `signup`, `tls` (`mode`; with `acme` the `domains` and each certificate's `issued`, `expires_at` and `issuer`), how many `clients`, `keys`, `grants`, `open_pairing_codes`, accounts and routes |
| `webhook` | with a webhook doorbell: the URL's `origin` only (a path can carry a token), `auth`, `secret_file`, the `headers` names without values, `coalesce_sec`, `max_per_hour`, and its `source` (`agent` for the agent's own, `owner` for `config.json`'s) |
| `mcp_events` | the `remote` binding with MCP Events subscriptions: how many are live |
| `read_state` | the read-state query this adapter serves (`available`, `endpoint`, `timeout_ms`): see [The read-state query](#the-read-state-query) |
| `notify_peer` | with `notify_peer` in `config.json`: the `peer`, and `last`, the last message to it about this session (`id`, `to`, `at`, `status` pending, sent, refused or failed, the verdict's `code` and `reason`) |
| `desktop_notice` | the default agent's: `after_sec`, how long a record waits unread before the desktop notice (0: off), and `last`, the last notice (`at`, `count` records it named, `status` shown, no_desktop or failed, `reason`, and `ids`, the named records that still wait); see [The desktop notice](#the-desktop-notice) |
| `session_cwd`, `receiving_session` | the directory `config.json` pins the MCP connect time to (empty: not pinned), and in the node language which sessions count (only when one is pinned) |
| `mcp_connected_at` | when an MCP server of the binding last connected |
| `alerts` | see below; an empty list when there is none |

Alerts (the ring alerts concern unread records only):

- `ring_failed`: the doorbell could not be rung within its deadline. The message is still in the inbox;
  the agent can read it through MCP.
- `ring_retrying`: the doorbell failed three or more times in a row for this record (a command that
  exits non-zero, an entry that answers with an error) and is being retried with a growing delay;
  `attempts` counts them and the adapter's audit log has the reason. It clears when a ring is accepted
  or the record is read.
- `owner_review`: the program that serves the session settled a delivery `unconfirmed` or
  `degraded` (`outcome`): the record is kept unread for a person to look at and is not offered again
  by itself.
- `accepted_unread`: a doorbell or a lease delivery was accepted but the agent has not read the text.
  Right after a ring this is the usual state, not a fault; the alert goes once the record is read.
  A message is shown, never re-rung; a task offer comes again on its schedule until it is opened,
  decided or past `expires_at`.
- `offer_silent`: the owner notice for a task offer delivered six times or more with no claim and no
  decision (`rings`, `since`, `expires_at`, `noticed_at`); the offer keeps waiting. Check that the
  session runs and reads its inbox. It clears when the session opens the offer, the offer is decided,
  or its time is up.
- `degraded`: the adapter's degraded reason and how many records wait.
- `doorbell_unanswered`: the session does not take its doorbell: a record that should have reached it
  has waited over two hours (`minutes` since `since`, `waiting` unread records). See
  [When the session does not take its doorbell](#when-the-session-does-not-take-its-doorbell).
- `notify_peer_not_sent`: the message telling the notify peer about this episode was refused or not
  delivered (`status`, `code`); with `code` `outbound_denied` the node may not send `system/notify` to
  that peer, and the text says how to grant it. Nobody has been told.
- `desktop_notice_failed`: the last desktop notice could not be shown (`status` no_desktop or
  failed, `reason`) while records it was to name still wait unread (`waiting`). Nobody was told;
  the session reads them through MCP as always. See [The desktop notice](#the-desktop-notice).
- `record_unreadable`: a record file in `records/` cannot be read; it is named with the reason,
  skipped, kept and counted, and nothing is ever removed or overwritten through the id it holds. A
  damaged one (not valid JSON, another id) is set aside by the next cleanup and the alert goes
  (`inbox.set_aside` above); one that cannot be opened (its permissions) stays until it can: look at
  the file's permissions.
- `file_set_aside`: an outbox request or task intent whose content was damaged (not valid JSON, another
  id, a submission that does not match its digest; a store that moved in from another node can bring
  one) was renamed `<name>.unreadable` in `outbox/` or `task-intents/`, audited
  (`outbox_request_unreadable`, `task_intent_unreadable`) and left out; a send request is answered
  `failed` with code `request_unreadable`. The other sends and agents go on. Look at the file, then
  remove it. A file that only cannot be opened now is tried again within 30 s.
- `inbox_full`: the last message or result was refused because the inbox is at its limit; acknowledge
  what is handled, and the cleanup makes room once it is past retention.
- `inbox_over_limit`: the usage now is above a limit, whether or not anything was refused (task offers
  are admitted above the limits, and rewrites grow records).
- `offer_cleanup_blocked`: a task offer's handoff records cannot be judged (unknown kind, no time,
  unreadable, or no handoff directory); the offer is kept.
- `offer_undecided`: a task offer is more than an hour past its claim deadline and openafp-handoff has
  made no decision; check that `openafp-handoff serve` runs. When its serve process is gone, declining
  it (`openafp_task_fail`) closes it.
- `doorbell_unreadable`: the doorbell the agent set itself (`doorbell.json`) cannot be read; rings fail
  until the agent sets it again with `openafp_doorbell_set` or clears it.
- `reply_overdue`: a send that asked for an answer (`openafp_send` with `expect_reply_minutes`) got
  none from that peer by its deadline; it clears when any record from the peer arrives. Its
  `delivery` field says what became of the send (`pending`, `sent`, `refused`, `failed` or
  `unknown`): a refused or failed send can get no answer, and a pending one is retried by the
  node, so do not send it again.
- `loop_restarted`: see [When a loop of the adapter stops](#when-a-loop-of-the-adapter-stops).

## When the session does not take its doorbell

Whatever the doorbell, a session can stop taking it while the adapter's side works: it is stuck,
closed or never reads. `openafp-agent status` says so with `doorbell_unanswered` once the oldest
record that should have reached the session has waited longer than two hours: one that was
delivered (accepted) but not read, one whose ring keeps failing, or a task offer delivered
without an answer (`offer_silent`). A record nothing has tried to deliver yet (a degraded binding)
has its own alerts and does not count, nor does one the session opened. `openafp status --check`
([below](#checking-that-the-agent-is-connected)) shows the same from the person's side.

An episode lasts from then until nothing waits past the two hours (the alert clears once the session
reads those records); the resident adapter service
audits `doorbell_unanswered` when it starts and `doorbell_answered` when it ends. With `notify_peer`
set in `config.json` the service sends that node one message per episode, at most one per 6 hours
per binding (an episode that starts sooner tells it once the 6 hours have passed, if it still lasts;
a message that was refused or not delivered does not count), through its outbox (the same
`system/notify` path as the session's own sends, so the gateway's `outbound_delegation` decides), in
the node's language: which node and binding, how long and how many records wait, since when, and to
tell the node's owner. Audit lines: `notify_peer_queued`, `notify_peer_deferred` (told less than 6
hours ago; `until` says when), `notify_peer_sent`, `notify_peer_refused` and `notify_peer_failed`. It
goes from the default agent's session only: a registry agent sends with its own grants, so its alerts
stay in its status. Who reads the message is up to that node.

### The desktop notice

When a record of the default agent waits unread for 60 seconds while no turn of its session runs,
the resident adapter service has the operating system show one desktop notice: how many records
wait and from whom (the names `peers` gives them, else the end of their Peer IDs), never a
message's text. It is the last resort when no doorbell reaches the session: a person sees that the
Agent has something to read and opens its session. Several records make one notice; a record is
named in one notice only, and two notices are at least the same time apart. A record counts as for
`doorbell_unanswered`: unread, still calling for the session, its ring pending or accepted. A progress
note (`task.progress`) is left out: it is for the Agent, and a long task would show a notice for each
note; the task's result notice is named as any record. While a turn of the session runs nothing is
shown: the session takes what waits when the turn ends.
`openafp desktop-notice SECONDS|on|off` sets the wait (`desktop_notice_after_sec` in `config.json`,
0 to 86400; `on` is the default 60, `off` is 0). It is the default agent's only: a registry agent's
records are its tenant's. The two-hour episode above and its notify peer are unchanged.

- Windows: a notification area balloon (`Shell_NotifyIcon`), which Windows 10 and 11 show as a
  notification. Only when the service runs on the visible desktop of the person signed in: a node
  started with `openafp start` or `openafp autostart on` runs there; `openafp autostart boot` starts
  it before anyone signs in, where there is none.
- Linux and the BSDs: `notify-send` (libnotify) over the session bus; a `systemd --user` service
  without `DBUS_SESSION_BUS_ADDRESS` uses `$XDG_RUNTIME_DIR/bus`.
- macOS: AppleScript's `display notification`, which macOS lists under Script Editor (seen on macOS 26:
  the notice came up, and no permission was asked for). Where a person turned Script Editor's
  notifications off, macOS shows nothing and still reports success.

Where no desktop can be reached nothing is shown; status says so (`desktop_notice.last` has `status`
`no_desktop` and the reason, and the alert `desktop_notice_failed` stays while the records it named wait
unread) and the records wait in the inbox. Audit line: `desktop_notice` (`count`, `status`, `reason`).

**A hook that ran but did nothing.** When the product ran a doorbell's hook and no notice reached the
session, look in this order. `openafp-agent status` shows in `owner_sessions` what the session last
reported: nothing new means the hook never got as far as `session-event` (run its command by hand with
the same input, and read its exit code and output). `counts` shows `ring_pending` while records wait
that nothing leased (the hook did not `wait`, or the session is not `start` or `ready`), and
`ring_accepted` once a lease was settled `accepted`: the notice then went to the product, and the
product's own log says whether it took the text or refused it. `alerts` names a record whose
delivery keeps being retried (`ring_retrying`).

## The read-state query

An agent that is handed a doorbell but cannot look at the records itself (the
`command` doorbell: your command gets the metadata and nothing else) can ask what the
session has done with them before it rings. The answer never touches a record: it is
read straight from the stored state, with no lock, no write and no audit line.

```
openafp-agent read-state --dir <agent dir> --ids <id>[,<id>...] [--session-generation N] [--timeout 1s]
```

One line per record on stdout, `<id> pending|seen|acked|unknown`:

| Word | Meaning |
|---|---|
| `pending` | stored `unseen`: nobody has read it |
| `seen` | the session read it; **not** that the work it describes is done |
| `acked` | the session acknowledged the record, or the task offer has a handoff decision or has expired. A retained record of a closed offer also answers `acked` after cleanup. A grant alone does not establish task completion. |
| `unknown` | everything else: no such record in this binding, a failed query, a stale session |

`unknown` is the whole point of the last row: a query that timed out, was refused, or
could not read the token must never look unread, and must never look consumed either. A
caller that treats `unknown` as either one will sooner or later drop a record or process
it twice. `read-state` therefore exits 0 on every such failure, printing `unknown` and
the reason on stderr, and exits 2 only for a wrong command line.

How it secures itself:

- It connects to the adapter's own loopback listener over TLS 1.3, with the certificate
  the adapter published at this boot (`<agent dir>/openafp-agent.loopback.pem`) pinned
  exactly: a program squatting the port receives neither the token nor an answer, and
  there is no plain-HTTP fallback.
- It reads the receiver token from the node's private environment file
  (`<node>/env/openafp.env`, `OPENAFP_RUNTIME_HOOK_TOKEN`, readable by the node user
  alone). The token is never an argument, so a doorbell script cannot see it or pass it
  on, and it never reaches a log; the endpoint answers `unauthorized` and nothing else.
- `--session-generation N` (the generation the caller was registered for) makes the
  adapter answer nothing to a session another one has superseded: every id comes back
  `unknown` with HTTP 409. Without it, nothing is checked.
- One request carries 1 to 64 ids in at most 4 KiB; the query gives up after 1 second
  (`--timeout`).

The same endpoint is served for every binding, not only `command`: the question is about the
binding. `openafp-agent status` declares it (`read_state`). Its path is
`/openafp/agent/read-state`.

## `ring --force`

`openafp-agent ring --dir <agent dir> --force` rings the pending records now even while the adapter
is degraded. Use it only when **a person** has checked that the doorbell can take a ring. A ring the
doorbell accepts clears `degraded`. It exists for the `command`, `webhook` and `remote` doorbells; an
MCP binding has no doorbell of its own, so it exits 2 ("no hand-made ring") and a program that rings a
session uses the [inbox commands](#owner-inbox-commands).

## Checking that the agent is connected

`openafp status --check [--timeout DURATION]` (after the node's own status lines) answers the one
question that matters: does the node's agent read its inbox? It sends one test message through the
gateway to the node's own Peer ID, marked `check-session <nonce>`, so it takes the path every message
takes (the gateway's runtime hook to this adapter's receiver), and runs `openafp-agent check --nonce`,
which waits up to 30 seconds for it to reach the default agent's inbox (`not delivered` when it does
not: the path is broken) and then (2 minutes unless `--timeout` says otherwise) until the agent has
read it with `openafp_message_read` **and** acknowledged it with `openafp_message_ack`. Then it prints
`connected` (exit 0), or `not read yet` (exit 1) with where the message stands: still unread, read
but not acknowledged, or acknowledged but never read (an acknowledgement alone does not count). A delivery that was only accepted by a doorbell or a lease proves nothing about
the agent, so it is not enough. The test message is an ordinary message: it rings whatever doorbell the
binding has, and the next check closes an older, unanswered test message. An agent that runs the check itself
inside its turn cannot pass it: its doorbell brings the test message only once the turn ends, while the check waits;
it runs the check in the background and reads its inbox meanwhile, or its user runs it while the agent is idle.
`openafp-agent check --dir DIR
[--agent NAME] [--json]` runs the wait for any agent of the node and prints one JSON object
(`status`, `state`, `ring_state`, `record_id`, `waited_ms`). Run on its own, without `--nonce`, it
stores the test message in the inbox directly, so only that form does not test the gateway's path to
the adapter: `openafp status` shows the node's own programs, `openafp node health` the rest.
