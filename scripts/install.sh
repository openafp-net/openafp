#!/bin/bash
# For whoever reads this before running it, a person or an agent.
# Made by OpenAFP (https://openafp.net, https://github.com/openafp-net/openafp).
# It downloads one release over HTTPS, compares it with the release's
# SHA256SUMS, unpacks it into ~/.openafp, makes a node there, starts it and has
# it start when you log in. It works in your own account: no administrator
# rights, no change to the firewall or the router. The node lets nobody send
# it messages or tasks until you add them.
# Every release is signed. The public key (Ed25519, "openafp-2026") is
#   c/Dag3h3EcERz/vKhB30tzxBZmR2l4dGqkbAcrMVFtE=
# An upgrade is checked with the program the node already has. A first install
# has no such program: to check the signature yourself, with Python and OpenSSL
# only and before anything of ours runs, see "Checking a Release Yourself" in
# the README of the repository above.
# To take it away again: openafp uninstall --purge-data (it says where it leaves a copy)
set -euo pipefail

# The same releases are on GitHub and on Gitee: some networks reach only one of
# them, or one of them only slowly. An address the person set is used alone.
API_URLS=("https://api.github.com/repos/openafp-net/openafp/releases/latest" "https://gitee.com/api/v5/repos/openafp/openafp-public/releases/latest")
if [ -n "${OPENAFP_RELEASE_API:-}" ]; then API_URLS=("${OPENAFP_RELEASE_API}"); fi
RELEASE_BASES=("https://github.com/openafp-net/openafp/releases/download" "https://gitee.com/openafp/openafp-public/releases/download")
if [ -n "${OPENAFP_RELEASE_BASE:-}" ]; then RELEASE_BASES=("${OPENAFP_RELEASE_BASE}"); fi
CONFIG_DIR="${OPENAFP_CONFIG_DIR:-${HOME}/.openafp}"
case "${CONFIG_DIR}" in /*) ;; *) CONFIG_DIR="${PWD}/${CONFIG_DIR}" ;; esac # the link below names it
# The link to the node's own openafp goes in the person's own ~/.local/bin: no
# administrator rights are needed anywhere. Earlier versions of this installer
# linked or copied into /usr/local/bin (LEGACY_BIN_DIR), which is only checked.
BIN_DIR="${OPENAFP_INSTALL_DIR:-${HOME}/.local/bin}"
LEGACY_BIN_DIR="/usr/local/bin"
BINARIES="openafp-gateway openafp tasks-service openafp-agent openafp-handoff openafp-watcher openafp-maintenance openafp-launch"
MANIFEST="release-manifest.json"
# What an entry's copy of this script sets that carries a team invitation's
# code (its download address and its join link) stays in this script: the
# programs it starts (openafp init, team join, upgrade, and the node's
# programs the upgrade starts) never get it in their environment.
JOIN_URL="${OPENAFP_JOIN_URL:-}"
unset OPENAFP_JOIN_URL OPENAFP_RELEASE_BASE

# Root installs only where the directory is root's own. Run as root with another
# user's HOME (macOS keeps it), this script came to that user's node: openafp refused
# to upgrade it, but root's copy of the release stayed there, and the user's own
# install then stopped at it every time.
others_place() { # root, and $1 or the directory it is to be made in is another user's
  local place="$1"
  [ "$(id -u)" -eq 0 ] || return 1
  while [ ! -e "${place}" ]; do place=$(dirname "${place}"); done
  [ ! -O "${place}" ]
}
if others_place "${CONFIG_DIR}"; then
  echo "ERROR: ${CONFIG_DIR} belongs to another user: run the install line as that user, not as root (nothing was changed)" >&2
  exit 1
fi

# Only HTTPS, also after a redirect: the checksum is fetched from the same
# server as the archive, so a downgraded hop could replace both. curl refuses
# such a redirect before it asks the hop for anything. wget has no setting
# for it (--https-only is for recursive downloads: GNU Wget 1.21.4 follows a
# redirect to plain HTTP with it, measured 2026-12-19), so wget prints every
# hop's answer (-S, also with -q) and a download that went through a hop that
# is not HTTPS is emptied and refused. Those answers stay in a variable and
# are never printed: a redirect's address can carry the invite code. The address
# goes to curl or wget on its standard input (printf is the shell's own), not
# on its command line, which other users of the machine can read in the
# process list: an entry's download address carries an invite code. A failed
# download names what was asked for (the third argument), never the address.
# The fourth argument is the pace while there is another server to ask: "quick"
# gives up one that does not answer or sends less than 100 KB/s for 15 seconds,
# "patient" one under 10 KB/s for a minute. wget knows no lowest speed: there
# the whole download gets the time an archive of 60 MB takes at that speed.
download() {
  local source_url="$1" destination="$2" what="${3:-the requested file}"
  local curl_limits="--connect-timeout 30" wget_limits="--timeout=60 --tries=3" wget_time=""
  case "${4:-}" in
    quick) curl_limits="--connect-timeout 10 --speed-limit 100000 --speed-time 15" wget_limits="--timeout=15 --tries=1" wget_time="timeout 600" ;;
    patient) curl_limits="--connect-timeout 30 --speed-limit 10000 --speed-time 60" wget_limits="--timeout=60 --tries=1" wget_time="timeout 6000" ;;
  esac
  command -v timeout >/dev/null 2>&1 || wget_time=""
  case "${source_url}" in
    https://*) ;;
    *) echo "ERROR: refusing a non-HTTPS download location" >&2; exit 1 ;;
  esac
  case "${source_url}" in
    *[[:space:]\"\\]*) echo "ERROR: refusing a download location with a space, a quote or a backslash" >&2; exit 1 ;;
  esac
  local code=0 answers="" line="" target="" scheme=""
  if command -v curl >/dev/null 2>&1; then
    printf 'url = "%s"\n' "${source_url}" | curl -fsSL ${curl_limits} --proto '=https' --proto-redir '=https' --tlsv1.2 -o "${destination}" -K - || code=$?
  elif command -v wget >/dev/null 2>&1; then
    answers="$(printf '%s\n' "${source_url}" | ${wget_time} wget -q -S ${wget_limits} --https-only -O "${destination}" -i - 2>&1)" || code=$?
    while IFS= read -r line; do
      line="${line#"${line%%[![:space:]]*}"}"
      case "${line}" in
        [Ll][Oo][Cc][Aa][Tt][Ii][Oo][Nn]:*) ;;
        *) continue ;;
      esac
      target="${line#*:}"
      target="${target#"${target%%[![:space:]]*}"}"
      case "${target}" in
        [Hh][Tt][Tt][Pp][Ss]://*) continue ;;
      esac
      # An address without a scheme stays on the server that named it.
      scheme="${target%%:*}"
      if [ "${scheme}" = "${target}" ]; then continue; fi
      case "${scheme}" in
        ""|*[!A-Za-z0-9+.-]*) continue ;;
      esac
      : > "${destination}"
      echo "ERROR: refusing ${what}: the server redirected the download to a location that is not HTTPS" >&2
      exit 1
    done <<ANSWERS
${answers}
ANSWERS
  else
    echo "ERROR: curl or wget is required" >&2
    exit 1
  fi
  if [ "${code}" -ne 0 ]; then
    echo "ERROR: could not download ${what} (exit code ${code})" >&2
    exit 1
  fi
}

# Runs "$1 ADDRESS PACE" for each of the other arguments until one works: first
# quickly, then with patience, for a connection that is slow to all of them; the
# last attempt has no pace, however slow it is. An attempt is a subshell (a
# failed download exits), and only the last one's errors are printed. The notes
# name the public servers, never an address.
from_any() {
  local task="$1" pace="" address="" left=0
  shift
  if [ "$#" -eq 1 ]; then "${task}" "$1" ""; return; fi
  left=$(($# * 2))
  for pace in quick patient; do
    for address in "$@"; do
      left=$((left - 1))
      if [ "${left}" -eq 0 ]; then "${task}" "${address}" ""; return; fi
      if ("${task}" "${address}" "${pace}") 2>/dev/null; then return; fi
      address="${address#https://}"
      echo "NOTE: ${address%%/*} did not deliver it; trying the next server" >&2
    done
  done
}

latest_version() { # $1 the address of the latest release's description, $2 the pace
  local metadata version
  metadata=$(mktemp)
  download "$1" "${metadata}" "the description of the latest release" "$2"
  version=$(sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "${metadata}" | head -1)
  rm -f "${metadata}"
  if [ -z "${version}" ]; then
    echo "ERROR: latest release response has no tag_name; set OPENAFP_VERSION explicitly" >&2
    exit 1
  fi
  printf '%s\n' "${version}"
}

# $1 where the releases are, $2 the pace. The archive and its checksum list come
# from one place, the small list first: a server without it costs no archive.
fetch_release() {
  download "$1/${VERSION}/SHA256SUMS" "${WORK_DIR}/SHA256SUMS" "SHA256SUMS of release ${VERSION}: a release without this checksum list (an older one) cannot be installed by this script" "$2"
  download "$1/${VERSION}/${ARCHIVE}" "${WORK_DIR}/${ARCHIVE}" "${ARCHIVE} of release ${VERSION}" "$2"
}

resolve_version() {
  if [ -n "${OPENAFP_VERSION:-}" ]; then
    printf '%s\n' "${OPENAFP_VERSION}"
    return
  fi
  from_any latest_version "${API_URLS[@]}"
}

detect_platform() {
  local os_name arch
  case "$(uname -s)" in
    Linux) os_name="linux" ;;
    Darwin)
      os_name="darwin"
      # As README says: the install goes on, and the person knows.
      echo "NOTE: macOS was tested by hand on real Macs; no automated test runs on a Mac yet, as they do on Linux and Windows." >&2
      echo "NOTE: macOS may say that OpenAFP can run in the background, and ask whether openafp-launch may find devices on local networks: Allow lets the node find other nodes on your own network; with Don't Allow it reaches others over the internet." >&2
      ;;
    *) echo "ERROR: unsupported OS: $(uname -s)" >&2; exit 1 ;;
  esac
  case "$(uname -m)" in
    x86_64|amd64) arch="amd64" ;;
    aarch64|arm64) arch="arm64" ;;
    *) echo "ERROR: unsupported architecture: $(uname -m)" >&2; exit 1 ;;
  esac
  printf '%s-%s\n' "${os_name}" "${arch}"
}

sha256_file() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  else
    echo "ERROR: sha256sum or shasum is required" >&2
    exit 1
  fi
}

# link_cli points ${BIN_DIR}/openafp at the node's own ${CONFIG_DIR}/bin/openafp,
# which openafp upgrade writes and keeps at the node's version.
# A copy of the programs in ${BIN_DIR} stayed at the version this installer
# put there while the node was upgraded, so the openafp on PATH went stale.
# A directory the person cannot write is not worked around with elevated rights: the
# link is then left for the person to make. Root makes none in another user's: that
# user's own openafp could be there. In the node's own bin it would take the place of
# the program itself (ln of macOS), and in a folder of that name it would be made inside.
link_cli() {
  local target="${CONFIG_DIR}/bin/openafp" link="${BIN_DIR}/openafp"
  if others_place "${BIN_DIR}"; then
    echo "WARNING: ${BIN_DIR} belongs to another user, so root makes no link there; call the node's openafp by its full path: ${target}" >&2
  elif [ ! "${BIN_DIR}" -ef "${CONFIG_DIR}/bin" ] && ! { mkdir -p "${BIN_DIR}" && { [ -L "${link}" ] || [ ! -d "${link}" ]; } && ln -sfn "${target}" "${link}"; } 2>/dev/null; then
    echo "WARNING: could not link ${link} to ${target}; call the node's openafp by its full path, or link it yourself" >&2
  fi
}

# on_path DIR: PATH has the folder DIR, however it is written there.
on_path() {
  local entry rest="${PATH}:"
  while [ -n "${rest}" ]; do
    entry="${rest%%:*}"
    rest="${rest#*:}"
    case "${entry}" in /*) if [ "${entry}" -ef "$1" ]; then return 0; fi ;; esac
  done
  return 1
}

# run_openafp LABEL COMMAND... runs one openafp command and stops the install
# when it fails. The message names the step (LABEL) and the exit code, never
# the command's arguments: one of them can be a secret.
run_openafp() {
  local label="$1" code=0
  shift
  "$@" || code=$?
  if [ "${code}" -eq 126 ]; then
    # The program is there but may not run: a temporary directory mounted
    # noexec (hardened servers), or a policy.
    echo "ERROR: openafp ${label} could not be run from $(dirname "$1") (exit code 126): this system does not let programs run there, as on a /tmp mounted noexec; run the install line again with TMPDIR set to a directory where programs may run, for example TMPDIR=\"\${HOME}/.cache\"" >&2
    exit 1
  fi
  if [ "${code}" -ne 0 ]; then
    echo "ERROR: openafp ${label} failed (exit code ${code})" >&2
    exit 1
  fi
}

# join_team joins the team OPENAFP_JOIN_URL named (JOIN_URL). The invitation
# goes to openafp on its standard input, never on its command line (which
# other users of the machine can read in the process list), and a failure
# does not repeat it.
join_team() {
  local code=0
  printf '%s\n' "${JOIN_URL}" | "${RELEASE_DIR}/openafp" team join - --dir "${CONFIG_DIR}" || code=$?
  if [ "${code}" -ne 0 ]; then
    echo "ERROR: openafp team join failed (exit code ${code}); the invitation is not repeated here" >&2
    exit 1
  fi
}

# The lock of one install of a version in the node's downloads is a symbolic
# link whose target names the process that holds it (pid=<PID>). Making a
# link is one step that fails when the name exists, so a lock never exists
# without its holder (a lock directory made before its pid file was written
# looked left over to a second run, which removed it). A lock
# whose holder has ended is taken over under a second lock (<lock>.takeover)
# and removed only while it still names that holder: two runs taking over the
# same lock never both go on, and a lock another install has just made is
# never removed.
LOCK_MINE="pid=$$"

# lock_holder LOCK prints the process ID a lock names ("" when there is none
# any more) and fails for a file that is not a lock of this installer.
lock_holder() {
  local target pid
  if [ -L "$1" ]; then
    target=$(readlink "$1" 2>/dev/null) || return 0
  elif [ -e "$1" ]; then
    return 1
  else
    return 0
  fi
  case "${target}" in
    pid=*) pid="${target#pid=}" ;;
    *) return 1 ;;
  esac
  case "${pid}" in
    ''|*[!0-9]*) return 1 ;;
  esac
  printf '%s\n' "${pid}"
}

# process_runs PID: kill -0, or ps for a process of another user.
process_runs() {
  kill -0 "$1" 2>/dev/null || ps -p "$1" >/dev/null 2>&1
}

refuse_lock() {
  echo "ERROR: another install of OpenAFP ${VERSION} runs$1; wait until it ends, then retry. If no install runs, remove $2 and retry" >&2
  exit 1
}

refuse_foreign_lock() {
  echo "ERROR: $1 is not a lock this installer made; if no install of OpenAFP ${VERSION} runs, remove it and retry" >&2
  exit 1
}

# take_version_lock LOCK takes the lock of this version's install, or refuses.
take_version_lock() {
  local lock="$1" guard="$1.takeover" holder taker attempt
  for attempt in 1 2 3; do
    # ln would make its link inside a directory of the lock's name.
    if [ -d "${lock}" ] && [ ! -L "${lock}" ]; then
      refuse_foreign_lock "${lock}"
    fi
    if ln -sn "${LOCK_MINE}" "${lock}" 2>/dev/null; then
      LOCK="${lock}"
      return 0
    fi
    holder=$(lock_holder "${lock}") || refuse_foreign_lock "${lock}"
    if [ -z "${holder}" ]; then
      continue # let go meanwhile
    fi
    # A holder with this run's own process ID is one that ended (its ID
    # was given to this run): this run made no lock yet.
    if [ "${holder}" != "$$" ] && process_runs "${holder}"; then
      refuse_lock " (process ${holder})" "${lock}"
    fi
    # Left by a run that ended: taken over under the second lock, and only
    # while it still names the holder that ended.
    if { [ -d "${guard}" ] && [ ! -L "${guard}" ]; } || ! ln -sn "${LOCK_MINE}" "${guard}" 2>/dev/null; then
      taker=$(lock_holder "${guard}") || taker=""
      if [ -n "${taker}" ] && process_runs "${taker}"; then
        refuse_lock " (process ${taker} is taking over a lock left by a run that ended)" "${lock}"
      fi
      refuse_lock "" "${lock} and ${guard}"
    fi
    if [ "$(lock_holder "${lock}" || true)" = "${holder}" ]; then
      rm -f "${lock}"
    fi
    rm -f "${guard}"
  done
  refuse_lock "" "${lock}"
}

# remove_copy removes a copy of the release that is not needed any more. One this
# user may not remove (an install run as root left it) is named and stops nothing.
remove_copy() {
  rm -rf "$1" 2>/dev/null || echo "WARNING: could not remove $1, an old copy of the release that nothing uses: remove it yourself" >&2
}

# release_lock removes the lock this run holds, and only that one.
release_lock() {
  if [ -n "${LOCK}" ] && [ "$(readlink "${LOCK}" 2>/dev/null || true)" = "${LOCK_MINE}" ]; then
    rm -f "${LOCK}"
  fi
  LOCK=""
}

VERSION=$(resolve_version)
if ! printf '%s' "${VERSION}" | grep -Eq '^[A-Za-z0-9][A-Za-z0-9._+-]*$'; then
  echo "ERROR: release version ${VERSION} is not a plain tag name" >&2
  exit 1
fi
PLATFORM=$(detect_platform)
ARCHIVE="openafp-gateway-${PLATFORM}.tar.gz"
# The script's own work directory. It is not TMPDIR: assigning TMPDIR keeps
# it exported where it already was (pam_tmpdir, macOS always), and the node
# the upgrade starts would inherit a directory this script deletes at its end.
WORK_DIR=$(mktemp -d)
INCOMING=""
LOCK=""
trap 'rm -rf "${WORK_DIR}"; if [ -n "${INCOMING}" ]; then rm -rf "${INCOMING}"; fi; release_lock' EXIT

echo "==> Installing OpenAFP ${VERSION} (${PLATFORM})"
from_any fetch_release "${RELEASE_BASES[@]}"

EXPECTED_HASHES=$(awk -v file="${ARCHIVE}" '{sub(/\r$/, "", $2); if ($2 == file || $2 == "*" file) print $1}' "${WORK_DIR}/SHA256SUMS")
if [ -z "${EXPECTED_HASHES}" ]; then
  echo "ERROR: SHA256SUMS has no entry for ${ARCHIVE}" >&2
  exit 1
fi
# A name listed twice makes the list ambiguous, whatever the archive holds.
if [ "$(printf '%s\n' "${EXPECTED_HASHES}" | wc -l)" -ne 1 ]; then
  echo "ERROR: SHA256SUMS lists ${ARCHIVE} more than once; the checksum list is ambiguous, so the archive was not checked" >&2
  exit 1
fi
EXPECTED_HASH="${EXPECTED_HASHES}"
ACTUAL_HASH=$(sha256_file "${WORK_DIR}/${ARCHIVE}")
if [ "${ACTUAL_HASH}" != "${EXPECTED_HASH}" ]; then
  echo "ERROR: SHA-256 verification failed for ${ARCHIVE}" >&2
  exit 1
fi

STAGE="${WORK_DIR}/release"
mkdir -p "${STAGE}"
tar xzf "${WORK_DIR}/${ARCHIVE}" -C "${STAGE}"
for required in ${BINARIES} "${MANIFEST}"; do
  if [ ! -f "${STAGE}/${required}" ]; then
    echo "ERROR: release archive is missing ${required}" >&2
    exit 1
  fi
done

# The release's signature is checked before anything is made or changed, with
# the program the node already has: a release asked about itself proves
# nothing, and SHA256SUMS comes from the same place as the archive. A new
# node, or one older than signatures (v0.97.0), has no such program; the
# release's own then only finds out early that it is unsigned.
for checker in "${CONFIG_DIR}/bin/openafp" "${STAGE}/openafp"; do
  if [ -x "${checker}" ] && "${checker}" verify-release --help >/dev/null 2>&1; then
    if ! "${checker}" verify-release "${STAGE}" --version "${VERSION}" --dir "${CONFIG_DIR}"; then
      echo "ERROR: release ${VERSION} was refused; nothing was installed or changed" >&2
      exit 1
    fi
    break
  fi
done

# Quotes a path or argument for POSIX sh copy-paste: double quotes for ordinary
# paths, single quotes when the value holds $, backtick, ", or \.
sh_quote() {
  case "$1" in
    *[\$\`\"\\]*)
      printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"
      ;;
    *)
      printf '"%s"' "$1"
      ;;
  esac
}

# Copies an earlier version of this installer put in ${BIN_DIR} (or in the
# /usr/local/bin it used before) stay at their version: name them for the
# person to remove. Those of another user, and the node's own programs, are none.
OLD_COPIES=""
for dir in "${BIN_DIR}" "${LEGACY_BIN_DIR}"; do
  if others_place "${dir}" || [ "${dir}" -ef "${CONFIG_DIR}/bin" ]; then continue; fi
  for binary in ${BINARIES}; do
    if [ "${binary}" != "openafp" ] && [ -f "${dir}/${binary}" ] && [ ! -L "${dir}/${binary}" ]; then
      quoted=$(sh_quote "${dir}/${binary}")
      case " ${OLD_COPIES} " in *" ${quoted} "*) ;; *) OLD_COPIES="${OLD_COPIES} ${quoted}" ;; esac
    fi
  done
done

# A node without config.yaml is a new one: openafp init makes it, from the
# verified release, before anything else is put in its directory (init
# refuses a directory that holds other files). It writes config.yaml itself;
# this script never does.
#
# A first install that stopped before its end (a download lock, a refused
# upgrade, a readiness timeout) leaves install.pending in the node: the run
# that finishes it is still the first, and turns autostart on (a retry that
# saw config.yaml kept autostart off before).
FRESH=0
if [ ! -f "${CONFIG_DIR}/config.yaml" ]; then
  FRESH=1
  run_openafp init "${STAGE}/openafp" init --dir "${CONFIG_DIR}"
  : > "${CONFIG_DIR}/install.pending"
elif [ -f "${CONFIG_DIR}/install.pending" ]; then
  FRESH=1
fi

# Keep the verified release (binaries and manifest) for
# openafp upgrade --release, which checks every file against the manifest.
# The copy is made beside it under a temporary name and swapped in once
# complete: a reinstall of the same version that is interrupted, or runs out
# of space, keeps the release downloaded before. One install of a version
# works here at a time (a lock that names its process, take_version_lock;
# one left by a run that ended is taken over), so two never clear each
# other's copies.
DOWNLOADS_DIR="${CONFIG_DIR}/downloads"
RELEASE_DIR="${DOWNLOADS_DIR}/${VERSION}"
mkdir -p "${DOWNLOADS_DIR}"
if [ ! -w "${DOWNLOADS_DIR}" ]; then
  echo "ERROR: this user cannot write in ${DOWNLOADS_DIR}, which an install run as root may have made: rename that folder and run the install line again" >&2
  exit 1
fi
take_version_lock "${DOWNLOADS_DIR}/.${VERSION}.install-lock"
if [ -e "${RELEASE_DIR}" ] && [ ! -f "${RELEASE_DIR}/${MANIFEST}" ]; then
  echo "ERROR: ${RELEASE_DIR} exists but is not a downloaded release; move it away and retry" >&2
  exit 1
fi
# What an earlier run of this version left beside it when it was cut off
# (no other run works here now): a copy moved aside in the middle of the swap
# goes back first, so the release downloaded before is kept, then the rest is
# removed.
if [ ! -e "${RELEASE_DIR}" ]; then
  for previous in "${DOWNLOADS_DIR}/.${VERSION}.previous-"*; do
    if [ -f "${previous}/${MANIFEST}" ]; then
      mv "${previous}" "${RELEASE_DIR}"
      break
    fi
  done
fi
for leftover in "${DOWNLOADS_DIR}/.${VERSION}.incoming-"* "${DOWNLOADS_DIR}/.${VERSION}.previous-"*; do
  if [ -d "${leftover}" ]; then
    remove_copy "${leftover}"
  fi
done
INCOMING="${DOWNLOADS_DIR}/.${VERSION}.incoming-$$"
cp -R "${STAGE}" "${INCOMING}"
if [ ! -f "${INCOMING}/${MANIFEST}" ]; then
  echo "ERROR: the copy of the release in ${INCOMING} is incomplete" >&2
  exit 1
fi
if [ -e "${RELEASE_DIR}" ]; then
  PREVIOUS="${DOWNLOADS_DIR}/.${VERSION}.previous-$$"
  mv "${RELEASE_DIR}" "${PREVIOUS}"
  if ! mv "${INCOMING}" "${RELEASE_DIR}"; then
    mv "${PREVIOUS}" "${RELEASE_DIR}"
    echo "ERROR: could not put the new copy of the release in place; the earlier one is kept" >&2
    exit 1
  fi
  remove_copy "${PREVIOUS}"
else
  mv "${INCOMING}" "${RELEASE_DIR}"
fi
INCOMING=""
echo "OpenAFP ${VERSION} downloaded and verified: ${RELEASE_DIR}"

# An entry that served this script for a team invitation names the team to
# join (OPENAFP_JOIN_URL). The node is not running yet or is about to be
# restarted by the upgrade below, which is when the team's rules take effect.
# Joining again is safe: the entry spends no use of the code for a member.
if [ -n "${JOIN_URL}" ]; then
  join_team
fi

# Installs the release into the node (releases/<version> and bin/), starts the
# node and waits until it is ready.
run_openafp upgrade "${RELEASE_DIR}/openafp" upgrade --release "${RELEASE_DIR}" --dir "${CONFIG_DIR}"
release_lock
link_cli

# A new node starts again when the person logs in; an existing node keeps the
# autostart setting its person chose.
if [ "${FRESH}" -eq 1 ]; then
  if ! "${CONFIG_DIR}/bin/openafp" autostart on --dir "${CONFIG_DIR}"; then
    echo "WARNING: turning autostart on ended with the error above; run again: $(sh_quote "${CONFIG_DIR}/bin/openafp") autostart on --dir $(sh_quote "${CONFIG_DIR}")" >&2
  fi
  rm -f "${CONFIG_DIR}/install.pending"
fi

echo ""
echo "==> Node status"
"${CONFIG_DIR}/bin/openafp" status --dir "${CONFIG_DIR}" || true
echo ""
echo "OpenAFP ${VERSION} is installed."
if [ "${BIN_DIR}/openafp" -ef "${CONFIG_DIR}/bin/openafp" ]; then
  if [ "${BIN_DIR}" -ef "${CONFIG_DIR}/bin" ]; then
    echo "  CLI:     ${CONFIG_DIR}/bin/openafp"
  else
    echo "  CLI:     ${CONFIG_DIR}/bin/openafp (linked as ${BIN_DIR}/openafp)"
  fi
  if ! on_path "${BIN_DIR}"; then
    echo "  ${BIN_DIR} is not on your PATH: add it, or call the CLI by its full path."
  fi
else
  echo "  CLI:     ${CONFIG_DIR}/bin/openafp"
fi
echo "  Node:    ${CONFIG_DIR}"
if [ -n "${OLD_COPIES}" ]; then
  echo "  Old copies from an earlier install stay at their version and are not used by the node; remove them:"
  echo "    rm${OLD_COPIES}"
fi

# The skill is there only where the release carries it (OPENAFP_VERSION can
# name an earlier one) and the upgrade could copy it (that only warns).
if [ -f "${CONFIG_DIR}/skills/openafp/SKILL.md" ]; then
  cat <<NEXT

==> Next step: paste this line to your Agent

    Connect yourself to OpenAFP by following ${CONFIG_DIR}/skills/openafp/SKILL.md

  It checks the node, registers the MCP server that \`openafp mcp-config\` prints, and
  can set up a doorbell that wakes it when a message arrives. An Agent that uses Agent
  Skills can add that folder to its skills.
NEXT
fi
