param(
  [Parameter(Position=0)][string]$Action = "status",
  [string]$Kind = "visual",
  [string]$Holder = $env:MCGATE_HOLDER,
  [int]$Timeout = 1800,
  [int]$Hold = 30,
  [switch]$Force,
  [Alias("no-kill")][switch]$NoKill,
  [Alias("no-idle-check")][switch]$NoIdleCheck,
  [Alias("client-pid")][int]$ClientPid = 0,
  [Alias("idle-min")][int]$IdleMin = 4,
  [Alias("boot-grace-min")][int]$BootGraceMin = 10,
  [Alias("run-dir")][string]$RunDir = "",
  [Alias("visual-slots")][int]$VisualSlots = 1,
  [Alias("headless-slots")][int]$HeadlessSlots = 2
)
$ErrorActionPreference = "Stop"
# 根目录选法：MCGATE_ROOT 优先；没有则沿用旧版写死的那个根（本机已有活槽时不丢现场）；
# 两者都没就落在当前用户的 %LOCALAPPDATA%\mc-dev-gate，这样别人 clone 下来也能直接用。
$root = $env:MCGATE_ROOT
$legacyRoot = "C:\Users\Administrator\.mc-dev-gate"
if (-not $root -and (Test-Path -LiteralPath $legacyRoot)) { $root = $legacyRoot }
if (-not $root) {
  $base = $env:LOCALAPPDATA
  if (-not $base) { $base = Join-Path $env:USERPROFILE 'AppData\Local' }
  $root = Join-Path $base 'mc-dev-gate'
}
if (-not (Test-Path $root)) { New-Item -ItemType Directory -Path $root -Force | Out-Null }

function Get-SlotNames([string]$k) {
  $n = 0
  if ($k -eq "headless") { $n = $HeadlessSlots }
  # 2026-12-05：visual 从 2 槽改成 1 槽（主人拍板）。两个客户端同开时工作集合计 5.3GB、
  # 整机可用只剩 1.1GB，排在后面的工人被饿死。第二个要窗口的请求现在直接排队。
  # 槽数用 --visual-slots / --headless-slots 调，默认值保持 1 / 2 不变。
  elseif ($k -eq "visual") { $n = $VisualSlots }
  else {
    Write-Output "ERROR: unknown kind '$k' (use visual|headless)"
    exit 1
  }
  if ($n -lt 1) { $n = 1 }
  $names = @()
  for ($i = 1; $i -le $n; $i++) { $names += ($k + "-" + $i) }
  return $names
}

function Read-Owner([string]$dir) {
  $f = Join-Path $dir "owner.txt"
  # clientpid = the java process that actually owns the window (empty in slots written
  # before 2026-12-06: those only knew the pid of the PowerShell that ran acquire).
  $o = @{ holder = ""; kind = ""; pid = ""; start = ""; deadline = ""; rundir = ""; clientpid = ""; idlecheck = "" }
  if (Test-Path $f) {
    foreach ($line in (Get-Content $f -Encoding UTF8)) {
      $i = $line.IndexOf("=")
      if ($i -gt 0) {
        # `cmd //c "... --run-dir \"C:/x\""` hands us the quotes as part of the value; a
        # quoted rundir later makes Join-Path fail ("drive 'C' does not exist").
        $v = $line.Substring($i + 1).Trim()
        if ($v.Length -ge 2 -and $v.StartsWith('"') -and $v.EndsWith('"')) { $v = $v.Substring(1, $v.Length - 2) }
        $o[$line.Substring(0, $i)] = $v
      }
    }
  }
  return $o
}

# Rewrite a slot's owner.txt from a hashtable. Every field the caller did not touch is
# written back verbatim, so `renew` / `attach` never drop rundir or clientpid.
function Write-Owner([string]$dir, [hashtable]$owner) {
  $known = @("holder", "kind", "pid", "start", "deadline", "rundir", "clientpid", "idlecheck")
  $out = @()
  foreach ($k in $known) { $out += ([string]$k + "=" + [string]$owner[$k]) }
  foreach ($k in $owner.Keys) { if ($known -notcontains $k) { $out += ([string]$k + "=" + [string]$owner[$k]) } }
  Set-Content -Path (Join-Path $dir "owner.txt") -Value ($out -join "`n") -Encoding UTF8
}

function Get-Deadline($owner) {
  if (-not $owner.deadline) { return $null }
  try {
    return [datetime]::Parse($owner.deadline, $null, [System.Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime()
  } catch { return $null }
}

function Get-RemainingSecs($owner) {
  $d = Get-Deadline $owner
  # -1 keeps the old "no deadline recorded" display; a *passed* deadline is told apart by
  # Get-Deadline in Clear-Expired (it used to be swallowed by this -1 and silently dropped).
  if ($null -eq $d) { return -1 }
  return [int]($d - [datetime]::UtcNow).TotalSeconds
}

# How long has this slot gone without an aiscaffold API request?
# -1 = cannot tell (no --run-dir recorded, or the client never wrote a stamp).
function Get-IdleSecs($owner, [bool]$Quiet = $false) {
  if (-not $owner.rundir) { return -1 }
  # Never let a bad --run-dir (stray quote, typo, dead drive) kill `status`:
  # one unreadable slot must not take down the whole gate report.
  $stamp = $null
  try {
    foreach ($c in @((Join-Path $owner.rundir "aiscaffold-activity.txt"),
                     (Join-Path $owner.rundir "run\aiscaffold-activity.txt"))) {
      if (Test-Path $c) { $stamp = $c; break }
    }
  } catch {
    if (-not $Quiet) { Write-Host ("WARN   unreadable rundir='" + $owner.rundir + "': " + $_.Exception.Message + " -- not idle-reclaiming this slot") }
    return -1
  }
  $sinceStart = 0.0
  if ($owner.start) {
    try {
      $st = [datetime]::Parse($owner.start, $null, [System.Globalization.DateTimeStyles]::RoundtripKind)
      $sinceStart = ([datetime]::UtcNow - $st.ToUniversalTime()).TotalSeconds
    } catch { }
  }
  if (-not $stamp) {
    # No stamp yet: the client is probably still building/booting (a cold ./gradlew runClient
    # can take longer than the idle line). Reclaiming it here would let the next holder start a
    # second client -- the exact thing this gate exists to prevent. 2026-12-06: idle went 8 -> 4
    # minutes, so booting gets its own, longer grace instead of sharing the idle line.
    if ($sinceStart -gt 0 -and ($sinceStart / 60) -lt $BootGraceMin) { return -1 }
    if ($sinceStart -gt 0) { return [int]$sinceStart }
    return -1
  }
  $age = -1.0
  try {
    if (-not (Test-Path $stamp)) { return -1 }
    $raw = (Get-Content $stamp -Raw -ErrorAction Stop).Trim()
    $ms = 0L
    if ([long]::TryParse($raw, [ref]$ms) -and $ms -gt 0) {
      # DateTime.UnixEpoch is .NET Core only; Windows PowerShell 5.1 runs on .NET Framework
      $epoch = [datetime]::SpecifyKind([datetime]"1970-01-01T00:00:00", [System.DateTimeKind]::Utc)
      $age = ([datetime]::UtcNow - $epoch.AddMilliseconds([double]$ms)).TotalSeconds
    }
  } catch { }
  if ($age -lt 0) {
    try { $age = ([datetime]::UtcNow - (Get-Item $stamp).LastWriteTimeUtc).TotalSeconds } catch { return -1 }
  }
  # a stamp older than this acquisition belongs to a previous run
  if ($sinceStart -gt 0 -and $sinceStart -lt $age) { $age = $sinceStart }
  if ($age -lt 0) { return 0 }
  return [int]$age
}

# ---- path / process helpers ------------------------------------------------

# Windows path compare: slash -> backslash, drop a trailing backslash, then -ieq.
# Deliberately NOT a [/\\] character class in a regex: this file is read by Windows
# PowerShell, and `-match '[/\\]'` is easy to get wrong there. Plain string work only.
function ConvertTo-GatePath([string]$p) {
  if ($null -eq $p) { return "" }
  $v = ([string]$p).Trim()
  if ($v.Length -ge 2 -and $v.StartsWith('"') -and $v.EndsWith('"')) { $v = $v.Substring(1, $v.Length - 2) }
  $v = $v -replace '/', '\'
  while ($v.Length -gt 2 -and $v.EndsWith('\')) { $v = $v.Substring(0, $v.Length - 1) }
  return $v
}

function Test-ProcessAlive([int]$ProcId) {
  if ($ProcId -le 0) { return $false }
  try { $null = Get-Process -Id $ProcId -ErrorAction Stop; return $true } catch { return $false }
}

# Read one `--name value` / `--name=value` argument (optionally quoted) out of a command line.
function Get-CmdValue([string]$cmd, [string]$name) {
  if (-not $cmd) { return "" }
  $m = [regex]::Match($cmd, ('--' + $name + '(?:=|\s+)(?:"([^"]*)"|([^\s"]+))'))
  if (-not $m.Success) { return "" }
  if ($m.Groups[1].Success) { return $m.Groups[1].Value }
  return $m.Groups[2].Value
}

$script:ProcCache = $null

function Get-JavaProcs {
  if ($null -ne $script:ProcCache) { return $script:ProcCache }
  $list = @()
  $procs = Get-CimInstance Win32_Process -Filter "Name='java.exe' or Name='javaw.exe'" -ErrorAction SilentlyContinue
  foreach ($x in $procs) {
    if (-not $x.CommandLine) { continue }
    $cl = [string]$x.CommandLine
    $list += [pscustomobject]@{
      Pid = [int]$x.ProcessId
      Name = [string]$x.Name
      CommandLine = $cl
      GameDir = (Get-CmdValue $cl "gameDir")
    }
  }
  $script:ProcCache = $list
  return $list
}

function Get-ClientProcs {
  $hits = @()
  foreach ($p in @(Get-JavaProcs)) {
    if ($p.CommandLine -match 'net\.minecraft\.client\.main\.Main') { $hits += $p }
  }
  return $hits
}

# Which live client belongs to this slot? The recorded clientpid wins; otherwise look for a
# java process whose --gameDir is the slot's rundir. Empty array = "cannot tell / none".
function Get-SlotClients($owner) {
  $cp = 0
  if ($owner.clientpid) { [void][int]::TryParse([string]$owner.clientpid, [ref]$cp) }
  if ($cp -gt 0 -and (Test-ProcessAlive $cp)) { return @($cp) }
  $want = ConvertTo-GatePath ([string]$owner.rundir)
  if (-not $want) { return @() }
  $hits = @()
  foreach ($p in @(Get-ClientProcs)) {
    if ((ConvertTo-GatePath $p.GameDir) -ieq $want) { $hits += $p.Pid }
  }
  return $hits
}

function Get-SlotClientText($owner) {
  $cp = 0
  if ($owner.clientpid) { [void][int]::TryParse([string]$owner.clientpid, [ref]$cp) }
  if ($cp -gt 0) {
    if (Test-ProcessAlive $cp) { return ("client=" + $cp + " (alive)") }
    return ("client=" + $cp + " (dead)")
  }
  $found = @(Get-SlotClients $owner)
  if ($found.Count -eq 1) { return ("client=" + $found[0] + " (alive)") }
  return "client=not-recorded"
}

# Kill the slot's clients and wait (max 10s) until they are really gone.
# Returns the pids that are still alive.
function Stop-SlotClients([int[]]$pids) {
  foreach ($p in $pids) {
    try { Stop-Process -Id $p -Force -ErrorAction Stop } catch { }
  }
  $script:ProcCache = $null
  $deadline = [datetime]::UtcNow.AddSeconds(10)
  while ([datetime]::UtcNow -lt $deadline) {
    $alive = @()
    foreach ($p in $pids) { if (Test-ProcessAlive $p) { $alive += $p } }
    if ($alive.Count -eq 0) { return @() }
    Start-Sleep -Milliseconds 200
  }
  $alive = @()
  foreach ($p in $pids) { if (Test-ProcessAlive $p) { $alive += $p } }
  return $alive
}

function Remove-Slot([string]$dir) {
  try { Remove-Item -Path $dir -Recurse -Force -ErrorAction Stop } catch { }
}

# Free up slots whose deadline has passed (holder crashed or forgot to release).
# 2026-12-06: a reclaimed slot used to keep its client alive; the next holder then saw
# "[visual-1] free" and started a second window. Now the client is killed first and the
# slot is only dropped once the process is gone (--no-kill keeps both).
function Clear-Expired([string[]]$slots) {
  foreach ($s in $slots) {
    $dir = Join-Path $root $s
    if (-not (Test-Path $dir)) { continue }
    $o = Read-Owner $dir
    $dl = Get-Deadline $o
    $left = Get-RemainingSecs $o
    $reclaimTxt = ""
    if ($null -eq $dl) {
      Write-Output ("STALE  slot=" + $s + " holder=" + $o.holder + " (no deadline, reclaimed)")
      Remove-Slot $dir
      continue
    } elseif ($left -le 0) {
      $reclaimTxt = "STALE  slot=" + $s + " holder=" + $o.holder + " (deadline passed, reclaimed)"
    } elseif ($IdleMin -gt 0) {
      # 2026-12-06: a slot nobody is driving (no aiscaffold request) must not block others.
      $idle = Get-IdleSecs $o $true
      if ($idle -ge 0 -and $idle -ge ($IdleMin * 60)) {
        $reclaimTxt = "IDLE   slot=" + $s + " holder=" + $o.holder + " (no aiscaffold request for " + [int]($idle / 60) + "m" + [int]($idle % 60) + "s, reclaimed; its client may still be running -- check 'mc clients running')"
      }
    }
    if (-not $reclaimTxt) { continue }
    $clients = @(Get-SlotClients $o)
    if ($clients.Count -eq 0) {
      # No client we can prove belongs to this slot: the old, quiet reclaim.
      Write-Output $reclaimTxt
      Remove-Slot $dir
      continue
    }
    $pidTxt = ($clients -join ",")
    if ($NoKill) {
      Write-Output ("KEPT slot=" + $s + " holder=" + $o.holder + " client=" + $pidTxt + " still alive; not reclaimed (--no-kill)")
      continue
    }
    $still = @(Stop-SlotClients $clients)
    if ($still.Count -gt 0) {
      Write-Output ("ERROR slot=" + $s + " client " + ($still -join ",") + " still alive; slot kept")
      continue
    }
    Write-Output ("KILLED slot=" + $s + " holder=" + $o.holder + " client=" + $pidTxt)
    Remove-Slot $dir
  }
}

function Get-McProcessCounts {
  $clients = 0
  $tests = 0
  foreach ($p in @(Get-JavaProcs)) {
    if ($p.CommandLine -match 'net\.minecraft\.client\.main\.Main') { $clients++ }
    elseif ($p.CommandLine -match 'fml\.modFolders') { $tests++ }
  }
  return [pscustomobject]@{ Clients = $clients; Tests = $tests }
}

function Show-Status([string[]]$slots, [string]$k) {
  Write-Output ("gate root : " + $root)
  Write-Output ("kind      : " + $k)
  foreach ($s in $slots) {
    $dir = Join-Path $root $s
    if (Test-Path $dir) {
      $o = Read-Owner $dir
      $left = Get-RemainingSecs $o
      $idleTxt = ""
      $idle = Get-IdleSecs $o
      if ($IdleMin -gt 0 -and $idle -ge 0) { $idleTxt = "  idle=" + [int]$idle + "s (reclaim at " + ($IdleMin * 60) + "s)" }
      Write-Output ("  [" + $s + "] BUSY   holder=" + $o.holder + "  pid=" + $o.pid + "  remaining=" + $left + "s" + $idleTxt + "  " + (Get-SlotClientText $o))
    } else {
      Write-Output ("  [" + $s + "] free")
    }
  }
  $cnt = Get-McProcessCounts
  Write-Output ("mc clients running: " + $cnt.Clients)
  Write-Output ("mc test JVMs running: " + $cnt.Tests)
  try {
    $os = Get-CimInstance Win32_OperatingSystem
    Write-Output ("ram total=" + [math]::Round($os.TotalVisibleMemorySize / 1MB, 1) + "GB free=" + [math]::Round($os.FreePhysicalMemory / 1MB, 1) + "GB")
  } catch { }
}

$slots = Get-SlotNames $Kind

switch ($Action.ToLower()) {
  "status" {
    Clear-Expired $slots
    Show-Status $slots $Kind
    exit 0
  }
  "release" {
    if (-not $Holder) {
      if ($Force) { $Holder = "" } else { Write-Output "ERROR: --holder <name> required (or --force to release everything)"; exit 1 }
    }
    $targets = @()
    foreach ($s in $slots) {
      $dir = Join-Path $root $s
      if (-not (Test-Path $dir)) { continue }
      $o = Read-Owner $dir
      if ($Force -or $o.holder -eq $Holder) { $targets += [pscustomobject]@{ Slot = $s; Dir = $dir; Owner = $o } }
    }
    # Releasing a slot while its window is still open is exactly how the machine ended up
    # with two clients: the next holder sees a free slot. Refuse unless --force.
    if (-not $Force) {
      foreach ($t in $targets) {
        $cl = @(Get-SlotClients $t.Owner)
        if ($cl.Count -gt 0) {
          Write-Output ("ERROR: holder " + $Holder + " still has a live client pid " + ($cl -join ",") + "; run 'mcadb stop' first, or pass --force")
          exit 1
        }
      }
    }
    $n = 0
    foreach ($t in $targets) {
      $cl = @(Get-SlotClients $t.Owner)
      Remove-Slot $t.Dir
      if ($cl.Count -gt 0) {
        Write-Output ("WARNING: released slot " + $t.Slot + " holder=" + $t.Owner.holder + " while client " + ($cl -join ",") + " is still running")
      } else {
        Write-Output ("RELEASED slot=" + $t.Slot + " holder=" + $t.Owner.holder)
      }
      $n++
    }
    if ($n -eq 0) { Write-Output ("nothing released (holder='" + $Holder + "' holds no slot of kind " + $Kind + ")") }
    exit 0
  }
  "attach" {
    # Record which java process is really behind this slot (the client's pid, not the
    # pid of the shell that ran acquire).
    if (-not $Holder) { Write-Output "ERROR: --holder <name> required"; exit 1 }
    $target = $null
    $targetDir = $null
    $targetSlot = $null
    foreach ($s in $slots) {
      $dir = Join-Path $root $s
      if (-not (Test-Path $dir)) { continue }
      $o = Read-Owner $dir
      if ($o.holder -eq $Holder) { $target = $o; $targetDir = $dir; $targetSlot = $s; break }
    }
    if (-not $target) { Write-Output ("ERROR: no slot held by " + $Holder); exit 1 }
    $cp = $ClientPid
    if ($cp -gt 0) {
      if (-not (Test-ProcessAlive $cp)) { Write-Output ("ERROR: client pid " + $cp + " is not running"); exit 1 }
    } else {
      $found = @(Get-SlotClients $target)
      if ($found.Count -eq 0) {
        Write-Output ("ERROR: no live client found for rundir " + $target.rundir)
        exit 2
      }
      if ($found.Count -gt 1) {
        Write-Output ("ERROR: " + $found.Count + " live clients found for rundir " + $target.rundir + ": pid " + ($found -join ", "))
        exit 2
      }
      $cp = [int]$found[0]
    }
    $target.clientpid = [string]$cp
    Write-Owner $targetDir $target
    Write-Output ("ATTACHED slot=" + $targetSlot + " holder=" + $Holder + " client=" + $cp)
    exit 0
  }
  "verify" {
    # Read-only: does this holder own the slot right now? (mcadb --no-gate asks this.)
    if (-not $Holder) { Write-Output "ERROR: --holder <name> required"; exit 1 }
    foreach ($s in $slots) {
      $dir = Join-Path $root $s
      if (-not (Test-Path $dir)) { continue }
      $o = Read-Owner $dir
      if ($o.holder -eq $Holder) { Write-Output ("OK slot=" + $s + " holder=" + $Holder); exit 0 }
    }
    Write-Output ("NO slot=" + $Kind + " holder=" + $Holder)
    exit 1
  }
  "acquire" {
    if (-not $Holder) { Write-Output "ERROR: --holder <name> required (put your task name here so others can see who holds it)"; exit 1 }
    # A visual slot without a run dir can never be idle-reclaimed (no stamp to look at),
    # and it can never find its client again -- that is how stale windows piled up.
    if ($Kind -eq "visual" -and -not $RunDir -and -not $NoIdleCheck) {
      Write-Output "ERROR: visual slots require --run-dir <worktree>/run (idle reclaim would be impossible); pass --no-idle-check to override"
      exit 1
    }
    if ($Kind -eq "visual" -and -not $RunDir) {
      Write-Output "WARNING: slot created without idle reclaim (--no-idle-check); only --hold/deadline will free it"
    }
    if ($Hold -lt 1) { $Hold = 1 }
    if ($Hold -gt 180) { $Hold = 180 }
    $deadline = [datetime]::UtcNow.AddMinutes($Hold)
    $started = [datetime]::UtcNow
    $announced = $false
    while ($true) {
      Clear-Expired $slots
      foreach ($s in $slots) {
        $dir = Join-Path $root $s
        try {
          New-Item -ItemType Directory -Path $dir -ErrorAction Stop | Out-Null
          $body = @{
            holder = $Holder
            kind = $Kind
            pid = [string]$PID
            start = $started.ToString("o")
            deadline = $deadline.ToString("o")
            rundir = $RunDir
            clientpid = ""
            idlecheck = "1"
          }
          if ($NoIdleCheck) { $body.idlecheck = "0" }
          Write-Owner $dir $body
          Write-Output ("ACQUIRED slot=" + $s + " holder=" + $Holder + " hold=" + $Hold + "min deadline=" + $deadline.ToString("o"))
          exit 0
        } catch {
          # someone else got this slot first
        }
      }
      $busy = @()
      foreach ($s in $slots) {
        $dir = Join-Path $root $s
        if (Test-Path $dir) {
          $o = Read-Owner $dir
          $busy += ($o.holder + "(=" + (Get-RemainingSecs $o) + "s)")
        }
      }
      if (-not $announced) {
        Write-Output ("WAITING holder=" + $Holder + " occupied: " + ($busy -join ", ") + " -- another Minecraft instance is running, do NOT start yours yet")
        $announced = $true
      }
      $waited = ([datetime]::UtcNow - $started).TotalSeconds
      if ($waited -ge $Timeout) {
        Write-Output ("TIMEOUT after " + [int]$waited + "s holder=" + $Holder + " occupied: " + ($busy -join ", "))
        exit 2
      }
      Start-Sleep -Seconds 10
    }
  }
  "renew" {
    if (-not $Holder) { Write-Output "ERROR: --holder <name> required"; exit 1 }
    $deadline = [datetime]::UtcNow.AddMinutes($Hold)
    $n = 0
    foreach ($s in $slots) {
      $dir = Join-Path $root $s
      if (-not (Test-Path $dir)) { continue }
      $o = Read-Owner $dir
      if ($o.holder -eq $Holder) {
        $o.deadline = $deadline.ToString("o")
        Write-Owner $dir $o
        Write-Output ("RENEWED slot=" + $s + " deadline=" + $o.deadline)
        $n++
      }
    }
    if ($n -eq 0) { Write-Output ("nothing renewed (holder='" + $Holder + "')"); exit 1 }
    exit 0
  }
  default {
    Write-Output "mcgate: machine-wide Minecraft instance gate"
    Write-Output ""
    Write-Output "  mcgate status  [--kind visual|headless] [--visual-slots N] [--headless-slots N] [--no-kill]"
    Write-Output "  mcgate acquire --holder <name> [--kind visual|headless] [--hold <minutes>] [--timeout <seconds>] [--run-dir <client run dir>] [--no-idle-check]"
    Write-Output "  mcgate attach  --holder <name> [--client-pid <pid>] [--kind visual]"
    Write-Output "  mcgate verify  --holder <name> [--kind visual]"
    Write-Output "  mcgate renew   --holder <name> [--hold <minutes>]"
    Write-Output "  mcgate release --holder <name> [--kind ...] [--force]"
    Write-Output ""
    Write-Output "  gate root : %MCGATE_ROOT% if set; else %LOCALAPPDATA%\mc-dev-gate"
    Write-Output "              (on a machine that already has <user home>\.mc-dev-gate, that old root is kept"
    Write-Output "               so slots acquired before this change are not lost). All slots live under the root."
    Write-Output ""
    Write-Output "  visual   = 1 slot (--visual-slots N)  : ./gradlew runClient (opens a window, ~2.5GB; 同时只允许一个客户端，第二个请求自动排队)"
    Write-Output "  headless = 2 slots (--headless-slots N): ./gradlew runData | runGameTestServer (no window, ~1.5GB)"
    Write-Output ""
    Write-Output "  --visual-slots N   : number of visual slots (default 1). Each slot is one window."
    Write-Output "  --headless-slots N : number of headless slots (default 2)."
    Write-Output "  --idle-min N : reclaim a slot whose client has made no aiscaffold request for N minutes"
    Write-Output "                 (default 4, 0 = off). Needs --run-dir so the stamp file can be found."
    Write-Output "  --boot-grace-min N : a slot whose client has never written a stamp keeps the slot for N"
    Write-Output "                 minutes before --idle-min applies (default 10; covers a cold build + boot)."
    Write-Output "  --run-dir D  : the client run dir holding aiscaffold-activity.txt (usually <worktree>\run)"
    Write-Output "                 Required for visual slots: without it the gate can neither see the client"
    Write-Output "                 going idle nor find the window again."
    Write-Output "  --no-idle-check : create a visual slot without a run dir anyway (no idle reclaim)."
    Write-Output "  --no-kill   : on reclaim keep the slot and the client (prints KEPT) instead of killing it."
    Write-Output "  --force     : release even though the slot's client is still running (slot only, no kill)."
    Write-Output ""
    Write-Output "  Reclaiming an expired/idle slot now kills the client that belongs to it first"
    Write-Output "  (KILLED slot=... client=...) so the next holder never starts a second window."
    Write-Output "  'attach --client-pid P' records the real client pid in owner.txt; 'verify --holder H'"
    Write-Output "  tells you whether H still owns the slot (exit 0 = yes, 1 = no)."
    exit 0
  }
}
