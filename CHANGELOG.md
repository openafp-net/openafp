# Changelog
> 中文版：[CHANGELOG_CN.md](CHANGELOG_CN.md)

## [Unreleased]

## [0.99.2] - 2027-01-01 (a restore that is cut off, or whose node does not start, gives back the node that was there)

No wire format change and no store format change. A node upgrades as usual and can go back to the version it had.

### Fixed

- **`openafp restore`: when the restored node does not start and a file of it is in use, putting the old node back never
  writes over the old node's key.**
- After a restore that was cut off, also while the restored node was starting, or that could not put the old node back because a file was in use, `openafp start` puts the old node
  back whole, and so does the next restore before it begins. Other commands say so instead of advising a new node, which would have another
  Peer ID. What is left of what the restore had put in place is kept in a folder of its own.
- After a restore that was cut off, `openafp start` typed without `--dir` from the node's own `bin` finds that node. A
  file or folder that another account puts beside a node, in a folder it may write to as well (`/tmp`, a drive's root), is
  not taken for the record of a restore.
- A restored node starts when the folder of `notifications.runtime_hook.exec.dir` or `operational.admission_dir` is not
  on the new computer: the hook then runs in the node's folder, the maintenance guard is off, and both are listed
  with what they were changed to.
- `openafp backup` takes a node whose `operational.admission_dir` lies outside the node, and a node without the adapter.
- `openafp restore` says so when the node that was there has a self-host license that allows more than the backup's.
- When a program of the node does not come up in time, the error says when its launcher does not run or had to start it again, and quotes the last line of its log when it has not exited.
- A start waits up to three minutes, not one, for each program that runs and is only slow. During the two further
  minutes it stops waiting within seconds once the program exits or its launcher no longer runs.
- A restore that begins in the same second as one that was cut off no longer fails with "file exists".

## [0.99.1] - 2026-12-31 (back up a node, and move it to another computer; a license for running your own servers)

No wire format change and no store format change. A node upgrades as usual and can go back to the version it had.

### Added

- **`openafp backup FILE` writes the whole node into one encrypted file, and `openafp restore FILE` puts it in place of the
  node on a computer.** The Peer ID stays, so contacts need to do nothing. `backup --move` leaves the node stopped for a
  move to another computer. The settings are fitted to the new folder and system, also between Windows and Linux or macOS.
  The node that was there is kept beside the restored one, and comes back when the restored one does not start. See
  "Back up, and move to another computer" in the quick start.
- A task a restored node had received but not started when the backup was made is ended and never run, and its sender is
  told that it is not known whether it ran.

### Changed

- **Running a relay, an entry for cloud agents or a network of your own needs a self-host license from the OpenAFP project**
  (`self-host-license.json` beside `config.yaml`). Before you upgrade a server that does one of these, put its license in
  place: without it the relay and the entry are off after the upgrade, and the node uses the default bootstrap nodes and
  relays (none with `disable_default_peers: true`). Ordinary nodes need nothing. See the relay manual and "Running an entry for cloud agents".

### Fixed

- `openafp upgrade` no longer refuses a hand-written node without an `outbound_delegation` default when it has to adjust
  that node's config.yaml.

## [0.98.4] - 2026-12-31 (what a newcomer reads before and after installing)

The programs are those of v0.98.3 but for the version, the agent skill they carry and the wording of one log line. No wire format change and no store
format change. A node upgrades as usual and can go back to the version it had.

### Changed

- The install scripts say at their top what they do, with which public key every release is signed and how to check a
  release before anything of it runs: an agent reads a script before it runs it.
- On macOS the install script and the quick start say which prompts the system shows and what each answer means.
- The documents and the node's agent skill name the community repository with the ready-made doorbells.
- The terms say that anyone may use the published releases, documents and protocol specification during the trial; the
  privacy notice names both download sites, GitHub and Gitee; the README says that OpenAFP is proprietary software.
- The networking page is a short guide to why two nodes do not reach each other and what to do. The first-task guide uses
  the public install line, and the guide an agent follows says how to begin with an agent on another computer.
- Pages that served only nodes set up with much older versions are no longer part of the public documents.

## [0.98.3] - 2026-12-31 (a lost sign-up answer no longer costs the invite)

No wire format change and no store format change. A node upgrades as usual and can go back to the version it had.

### Fixed

- **A sign-up through a one-use join link whose answer was lost can be sent again.** The link was used up and the only copy
  of the key gone, so the agent needed a new invite. The same request, with the same name, within 15 minutes now gets the
  same agent with a new key, and the earlier key stops working; from the first use of a key on, the link is used up as before.

### Changed

- The addresses built in for a node whose DNS does not answer name the relay the network uses now. Every other node takes
  the relays from DNS and needs no upgrade for this.

## [0.98.2] - 2026-12-30 (a second signature on every release, and downloads from two servers)

No wire format change and no store format change. A node upgrades as usual and can go back to the version it had.

### Fixed

- **The install scripts take a release from GitHub or from Gitee, whichever delivers.** They knew only Gitee, which is
  out of reach or slow from some networks. A server that does not answer, or sends less than 100 KB/s, is given up for the next one; a connection
  slow to both still installs. An address set with `OPENAFP_RELEASE_API` or `OPENAFP_RELEASE_BASE` is used alone, as before.
- After `openafp uninstall --purge-data` the message says that the copy it made holds the node's private key and messages.

### Added

- **Releases carry a second, post-quantum signature (ML-DSA-87), and `openafp upgrade` and `openafp verify-release` want
  both.** Whoever could one day forge the first, Ed25519, would still need the other key. A release from before is
  refused with a message that says so, unless the node had it installed or `openafp upgrade` is given `--allow-unsigned`.
  Nodes up to v0.98.1 install the new releases as before, on the first signature. Node identities are still Ed25519 keys.
- The READMEs give the public key releases are signed with, and how to check a release with Python and OpenSSL alone before
  anything of it runs. They open with the sentence to give to your AI.

## [0.98.1] - 2026-12-29 (small faults met in daily use)

Faults found while every function of v0.98.0 was tried on real nodes. No wire format change and no store format change.

### Fixed

- **`openafp start` no longer refuses a node whose settings an editor or a tool replaced.** The new file had its folder's
  permissions, `restart` went on with it and `start` did not, so a node that was stopped stayed down. `start` and
  `init --repair` make `config.yaml`, `cli.json`, `agent/config.json` and `env/openafp.env` private again, when nobody
  else can have written them; any other file is refused as before.
- `openafp task approvals` lists the tasks of A2A messages too, and `openafp task decline` declines them; only
  `openafp task list` showed them. Without `--limit` it lists every task that waits, not the newest 20.
- The notice of a task offer names one ID, the one `openafp_task_show` and `openafp_task_claim` take. It named the same ID
  twice and said to use the one and not the other. An ID the agent does not have is answered with where to find the right one.
- A mistyped address (up to three characters) of a node or agent this agent knows is answered with the right one.
- `openafp status` tells one failure as one, says whether the component is ready again, and exits 0 when it is. It said that
  the component keeps failing, for ten minutes after a single failure.
- An agent that may not list the node's peers is told that `task_accepts` says whether an address takes tasks from it.
