# OpenAFP installer for Windows 10 1803+ / PowerShell 5.1+
# `irm | iex` runs this in the caller's own session: it runs in a script block
# of its own, so its $ErrorActionPreference and variables end with it.
#
# For whoever reads this before running it, a person or an agent.
# Made by OpenAFP (https://openafp.net, https://github.com/openafp-net/openafp).
# It downloads one release over HTTPS, compares it with the release's
# SHA256SUMS, unpacks it into ~\.openafp, makes a node there, starts it and has
# it start when you log in. It works in your own account and needs no
# administrator rights; run as administrator, it also adds a Windows Firewall
# rule for the node's own gateway. The node lets nobody send it messages or
# tasks until you add them.
# Every release is signed. The public key (Ed25519, "openafp-2026") is
#   c/Dag3h3EcERz/vKhB30tzxBZmR2l4dGqkbAcrMVFtE=
# An upgrade is checked with the program the node already has. A first install
# has no such program: to check the signature yourself, with Python and OpenSSL
# only and before anything of ours runs, see "Checking a Release Yourself" in
# the README of the repository above.
# To take it away again: openafp uninstall --purge-data (it says where it leaves a copy)
& {
$ErrorActionPreference = "Stop"

# The same releases are on GitHub and on Gitee: some networks reach only one of
# them, or one of them only slowly. An address the person set is used alone.
$ApiUrls = @("https://api.github.com/repos/openafp-net/openafp/releases/latest", "https://gitee.com/api/v5/repos/openafp/openafp-public/releases/latest")
if ($env:OPENAFP_RELEASE_API) { $ApiUrls = @($env:OPENAFP_RELEASE_API) }
$ReleaseBases = @("https://github.com/openafp-net/openafp/releases/download", "https://gitee.com/openafp/openafp-public/releases/download")
if ($env:OPENAFP_RELEASE_BASE) { $ReleaseBases = @($env:OPENAFP_RELEASE_BASE) }
# Only HTTPS: the checksum comes from the same server as the archive. The
# refusal names the setting, never the address: an entry's download address
# carries an invite code.
foreach ($Location in @(@("OPENAFP_RELEASE_API", $ApiUrls[0]), @("OPENAFP_RELEASE_BASE", $ReleaseBases[0]))) {
    if (-not $Location[1].StartsWith("https://", [StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing a non-HTTPS download location ($($Location[0]) is not an https:// address)"
    }
}
$ConfigDir = if ($env:OPENAFP_CONFIG_DIR) { $env:OPENAFP_CONFIG_DIR } else { Join-Path $HOME ".openafp" }
$ConfigDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ConfigDir) # its bin goes on the user PATH
# Earlier versions of this installer copied the programs here and put it on the
# user PATH; those copies stayed at their version while the node was upgraded.
$OldInstallDir = if ($env:OPENAFP_INSTALL_DIR) { $env:OPENAFP_INSTALL_DIR } else { Join-Path $env:ProgramFiles "OpenAFP" }
# openafp upgrade writes the node's openafp.exe here and keeps it at the node's version.
$NodeBin = Join-Path $ConfigDir "bin"
$NodeCLI = Join-Path $NodeBin 'openafp.exe'
$Binaries = @("openafp-gateway", "openafp", "tasks-service", "openafp-agent", "openafp-handoff", "openafp-watcher", "openafp-maintenance", "openafp-launch")
$Manifest = "release-manifest.json"

# Quotes a path or argument for PowerShell copy-paste: double quotes for
# ordinary paths, single quotes when the value holds $, backtick, or ".
function Format-PSArg {
    param([string]$Value)
    if ($Value -match '[$`"]') {
        return "'" + $Value.Replace("'", "''") + "'"
    }
    return '"' + $Value + '"'
}

# Runs one program and stops the install when it exits with an error. The
# message names the step (Label) and the exit code, never the arguments: one
# of them can be a secret.
function Invoke-OpenAFP {
    param([string]$Label, [string]$Program, [string[]]$ProgramArgs)
    try {
        & $Program @ProgramArgs
    } catch [System.Management.Automation.ApplicationFailedException] {
        # The program is there but may not run: an AppLocker or Software
        # Restriction rule on the temporary directory.
        throw "openafp $Label could not be run from $(Split-Path -Parent $Program) ($($_.Exception.Message)): where a policy keeps programs from running in the temporary directory, set TEMP to a directory where they may run (`$env:TEMP = `"`$HOME\.cache`") and run the install line again in the same window"
    }
    if ($LASTEXITCODE -ne 0) {
        throw "openafp $Label failed (exit code $LASTEXITCODE)"
    }
}

# Only HTTPS, also after a redirect: a hop in the clear could replace the
# archive and its checksum list, which come from the same server. Windows
# PowerShell 5.1 follows a redirect from HTTPS to plain HTTP (measured
# 2026-12-19), so each hop is asked for on its own, and one that is not HTTPS
# is refused before it is asked for anything. The answer is saved to OutFile,
# or returned as text without one. Pace is for while there is another server to
# ask: quick gives up one that does not answer or sends less than 100 KB/s for
# 15 seconds, patient one under 10 KB/s for a minute.
function Get-OpenAFPHttps {
    param([string]$Uri, [string]$OutFile, [string]$Pace)
    $Rate, $Seconds = switch ($Pace) { 'quick' { 100000, 15 } 'patient' { 10000, 60 } default { 0, 300 } }
    $Current = [System.Uri]$Uri
    for ($Hop = 0; $Hop -le 10; $Hop++) {
        if ($Current.Scheme -ne "https") {
            throw "the server redirected the download to a location that is not HTTPS"
        }
        $Request = [System.Net.HttpWebRequest][System.Net.WebRequest]::Create($Current)
        $Request.AllowAutoRedirect = $false
        # A browser-like name: some servers refuse a request without one.
        $Request.Timeout = [Math]::Min($Seconds, 100) * 1000
        $Request.ReadWriteTimeout = $Seconds * 1000
        $Request.UserAgent = "Mozilla/5.0 (Windows NT) WindowsPowerShell/$($PSVersionTable.PSVersion.Major).$($PSVersionTable.PSVersion.Minor)"
        try {
            $Response = $Request.GetResponse()
        } catch [System.Management.Automation.MethodInvocationException] {
            # The server's own refusal (404 and the like), as Invoke-WebRequest words it.
            throw $_.Exception.InnerException
        }
        try {
            $Status = [int]$Response.StatusCode
            $Next = $Response.Headers["Location"]
            if ($Status -ge 300 -and $Status -lt 400 -and $Next) {
                $Current = New-Object System.Uri($Current, $Next)
                continue
            }
            if ($Status -lt 200 -or $Status -ge 300) {
                throw "the server answered $Status"
            }
            $Body = $Response.GetResponseStream()
            if ($OutFile) {
                $File = [System.IO.File]::Create($OutFile)
                try {
                    $Buffer = New-Object byte[] 81920
                    $Clock = [System.Diagnostics.Stopwatch]::StartNew()
                    $Arrived = 0
                    $Total = 0
                    while (($Count = $Body.Read($Buffer, 0, $Buffer.Length)) -gt 0) {
                        $File.Write($Buffer, 0, $Count)
                        $Arrived += $Count
                        $Total += $Count
                        if ($Clock.Elapsed.TotalSeconds -ge $Seconds) {
                            if ($Arrived -lt $Rate * $Seconds) { throw "the server sends too slowly" }
                            $Clock.Restart()
                            $Arrived = 0
                        }
                    }
                    if ($Response.ContentLength -ge 0 -and $Total -ne $Response.ContentLength) { throw "the download ended early" }
                } finally { $File.Dispose() }
                return
            }
            return (New-Object System.IO.StreamReader($Body, [System.Text.Encoding]::UTF8)).ReadToEnd()
        } finally {
            $Response.Close()
        }
    }
    throw "the server redirected the download more than 10 times"
}

# Downloads one file of the release to OutFile.
function Save-OpenAFPDownload {
    param([string]$Uri, [string]$OutFile, [string]$Pace)
    Get-OpenAFPHttps -Uri $Uri -OutFile $OutFile -Pace $Pace
}

# Runs Task with each address and a pace, until one works: first quickly, then
# with patience, for a connection that is slow to all of them; the last attempt
# has no pace, however slow it is. The last one's error is thrown. The notes
# name the public servers, never an address.
function Invoke-OpenAFPAny {
    param([string[]]$Addresses, [scriptblock]$Task)
    $Left = if ($Addresses.Count -eq 1) { 1 } else { $Addresses.Count * 2 }
    foreach ($Pace in 'quick', 'patient') {
        foreach ($Address in $Addresses) {
            $Left--
            if ($Left -eq 0) { return (& $Task $Address '') }
            try {
                return (& $Task $Address $Pace)
            } catch {
                Write-Host "NOTE: $(([System.Uri]$Address).Host) did not deliver it; trying the next server"
            }
        }
    }
}

# Joins the team OPENAFP_JOIN_URL named ($JoinUrl). The invitation goes to
# openafp on its standard input, never on its command line (which the process
# list shows), and a failure does not repeat it.
function Join-OpenAFPTeam {
    param([string]$Program, [string]$Node, [string]$Link)
    $Link | & $Program team join - --dir $Node
    if ($LASTEXITCODE -ne 0) {
        throw "openafp team join failed (exit code $LASTEXITCODE); the invitation is not repeated here"
    }
}

if ([System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture -ne "X64") {
    throw "Unsupported Windows architecture; releases currently provide windows-amd64 only"
}

$Version = $env:OPENAFP_VERSION
if (-not $Version) {
    try {
        $Latest = Invoke-OpenAFPAny $ApiUrls { param($Address, $Pace) Get-OpenAFPHttps -Uri $Address -Pace $Pace | ConvertFrom-Json }
    } catch {
        throw "Could not read the description of the latest release ($($_.Exception.Message))"
    }
    $Version = $Latest.tag_name
    if (-not $Version) {
        throw "Latest release response has no tag_name; set OPENAFP_VERSION explicitly"
    }
}
if ($Version -notmatch '^[A-Za-z0-9][A-Za-z0-9._+-]*$') {
    throw "Release version $Version is not a plain tag name"
}

$Platform = "windows-amd64"
$Archive = "openafp-gateway-$Platform.zip"
$TempDir = Join-Path $env:TEMP "openafp-install-$([Guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory -Force -Path $TempDir | Out-Null
$IncomingDir = $null
$VersionLock = $null
# What an entry's copy of this script sets that carries a team invitation's
# code (its download address and its join link) stays in this script: the
# programs it starts (openafp init, team join, upgrade, and the node's
# programs the upgrade starts) never get it in their environment, and the
# session gets the values back at the end.
$JoinUrl = $env:OPENAFP_JOIN_URL
$KeptReleaseBase = $env:OPENAFP_RELEASE_BASE
Remove-Item -Path Env:OPENAFP_JOIN_URL, Env:OPENAFP_RELEASE_BASE -ErrorAction SilentlyContinue

try {
    Write-Host "==> Installing OpenAFP $Version ($Platform)"
    $Sid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $Elevated = ([System.Security.Principal.WindowsPrincipal][System.Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)
    if ($Sid -like 'S-1-5-21-*-500' -and -not $Elevated) {
        Write-Warning ("This is Windows' built-in Administrator account: Windows lets only a terminal opened with " +
            "`"Run as administrator`" register the node's scheduled tasks. Without that, the node runs, but it ends " +
            "with the program that started it (an SSH session, an Agent tool). Run this installer once in a terminal " +
            "opened as administrator, or afterwards, there: & $(Format-PSArg $NodeCLI) start --dir $(Format-PSArg $ConfigDir). Later starts need no administrator.")
    }
    $ArchivePath = Join-Path $TempDir $Archive
    $ChecksumsPath = Join-Path $TempDir "SHA256SUMS"
    # A failed download names what was asked for, never the address: an
    # entry's download address carries an invite code. The archive and its
    # checksum list come from one place, the small list first: a server
    # without it costs no archive.
    Invoke-OpenAFPAny $ReleaseBases {
        param($Address, $Pace)
        try {
            Save-OpenAFPDownload -Uri "$Address/$Version/SHA256SUMS" -OutFile $ChecksumsPath -Pace $Pace
        } catch {
            throw "Could not download SHA256SUMS of release $Version ($($_.Exception.Message)): a release without this checksum list (an older one) cannot be installed by this script"
        }
        try {
            Save-OpenAFPDownload -Uri "$Address/$Version/$Archive" -OutFile $ArchivePath -Pace $Pace
        } catch {
            throw "Could not download $Archive of release $Version ($($_.Exception.Message))"
        }
    }

    $ChecksumLines = @(Get-Content $ChecksumsPath | Where-Object { $_ -match "^([a-fA-F0-9]{64})\s+\*?$([Regex]::Escape($Archive))$" })
    if ($ChecksumLines.Count -eq 0) {
        throw "SHA256SUMS has no entry for $Archive"
    }
    # A name listed twice makes the list ambiguous, whatever the archive holds.
    if ($ChecksumLines.Count -gt 1) {
        throw "SHA256SUMS lists $Archive more than once; the checksum list is ambiguous, so the archive was not checked"
    }
    $ChecksumLine = $ChecksumLines[0]
    $ExpectedHash = ([Regex]::Match($ChecksumLine, "^[a-fA-F0-9]{64}")).Value.ToLowerInvariant()
    $ActualHash = (Get-FileHash -Algorithm SHA256 -Path $ArchivePath).Hash.ToLowerInvariant()
    if ($ActualHash -ne $ExpectedHash) {
        throw "SHA-256 verification failed for $Archive"
    }

    $StageDir = Join-Path $TempDir "release"
    Expand-Archive -Path $ArchivePath -DestinationPath $StageDir -Force
    $Required = @($Binaries | ForEach-Object { "$_.exe" }) + @($Manifest)
    foreach ($Name in $Required) {
        if (-not (Test-Path -LiteralPath (Join-Path $StageDir $Name) -PathType Leaf)) {
            throw "Release archive is missing $Name"
        }
    }

    # The release's signature is checked before anything is made or changed,
    # with the program the node already has: a release asked about itself
    # proves nothing, and SHA256SUMS comes from the same place as the archive.
    # A new node, or one older than signatures (v0.97.0), has no such program;
    # the release's own then only finds out early that it is unsigned.
    foreach ($Checker in (Join-Path $ConfigDir "bin\openafp.exe"), (Join-Path $StageDir "openafp.exe")) {
        if (-not (Test-Path -LiteralPath $Checker -PathType Leaf)) { continue }
        # A program that writes to its error stream must not end this script
        # (ErrorActionPreference is Stop): only its exit code counts.
        try {
            & $Checker verify-release --help *> $null
            $Knows = $LASTEXITCODE -eq 0
        } catch {
            $Knows = $false
        }
        if (-not $Knows) { continue }
        & $Checker verify-release $StageDir --version $Version --dir $ConfigDir
        if ($LASTEXITCODE -ne 0) {
            throw "Release $Version was refused; nothing was installed or changed"
        }
        break
    }

    # A node without config.yaml is a new one: openafp init makes it, from the
    # verified release, before anything else is put in its directory (init
    # refuses a directory that holds other files). It writes config.yaml
    # itself; this script never does.
    # A first install that stopped before its end leaves install.pending in
    # the node: the run that finishes it is still the first, and turns
    # autostart on.
    $Pending = Join-Path $ConfigDir "install.pending"
    $Fresh = -not (Test-Path -LiteralPath (Join-Path $ConfigDir "config.yaml") -PathType Leaf)
    $Resumed = (-not $Fresh) -and (Test-Path -LiteralPath $Pending -PathType Leaf)
    if ($Fresh) {
        Invoke-OpenAFP "init" (Join-Path $StageDir "openafp.exe") @("init", "--dir", $ConfigDir)
        New-Item -ItemType File -Force -Path $Pending | Out-Null
    }

    # Keep the verified release (binaries and manifest) for
    # openafp upgrade --release, which checks every file against the manifest.
    # The copy is made beside it under a temporary name and swapped in once
    # complete: a reinstall of the same version that is interrupted, or runs
    # out of space, keeps the release downloaded before. One install of a
    # version works here at a time: it holds a lock file open that no other
    # process may open, which Windows lets go when the process ends, however
    # it ends; so two never clear each other's copies.
    $DownloadsDir = Join-Path $ConfigDir "downloads"
    $ReleaseDir = Join-Path $DownloadsDir $Version
    New-Item -ItemType Directory -Force -Path $DownloadsDir | Out-Null
    $VersionLockPath = Join-Path $DownloadsDir ".$Version.lock"
    try {
        $VersionLock = [System.IO.File]::Open($VersionLockPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
    } catch [System.IO.IOException] {
        throw "Another install of OpenAFP $Version runs; wait until it ends, then retry"
    }
    if ((Test-Path -LiteralPath $ReleaseDir) -and -not (Test-Path -LiteralPath (Join-Path $ReleaseDir $Manifest) -PathType Leaf)) {
        throw "$ReleaseDir exists but is not a downloaded release; move it away and retry"
    }
    # What an earlier run of this version left beside it when it was cut off
    # (no other run works here now): a copy moved aside in the middle of the
    # swap goes back first, so the release downloaded before is kept, then
    # the rest is removed.
    if (-not (Test-Path -LiteralPath $ReleaseDir)) {
        $Recover = @(Get-ChildItem -LiteralPath $DownloadsDir -Directory -Force | Where-Object { $_.Name -like ".$Version.previous-*" -and (Test-Path -LiteralPath (Join-Path $_.FullName $Manifest) -PathType Leaf) }) | Select-Object -First 1
        if ($Recover) {
            Move-Item -LiteralPath $Recover.FullName -Destination $ReleaseDir
        }
    }
    Get-ChildItem -LiteralPath $DownloadsDir -Directory -Force | Where-Object { $_.Name -like ".$Version.incoming-*" -or $_.Name -like ".$Version.previous-*" } |
        ForEach-Object { Remove-Item -LiteralPath $_.FullName -Recurse -Force }
    $RunId = [Guid]::NewGuid().ToString('N')
    $IncomingDir = Join-Path $DownloadsDir ".$Version.incoming-$RunId"
    Copy-Item -LiteralPath $StageDir -Destination $IncomingDir -Recurse
    if (-not (Test-Path -LiteralPath (Join-Path $IncomingDir $Manifest) -PathType Leaf)) {
        throw "The copy of the release in $IncomingDir is incomplete"
    }
    if (Test-Path -LiteralPath $ReleaseDir) {
        $PreviousDir = Join-Path $DownloadsDir ".$Version.previous-$RunId"
        Move-Item -LiteralPath $ReleaseDir -Destination $PreviousDir
        try {
            Move-Item -LiteralPath $IncomingDir -Destination $ReleaseDir
        } catch {
            Move-Item -LiteralPath $PreviousDir -Destination $ReleaseDir
            throw
        }
        Remove-Item -LiteralPath $PreviousDir -Recurse -Force
    } else {
        Move-Item -LiteralPath $IncomingDir -Destination $ReleaseDir
    }

    Write-Host "OpenAFP $Version downloaded and verified: $ReleaseDir"

    # An entry that served this script for a team invitation names the team to
    # join (OPENAFP_JOIN_URL). The node is not running yet or is about to be
    # restarted by the upgrade below, which is when the team's rules take
    # effect. Joining again is safe: the entry spends no use of the code for a
    # member.
    $ReleaseCLI = Join-Path $ReleaseDir "openafp.exe"
    if ($JoinUrl) {
        Join-OpenAFPTeam $ReleaseCLI $ConfigDir $JoinUrl
    }

    # Installs the release into the node (releases\<version> and bin\), starts
    # the node and waits until it is ready.
    Invoke-OpenAFP "upgrade" $ReleaseCLI @("upgrade", "--release", $ReleaseDir, "--dir", $ConfigDir)
    $VersionLock.Dispose()
    $VersionLock = $null
    Remove-Item -LiteralPath $VersionLockPath -Force -ErrorAction SilentlyContinue

    # A new node starts again when the person logs in (the Run value of the
    # person's own account, no administrator rights); an existing node keeps
    # the autostart setting its person chose. The node runs as the person's
    # own scheduled tasks (no administrator rights), except on Windows'
    # built-in Administrator account, where Windows lets only a terminal run
    # as administrator register a task: said here, before anything else.
    if ($Fresh -or $Resumed) {
        & $NodeCLI autostart on --dir $ConfigDir
        if ($LASTEXITCODE -ne 0) {
            Write-Warning "autostart could not be turned on; run: & $(Format-PSArg $NodeCLI) autostart on --dir $(Format-PSArg $ConfigDir)"
        }
        Remove-Item -LiteralPath $Pending -Force -ErrorAction SilentlyContinue
    }

    # The program files an earlier install copied: only these are named for
    # removal, one by one. The folder may hold other programs (it can be one
    # the person chose), so it is never removed, and it leaves the user PATH
    # only when copies of ours were found there. The node's own programs are none,
    # also where a junction or a short name leads to them: a file made in the
    # node's bin then shows there.
    $Probe = Join-Path $NodeBin "same-folder-$([Guid]::NewGuid().ToString('N')).tmp"
    $NodesOwn = $false
    try {
        New-Item -ItemType File -Path $Probe -ErrorAction SilentlyContinue | Out-Null
        $NodesOwn = Test-Path -LiteralPath ([IO.Path]::Combine($OldInstallDir, (Split-Path -Leaf $Probe))) -ErrorAction SilentlyContinue
    } catch { # no folder at all: OPENAFP_INSTALL_DIR with quotation marks in it, say
    } finally {
        # A virus scanner may hold a new file for a moment.
        for ($Try = 0; $Try -lt 20 -and (Test-Path -LiteralPath $Probe); $Try++) {
            if ($Try -gt 0) { Start-Sleep -Milliseconds 250 }
            Remove-Item -LiteralPath $Probe -Force -ErrorAction SilentlyContinue
        }
    }
    $OldCopies = @($Binaries | ForEach-Object { try { [IO.Path]::Combine($OldInstallDir, "$_.exe") } catch { } } | Where-Object { -not $NodesOwn -and (Test-Path -LiteralPath $_ -PathType Leaf -ErrorAction SilentlyContinue) } |
        Where-Object { (Convert-Path -LiteralPath $_) -ne (Join-Path $NodeBin (Split-Path -Leaf $_)) })
    # The user PATH as written: [Environment]::GetEnvironmentVariable expands
    # %VARIABLES% and SetEnvironmentVariable writes REG_SZ, which froze every
    # such entry at its value of the day. The value is read
    # unexpanded and written back with its own type.
    $EnvKey = Get-Item -LiteralPath 'HKCU:\Environment'
    $UserPath = $EnvKey.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
    $PathKind = if ($EnvKey.GetValueNames() -contains 'Path') { $EnvKey.GetValueKind('Path') } else { [Microsoft.Win32.RegistryValueKind]::ExpandString }
    $Entries = @(if ($UserPath) { $UserPath -split ';' | Where-Object { $_ -ne "" } })
    # The folder of an entry, or as it is written where it is none: a separator at its
    # end or %VARIABLES% in it make no other folder.
    function Get-PathFolder([string]$Entry) {
        $Folder = [Environment]::ExpandEnvironmentVariables($Entry).Trim()
        try { if ([IO.Path]::IsPathRooted($Folder)) { $Folder = [IO.Path]::GetFullPath($Folder) } } catch { }
        return $Folder.TrimEnd('\', '/')
    }
    $OldFolder = Get-PathFolder $OldInstallDir
    $BinOnPath = { @($Entries | Where-Object { (Get-PathFolder $_) -eq (Get-PathFolder $NodeBin) }).Count -gt 0 }
    if ($env:OPENAFP_SKIP_PATH -ne "1") {
        $Kept = $Entries
        if ($OldCopies.Count -gt 0) {
            $Kept = @($Entries | Where-Object { (Get-PathFolder $_) -ne $OldFolder })
            if ($Kept.Count -ne $Entries.Count) {
                Write-Host "==> Removed $OldInstallDir (copies from an earlier install) from the user PATH"
            }
        }
        $AddBin = -not (& $BinOnPath)
        if ($AddBin) {
            $Kept += $NodeBin
            Write-Host "==> Added $NodeBin to the user PATH; restart the shell to use it"
        }
        if ($Kept.Count -ne $Entries.Count -or $AddBin) {
            Set-ItemProperty -LiteralPath 'HKCU:\Environment' -Name 'Path' -Value ($Kept -join ';') -Type $PathKind
            # Tell the running programs (Explorer) that the environment changed, as
            # SetEnvironmentVariable does for every user variable it writes.
            [Environment]::SetEnvironmentVariable("OPENAFP_PATH_CHANGED", $null, "User")
        }
        $Entries = $Kept
    }
    $CLINote = if (& $BinOnPath) { "on the user PATH" } else { "not on the user PATH (OPENAFP_SKIP_PATH=1): call it by this full path" }

    Write-Host ""
    Write-Host "==> Node status"
    & $NodeCLI status --dir $ConfigDir
    Write-Host ""
    Write-Host "OpenAFP $Version is installed."
    Write-Host "  CLI:     $NodeCLI ($CLINote)"
    Write-Host "  Node:    $ConfigDir"
    if ($OldCopies.Count -gt 0) {
        Write-Host "  Old copies from an earlier install stay at their version and are not used by the node; remove them (as administrator for Program Files):"
        foreach ($Copy in $OldCopies) {
            Write-Host "    Remove-Item -LiteralPath '$($Copy.Replace("'", "''"))'"
        }
    }
    # The skill is there only where the release carries it (OPENAFP_VERSION
    # can name an earlier one) and the upgrade could copy it (that only warns).
    $Skill = Join-Path $ConfigDir 'skills\openafp\SKILL.md'
    if (Test-Path -LiteralPath $Skill -PathType Leaf) {
        Write-Host ""
        Write-Host "==> Next step: paste this line to your Agent"
        Write-Host ""
        Write-Host "    Connect yourself to OpenAFP by following $Skill"
        Write-Host ""
        Write-Host "  It checks the node, registers the MCP server that ``openafp mcp-config`` prints, and can set up a doorbell that wakes it when a message arrives. An Agent that uses Agent Skills can add that folder to its skills."
    }
} finally {
    if ($null -ne $JoinUrl) { $env:OPENAFP_JOIN_URL = $JoinUrl }
    if ($null -ne $KeptReleaseBase) { $env:OPENAFP_RELEASE_BASE = $KeptReleaseBase }
    Remove-Item -LiteralPath $TempDir -Recurse -Force -ErrorAction SilentlyContinue
    if ($IncomingDir) {
        Remove-Item -LiteralPath $IncomingDir -Recurse -Force -ErrorAction SilentlyContinue
    }
    if ($VersionLock) {
        $VersionLock.Dispose()
        Remove-Item -LiteralPath $VersionLockPath -Force -ErrorAction SilentlyContinue
    }
}
}
