param(
  [Parameter(Position=0)][string]$Action = "status",
  [string]$Kind = "visual",
  [string]$Holder = $env:MCGATE_HOLDER,
  [int]$Timeout = 1800,
  [int]$Hold = 30,
  [switch]$Force,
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
  $o = @{ holder = ""; kind = ""; pid = ""; start = ""; deadline = ""; rundir = "" }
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

function Get-RemainingSecs($owner) {
  if (-not $owner.deadline) { return -1 }
  try {
    $d = [datetime]::Parse($owner.deadline, $null, [System.Globalization.DateTimeStyles]::RoundtripKind)
    return [int]($d.ToUniversalTime() - [datetime]::UtcNow).TotalSeconds
  } catch { return -1 }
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

function Remove-Slot([string]$dir) {
  try { Remove-Item -Path $dir -Recurse -Force -ErrorAction Stop } catch { }
}

# Free up slots whose deadline has passed (holder crashed or forgot to release).
function Clear-Expired([string[]]$slots) {
  foreach ($s in $slots) {
    $dir = Join-Path $root $s
    if (-not (Test-Path $dir)) { continue }
    $o = Read-Owner $dir
    $left = Get-RemainingSecs $o
    if ($left -lt 0) {
      Write-Output ("STALE  slot=" + $s + " holder=" + $o.holder + " (no deadline, reclaimed)")
      Remove-Slot $dir
    } elseif ($left -le 0) {
      Write-Output ("STALE  slot=" + $s + " holder=" + $o.holder + " (deadline passed, reclaimed)")
      Remove-Slot $dir
    } elseif ($IdleMin -gt 0) {
      # 2026-12-06: a slot nobody is driving (no aiscaffold request) must not block others.
      $idle = Get-IdleSecs $o $true
      if ($idle -ge 0 -and $idle -ge ($IdleMin * 60)) {
        Write-Output ("IDLE   slot=" + $s + " holder=" + $o.holder + " (no aiscaffold request for " + [int]($idle / 60) + "m" + [int]($idle % 60) + "s, reclaimed; its client may still be running -- check 'mc clients running')")
        Remove-Slot $dir
      }
    }
  }
}

function Get-McClientCount {
  $p = Get-CimInstance Win32_Process -Filter "Name='java.exe' or Name='javaw.exe'" -ErrorAction SilentlyContinue
  $n = 0
  foreach ($x in $p) {
    if ($x.CommandLine -and ($x.CommandLine -match 'net\.minecraft\.client\.main\.Main' -or $x.CommandLine -match 'fml\.modFolders')) { $n++ }
  }
  return $n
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
      Write-Output ("  [" + $s + "] BUSY   holder=" + $o.holder + "  pid=" + $o.pid + "  remaining=" + $left + "s" + $idleTxt)
    } else {
      Write-Output ("  [" + $s + "] free")
    }
  }
  Write-Output ("mc clients running: " + (Get-McClientCount))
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
    $n = 0
    foreach ($s in $slots) {
      $dir = Join-Path $root $s
      if (-not (Test-Path $dir)) { continue }
      $o = Read-Owner $dir
      if ($Force -or $o.holder -eq $Holder) {
        Remove-Slot $dir
        Write-Output ("RELEASED slot=" + $s + " holder=" + $o.holder)
        $n++
      }
    }
    if ($n -eq 0) { Write-Output ("nothing released (holder='" + $Holder + "' holds no slot of kind " + $Kind + ")") }
    exit 0
  }
  "acquire" {
    if (-not $Holder) { Write-Output "ERROR: --holder <name> required (put your task name here so others can see who holds it)"; exit 1 }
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
          $body = @(
            ("holder=" + $Holder),
            ("kind=" + $Kind),
            ("pid=" + $PID),
            ("start=" + $started.ToString("o")),
            ("deadline=" + $deadline.ToString("o")),
            ("rundir=" + $RunDir)
          ) -join "`n"
          Set-Content -Path (Join-Path $dir "owner.txt") -Value $body -Encoding UTF8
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
        $body = @(
          ("holder=" + $o.holder), ("kind=" + $o.kind), ("pid=" + $o.pid),
          ("start=" + $o.start), ("deadline=" + $o.deadline), ("rundir=" + $o.rundir)
        ) -join "`n"
        Set-Content -Path (Join-Path $dir "owner.txt") -Value $body -Encoding UTF8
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
    Write-Output "  mcgate status  [--kind visual|headless] [--visual-slots N] [--headless-slots N]"
    Write-Output "  mcgate acquire --holder <name> [--kind visual|headless] [--hold <minutes>] [--timeout <seconds>] [--run-dir <client run dir>]"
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
    exit 0
  }
}
