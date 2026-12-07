param()
# mcgate-selftest.ps1 -- mcgate (machine-level window lock) self-test.
# Runs against a throwaway fake gate root only; it never touches the real %LOCALAPPDATA%\mc-dev-gate.
# Usage:   powershell -NoProfile -ExecutionPolicy Bypass -File bin/mcgate-selftest.ps1
# Exit 0 = all assertions passed; 1 = at least one assertion failed (log prints expect vs actual).

$ErrorActionPreference = "Stop"

$script:Gate = Join-Path $PSScriptRoot "mcgate.cmd"
$script:Base = Join-Path ([IO.Path]::GetTempPath()) ("mcgate-selftest-" + [guid]::NewGuid().ToString("N").Substring(0, 8))
$script:Checks = 0
$script:BadChecks = 0
$script:GChecks = 0
$script:GBad = 0
$script:BadGroups = 0
$script:Groups = 0

function Invoke-Gate {
  param([string[]]$GateArgs)
  $out = @()
  $code = 0
  $pref = $ErrorActionPreference
  $ErrorActionPreference = "Continue"
  try {
    $out = & $script:Gate @GateArgs 2>&1
    $code = $LASTEXITCODE
  } catch {
    $out = @("EXCEPTION: " + $_.Exception.Message)
    $code = -1
  } finally {
    $ErrorActionPreference = $pref
  }
  if ($null -eq $code) { $code = 0 }
  $lines = @()
  foreach ($o in @($out)) { if ($null -ne $o) { $lines += [string]$o } }
  return [pscustomobject]@{ Code = $code; Lines = $lines; Text = ($lines -join "`n") }
}

function New-TestRoot([string]$Name) {
  $root = Join-Path $script:Base $Name
  if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
  New-Item -ItemType Directory -Path $root -Force | Out-Null
  $env:MCGATE_ROOT = $root
  return $root
}

# Rewind the recorded acquisition start so the boot grace / idle line sees an older client.
function Set-OwnerStartAgo([string]$Root, [string]$Slot, [int]$Minutes) {
  $f = Join-Path (Join-Path $Root $Slot) "owner.txt"
  if (-not (Test-Path -LiteralPath $f)) { throw "owner.txt missing: $f" }
  $ts = [datetime]::UtcNow.AddMinutes(-$Minutes).ToString("o", [cultureinfo]::InvariantCulture)
  $out = @()
  foreach ($l in (Get-Content -LiteralPath $f -Encoding UTF8)) {
    if ($l.StartsWith("start=")) { $out += ("start=" + $ts) } else { $out += $l }
  }
  [IO.File]::WriteAllText($f, ($out -join "`n"), (New-Object System.Text.UTF8Encoding($false)))
}

function Get-OwnerField([string]$Root, [string]$Slot, [string]$Key) {
  $f = Join-Path (Join-Path $Root $Slot) "owner.txt"
  if (-not (Test-Path -LiteralPath $f)) { return "" }
  foreach ($l in (Get-Content -LiteralPath $f -Encoding UTF8)) {
    $i = $l.IndexOf("=")
    if ($i -gt 0 -and $l.Substring(0, $i) -eq $Key) { return $l.Substring($i + 1).Trim() }
  }
  return ""
}

function Get-RemainingSecs([string]$Text, [string]$Slot) {
  $m = [regex]::Match($Text, ("\[" + [regex]::Escape($Slot) + "\] BUSY.*remaining=(-?\d+)s"))
  if ($m.Success) { return [int]$m.Groups[1].Value }
  return -999999
}

function Begin-Test([string]$Id, [string]$Title) {
  $script:Cur = $Id
  $script:GChecks = 0
  $script:GBad = 0
  Write-Host ("---- " + $Id + " " + $Title)
}

function End-Test {
  $script:Checks += $script:GChecks
  $script:BadChecks += $script:GBad
  $script:Groups++
  if ($script:GBad -eq 0) {
    Write-Host ("RESULT " + $script:Cur + " PASS (" + $script:GChecks + " checks)")
  } else {
    Write-Host ("RESULT " + $script:Cur + " FAIL (" + $script:GBad + " of " + $script:GChecks + " checks failed)")
    $script:BadGroups++
  }
}

function Check([string]$What, [bool]$Ok, [string]$Expect, $Res) {
  $script:GChecks++
  if ($Ok) { Write-Host ("  ok   " + $What); return }
  $script:GBad++
  Write-Host ("  FAIL " + $What)
  Write-Host ("       expect: " + $Expect)
  $code = "n/a"
  $text = ""
  if ($null -ne $Res) {
    try { $code = [string]$Res.Code } catch { }
    try { $text = [string]$Res.Text } catch { }
  }
  Write-Host ("       actual exit=" + $code)
  if (-not $text) { $text = "(no output)" }
  foreach ($l in @($text -split "`r?`n")) { Write-Host ("       | " + $l) }
}

function Acquire([string]$Holder, [int]$Hold, [string]$RunDir = "", [string]$Kind = "visual", [int]$Timeout = 10) {
  $a = @("acquire", "--holder", $Holder, "--kind", $Kind, "--hold", ([string]$Hold), "--timeout", ([string]$Timeout))
  if ($RunDir) { $a += @("--run-dir", $RunDir) }
  # A visual slot without --run-dir is refused now (N1), and a blind slot needs an explicit
  # --accept-blind-slot (N10). The T-groups below check slot / holder / renew / reclaim
  # semantics, not that rule, so they opt out explicitly.
  elseif ($Kind -eq "visual") { $a += @("--no-idle-check", "--accept-blind-slot") }
  return Invoke-Gate -GateArgs $a
}

# Move a slot's deadline into the past (deadline reclaim must behave like idle reclaim).
function Set-OwnerDeadlinePast([string]$Root, [string]$Slot) {
  $f = Join-Path (Join-Path $Root $Slot) "owner.txt"
  if (-not (Test-Path -LiteralPath $f)) { throw "owner.txt missing: $f" }
  $ts = [datetime]::UtcNow.AddMinutes(-1).ToString("o", [cultureinfo]::InvariantCulture)
  $out = @()
  foreach ($l in (Get-Content -LiteralPath $f -Encoding UTF8)) {
    if ($l.StartsWith("deadline=")) { $out += ("deadline=" + $ts) } else { $out += $l }
  }
  [IO.File]::WriteAllText($f, ($out -join "`n"), (New-Object System.Text.UTF8Encoding($false)))
}

# A throwaway long-running process standing in for a Minecraft client.
function New-FakeProcess {
  $exe = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
  return Start-Process -FilePath $exe -ArgumentList '-NoProfile', '-Command', 'Start-Sleep -Seconds 180' -PassThru -WindowStyle Hidden
}

function Stop-FakeProcess($Proc) {
  if ($null -eq $Proc) { return }
  try { Stop-Process -Id $Proc.Id -Force -ErrorAction Stop } catch { }
}

# A process that *looks* like a java process to Win32_Process (same image name), so the
# "count only real clients" logic can be exercised without starting Minecraft.
function New-FakeJava([string]$Marker) {
  $dir = Join-Path $script:Base ("fakejava-" + [guid]::NewGuid().ToString("N").Substring(0, 6))
  New-Item -ItemType Directory -Path $dir -Force | Out-Null
  $src = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
  $exe = Join-Path $dir "java.exe"
  Copy-Item -LiteralPath $src -Destination $exe -Force
  # the marker rides along in the command line, which is all the gate looks at
  return Start-Process -FilePath $exe -ArgumentList '-NoProfile', '-Command', ('Start-Sleep -Seconds 180 # ' + $Marker) -PassThru -WindowStyle Hidden
}

function Get-StatusCount([string]$Text, [string]$Label) {
  $m = [regex]::Match($Text, ([regex]::Escape($Label) + ": (-?\d+)"))
  if ($m.Success) { return [int]$m.Groups[1].Value }
  return -999999
}

# ---------------------------------------------------------------------------
# 等 WMI 看见假进程，别拿固定 sleep 赌。
#
# gate 数客户端 / 测试 JVM 靠 Get-CimInstance Win32_Process 枚举全机 java.exe，
# 假进程刚起来时这张表要过一会儿才列得出来；机器一忙能拖好几秒。以前是
# 「起进程 -> Start-Sleep 800ms -> 断言」，Item 129 复跑 7 次因此红了 2 次
# （期望 count+1，实测还是原值，多跑几次又好了）。
# 现在改成轮询：条件成立立刻返回，15 秒还不到才判失败。不额外加 Check，
# 所以检查总数不变。
# ---------------------------------------------------------------------------

# 反复跑同一条 gate 子命令，直到 -Ready 对结果返回 $true 或超时；返回最后一次的输出
# （带 Ok / Tries / WaitedMs）。超时先打一行「期望 X，实测 Y，超时」，后面那条 Check
# 照旧会红。
function Wait-Gate {
  param(
    [string[]]$GateArgs,
    [scriptblock]$Ready,
    [string]$Expect,
    [scriptblock]$Actual = $null,
    [int]$TimeoutMs = 15000,
    [int]$IntervalMs = 200
  )
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $tries = 0
  $last = $null
  $ok = $false
  while ($true) {
    $last = Invoke-Gate -GateArgs $GateArgs
    $tries++
    try { $ok = [bool](& $Ready $last) } catch { $ok = $false }
    if ($ok) { break }
    if ($sw.ElapsedMilliseconds -ge $TimeoutMs) { break }
    Start-Sleep -Milliseconds $IntervalMs
  }
  if (-not $ok) {
    $got = "(读不出来)"
    if ($null -ne $Actual) { try { $got = [string](& $Actual $last) } catch { } }
    Write-Host ("  WAIT 超时 " + $TimeoutMs + "ms（轮询 " + $tries + " 次）：期望 " + $Expect + "，实测 " + $got + "，超时")
  }
  return [pscustomobject]@{
    Code = $last.Code
    Lines = $last.Lines
    Text = $last.Text
    Ok = $ok
    Tries = $tries
    WaitedMs = [int]$sw.ElapsedMilliseconds
  }
}

# 等某个进程真正出现在 Win32_Process 里、且命令行里带着我们塞的标记。
# 给「必须读命令行才知道结果」的断言当就绪条件（attach 反查 --gameDir 走的就是这条路）。
function Wait-ProcessVisible([int]$ProcId, [string]$Marker, [int]$TimeoutMs = 15000, [int]$IntervalMs = 200) {
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $tries = 0
  $lastCl = ""
  while ($true) {
    $tries++
    $cl = ""
    try {
      $x = Get-CimInstance Win32_Process -Filter ("ProcessId=" + $ProcId) -ErrorAction Stop
      if ($null -ne $x) { $cl = [string]$x.CommandLine }
    } catch { $cl = "" }
    if ($cl) { $lastCl = $cl }
    if ($cl -and $cl.Contains($Marker)) {
      return [pscustomobject]@{ Ok = $true; Tries = $tries; WaitedMs = [int]$sw.ElapsedMilliseconds; CommandLine = $cl }
    }
    if ($sw.ElapsedMilliseconds -ge $TimeoutMs) { break }
    Start-Sleep -Milliseconds $IntervalMs
  }
  $shown = $lastCl
  if (-not $shown) { $shown = "<Win32_Process 里还看不见这个进程>" }
  Write-Host ("  WAIT 超时 " + $TimeoutMs + "ms（轮询 " + $tries + " 次）：期望 pid " + $ProcId + " 的命令行含 " + $Marker + "，实测 " + $shown + "，超时")
  return [pscustomobject]@{ Ok = $false; Tries = $tries; WaitedMs = [int]$sw.ElapsedMilliseconds; CommandLine = $lastCl }
}

Write-Host ("mcgate selftest: gate=" + $script:Gate)
Write-Host ("mcgate selftest: temp=" + $script:Base)
if (-not (Test-Path -LiteralPath $script:Gate)) { Write-Host "  FAIL mcgate.cmd missing next to this script"; exit 1 }
New-Item -ItemType Directory -Path $script:Base -Force | Out-Null
$origRoot = $env:MCGATE_ROOT
$env:MCGATE_ROOT = Join-Path $script:Base "preflight"
try {

# ---- T1: acquire + status + the slot-count knobs --------------------------
Begin-Test "T1" "acquire/status show the held slot; visual/headless slot counts are adjustable"
$root = New-TestRoot "t1"
$acq = Acquire "t1" 5
$st = Invoke-Gate -GateArgs @("status", "--kind", "visual")
Check "acquire exit 0" ($acq.Code -eq 0) "exit 0 and ACQUIRED slot=visual-1" $acq
Check "acquire printed ACQUIRED slot=visual-1" ($acq.Text -match "ACQUIRED slot=visual-1") "ACQUIRED slot=visual-1" $acq
Check "status shows [visual-1] BUSY" ($st.Text -match "\[visual-1\] BUSY") "[visual-1] BUSY" $st
Check "status remaining>0" ((Get-RemainingSecs $st.Text "visual-1") -gt 0) "remaining>0s" $st
$st2 = Invoke-Gate -GateArgs @("status", "--kind", "visual", "--visual-slots", "2")
Check "visual-slots 2 adds visual-2 as free" (($st2.Text -match "\[visual-2\] free") -and ($st2.Text -match "\[visual-1\] BUSY")) "[visual-1] BUSY and [visual-2] free" $st2
$st3 = Invoke-Gate -GateArgs @("status", "--kind", "headless", "--headless-slots", "3")
$h = @()
foreach ($i in 1..3) { $h += ($st3.Text -match ("\[headless-" + $i + "\] free")) }
Check "headless-slots 3 adds headless-1..3 as free" (($h -notcontains $false) -and ($st3.Text -notmatch "\[headless-4\]")) "[headless-1]..[headless-3] free and no headless-4" $st3
$h0 = Invoke-Gate -GateArgs @("status", "--kind", "headless", "--headless-slots", "0")
Check "headless-slots 0 still keeps one slot" ($h0.Text -match "\[headless-1\] free") "[headless-1] free when count is 0" $h0
$hlp = Invoke-Gate -GateArgs @("help")
Check "help names the gate root" ($hlp.Text -match "gate root") "help text documents the gate root" $hlp
Check "help names both slot-count switches" (($hlp.Text -match "--visual-slots") -and ($hlp.Text -match "--headless-slots")) "help text documents --visual-slots / --headless-slots" $hlp
$rel = Invoke-Gate -GateArgs @("release", "--holder", "t1", "--kind", "visual")
Check "release frees the slot" (($rel.Code -eq 0) -and ($rel.Text -match "RELEASED slot=visual-1")) "exit 0 and RELEASED slot=visual-1" $rel
End-Test

# ---- T2: boot grace keeps an idle slot ------------------------------------
Begin-Test "T2" "a slot with no activity stamp is not reclaimed inside --boot-grace-min"
$root = New-TestRoot "t2"
# no stamp file here: the client is assumed to still be building/booting
$runDir = Join-Path $script:Base "client-run-t2"
New-Item -ItemType Directory -Path $runDir -Force | Out-Null
$acq = Acquire "t2" 30 $runDir
Check "acquire exit 0" ($acq.Code -eq 0) "exit 0" $acq
Set-OwnerStartAgo $root "visual-1" 9
$st = Invoke-Gate -GateArgs @("status", "--kind", "visual", "--idle-min", "4")
Check "9 min old client still BUSY (boot grace 10 covers it)" (($st.Code -eq 0) -and ($st.Text -match "\[visual-1\] BUSY") -and ($st.Text -cnotmatch "IDLE   slot=")) "no IDLE reclaim inside boot grace" $st
$stOff = Invoke-Gate -GateArgs @("status", "--kind", "visual", "--idle-min", "0")
Check "--idle-min 0 turns idle reclaim off" (($stOff.Text -match "\[visual-1\] BUSY") -and ($stOff.Text -notmatch "idle=")) "[visual-1] BUSY with no idle= text" $stOff
$rel = Invoke-Gate -GateArgs @("release", "--holder", "t2", "--kind", "visual")
Check "release ok" (($rel.Code -eq 0) -and ($rel.Text -match "RELEASED slot=visual-1")) "RELEASED slot=visual-1" $rel
End-Test

# ---- T3: idle reclaim past the grace window -------------------------------
Begin-Test "T3" "an idle slot past --boot-grace-min is reclaimed; --idle-min 0 disables it"
$root = New-TestRoot "t3"
$runDir = Join-Path $script:Base "client-run-t3"
New-Item -ItemType Directory -Path $runDir -Force | Out-Null
$acq = Acquire "t3" 30 $runDir
Check "acquire exit 0" ($acq.Code -eq 0) "exit 0" $acq
Set-OwnerStartAgo $root "visual-1" 30
$st = Invoke-Gate -GateArgs @("status", "--kind", "visual", "--idle-min", "0")
Check "--idle-min 0: 30-min-old slot is kept" (($st.Text -match "\[visual-1\] BUSY") -and ($st.Text -cnotmatch "IDLE   slot=")) "[visual-1] BUSY, no IDLE when idle reclaim is off" $st
$st = Invoke-Gate -GateArgs @("status", "--kind", "visual", "--idle-min", "4")
Check "IDLE reclaim line printed" ($st.Text -cmatch "IDLE   slot=visual-1") "IDLE   slot=visual-1" $st
Check "slot is free again" ($st.Text -match "\[visual-1\] free") "[visual-1] free" $st
$rel = Invoke-Gate -GateArgs @("release", "--holder", "t3", "--kind", "visual")
Check "release after reclaim matches nothing" (($rel.Code -eq 0) -and ($rel.Text -match "nothing released")) "nothing released" $rel
End-Test

# ---- T4: a fresh activity stamp keeps the slot -----------------------------
Begin-Test "T4" "a fresh aiscaffold-activity.txt stamp keeps the slot inside the idle window"
$root = New-TestRoot "t4"
$runDir = Join-Path $script:Base "client-run-t4"
New-Item -ItemType Directory -Path $runDir -Force | Out-Null
$ms = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
[IO.File]::WriteAllText((Join-Path $runDir "aiscaffold-activity.txt"), ([string]$ms), (New-Object System.Text.UTF8Encoding($false)))
$acq = Acquire "t4" 30 $runDir
Check "acquire records run-dir" ($acq.Code -eq 0) "exit 0" $acq
Set-OwnerStartAgo $root "visual-1" 30
$st = Invoke-Gate -GateArgs @("status", "--kind", "visual", "--idle-min", "4")
Check "fresh stamp: slot stays BUSY" (($st.Text -match "\[visual-1\] BUSY") -and ($st.Text -cnotmatch "IDLE   slot=")) "[visual-1] BUSY, no IDLE" $st
Check "fresh stamp: idle age is read from the file" ($st.Text -match "idle=\d+s \(reclaim at 240s\)") "idle=<n>s (reclaim at 240s)" $st
$rel = Invoke-Gate -GateArgs @("release", "--holder", "t4", "--kind", "visual")
Check "release ok" (($rel.Code -eq 0) -and ($rel.Text -match "RELEASED slot=visual-1")) "RELEASED slot=visual-1" $rel
End-Test

# ---- T5: renew / release / repeated release -------------------------------
Begin-Test "T5" "renew extends the deadline, release returns the slot, a second release reports nothing"
$root = New-TestRoot "t5"
$acq = Acquire "t5" 1
Check "acquire exit 0" ($acq.Code -eq 0) "exit 0" $acq
$d1 = Get-OwnerField $root "visual-1" "deadline"
$ren = Invoke-Gate -GateArgs @("renew", "--holder", "t5", "--hold", "30")
Check "renew exit 0" ($ren.Code -eq 0) "exit 0" $ren
Check "renew printed RENEWED" ($ren.Text -match "RENEWED slot=visual-1") "RENEWED slot=visual-1" $ren
$d2 = Get-OwnerField $root "visual-1" "deadline"
$longer = $false
if ($d1 -and $d2) {
  $styles = [System.Globalization.DateTimeStyles]::RoundtripKind
  $longer = ([datetime]::Parse($d2, [cultureinfo]::InvariantCulture, $styles) -gt [datetime]::Parse($d1, [cultureinfo]::InvariantCulture, $styles))
}
Check "deadline moved later" $longer "deadline after renew > deadline after acquire ($d1 -> $d2)" $ren
$miss = Invoke-Gate -GateArgs @("renew", "--holder", "nobody", "--hold", "30")
Check "renew of an unknown holder exits 1" (($miss.Code -eq 1) -and ($miss.Text -match "nothing renewed")) "exit 1 and nothing renewed" $miss
$rel = Invoke-Gate -GateArgs @("release", "--holder", "t5", "--kind", "visual")
Check "release ok" (($rel.Code -eq 0) -and ($rel.Text -match "RELEASED slot=visual-1")) "RELEASED slot=visual-1" $rel
$rel2 = Invoke-Gate -GateArgs @("release", "--holder", "t5", "--kind", "visual")
Check "repeated release prints 'nothing released'" (($rel2.Code -eq 0) -and ($rel2.Text -match "nothing released")) "nothing released (holder='t5' holds no slot of kind visual)" $rel2
$st = Invoke-Gate -GateArgs @("status", "--kind", "visual")
Check "slot is free after release" ($st.Text -match "\[visual-1\] free") "[visual-1] free" $st
End-Test

# ---- T6: a bad --run-dir must warn, never crash or reclaim ----------------
Begin-Test "T6" "an unreadable --run-dir prints WARN and keeps the slot; the gate stays usable"
$root = New-TestRoot "t6"
# A path that survives the cmd wrapper (quoted because it has a space) but is illegal in Windows.
$badRunDir = "C:\aiscaffold bad<dir>"
$acq = Acquire "t6a" 5 $badRunDir
Check "acquire with an unreadable run-dir still works" (($acq.Code -eq 0) -and ($acq.Text -match "ACQUIRED slot=visual-1")) "exit 0 and ACQUIRED slot=visual-1" $acq
$rel = Invoke-Gate -GateArgs @("release", "--holder", "t6a", "--kind", "visual")
Check "release ok after a bad run-dir" (($rel.Code -eq 0) -and ($rel.Text -match "RELEASED slot=visual-1")) "RELEASED slot=visual-1" $rel
# A malformed record (NUL byte in the path) makes Test-Path throw on every PowerShell version,
# so the WARN branch is exercised deterministically instead of only on Windows PowerShell 5.1.
$acq = Acquire "t6b" 30
Check "acquire for the WARN case" ($acq.Code -eq 0) "exit 0" $acq
$of = Join-Path (Join-Path $root "visual-1") "owner.txt"
$body = ""
foreach ($l in (Get-Content -LiteralPath $of -Encoding UTF8)) {
  if ($l.StartsWith("rundir=")) { $l = "rundir=C:\aiscaffold" + [char]0 + "badrun" }
  $body += ($l + "`n")
}
[IO.File]::WriteAllText($of, $body, (New-Object System.Text.UTF8Encoding($false)))
Set-OwnerStartAgo $root "visual-1" 30
$st = Invoke-Gate -GateArgs @("status", "--kind", "visual", "--idle-min", "4")
Check "status does not crash on a bad run-dir" ($st.Code -eq 0) "exit 0" $st
Check "status warns about the unreadable run-dir" ($st.Text -match "WARN   unreadable rundir=") "WARN   unreadable rundir=..." $st
Check "no false IDLE reclaim for the bad run-dir" (($st.Text -match "\[visual-1\] BUSY") -and ($st.Text -cnotmatch "IDLE   slot=")) "[visual-1] BUSY and no IDLE" $st
$rel = Invoke-Gate -GateArgs @("release", "--holder", "t6b", "--kind", "visual")
Check "gate still releases after the bad run-dir" (($rel.Code -eq 0) -and ($rel.Text -match "RELEASED slot=visual-1")) "RELEASED slot=visual-1" $rel
End-Test

# ==== N-groups: one client at a time =======================================
# 2026-12-06: the gate learned which process *is* the window (clientpid), can be asked
# whether a holder still owns a slot (verify), refuses to release a slot whose window is
# still open, and kills the client before it reclaims an expired / idle slot.

# ---- N1: a visual slot without --run-dir is refused ------------------------
Begin-Test "N1" "acquire --kind visual without --run-dir exits 1 (idle reclaim would be impossible)"
$root = New-TestRoot "n1"
$acq = Invoke-Gate -GateArgs @("acquire", "--holder", "n1", "--kind", "visual", "--hold", "5", "--timeout", "5")
Check "visual without --run-dir exits 1" ($acq.Code -eq 1) "exit 1" $acq
Check "error asks for --run-dir" ($acq.Text -match "require --run-dir") "ERROR: visual slots require --run-dir ..." $acq
Check "no slot was created" (-not (Test-Path -LiteralPath (Join-Path (Join-Path $root "visual-1") "owner.txt"))) "visual-1/owner.txt absent" $acq
End-Test

# ---- N2: the documented escape hatch still exists, but now needs a confirmation --
Begin-Test "N2" "--no-idle-check + --accept-blind-slot still creates a visual slot without a run dir"
$root = New-TestRoot "n2"
$acq = Invoke-Gate -GateArgs @("acquire", "--holder", "n2", "--kind", "visual", "--hold", "5", "--timeout", "5", "--no-idle-check", "--accept-blind-slot")
Check "--no-idle-check --accept-blind-slot acquires" (($acq.Code -eq 0) -and ($acq.Text -match "ACQUIRED slot=visual-1")) "exit 0 and ACQUIRED slot=visual-1" $acq
Check "slot exists" (Test-Path -LiteralPath (Join-Path (Join-Path $root "visual-1") "owner.txt")) "visual-1/owner.txt present" $acq
Check "record marks idlecheck=0" ((Get-OwnerField $root "visual-1" "idlecheck") -eq "0") "idlecheck=0" $acq
Check "record marks blind=1" ((Get-OwnerField $root "visual-1" "blind") -eq "1") "blind=1" $acq
$rel = Invoke-Gate -GateArgs @("release", "--holder", "n2", "--kind", "visual")
Check "release ok" (($rel.Code -eq 0) -and ($rel.Text -match "RELEASED slot=visual-1")) "RELEASED slot=visual-1" $rel
End-Test

# ---- N3: attach records the real client pid; renew keeps it ---------------
Begin-Test "N3" "attach --client-pid writes clientpid= and status shows client=<pid> (alive)"
$root = New-TestRoot "n3"
$runDir = Join-Path $script:Base "client-run-n3"
New-Item -ItemType Directory -Path $runDir -Force | Out-Null
$acq = Acquire "n3" 5 $runDir
Check "acquire exit 0" (($acq.Code -eq 0) -and ($acq.Text -match "ACQUIRED slot=visual-1")) "exit 0 and ACQUIRED" $acq
$at = Invoke-Gate -GateArgs @("attach", "--holder", "n3", "--client-pid", ([string]$PID), "--kind", "visual")
Check "attach exit 0" (($at.Code -eq 0) -and ($at.Text -match ("ATTACHED slot=visual-1 holder=n3 client=" + $PID))) "ATTACHED slot=visual-1 holder=n3 client=<pid>" $at
Check "owner.txt carries clientpid" ((Get-OwnerField $root "visual-1" "clientpid") -eq ([string]$PID)) ("clientpid=" + $PID) $at
$st = Invoke-Gate -GateArgs @("status", "--kind", "visual")
Check "status shows the live client" ($st.Text -match ("client=" + $PID + " \(alive\)")) ("client=" + $PID + " (alive)") $st
$ren = Invoke-Gate -GateArgs @("renew", "--holder", "n3", "--hold", "30")
Check "renew keeps clientpid" ((($ren.Code -eq 0) -and ($ren.Text -match "RENEWED slot=visual-1")) -and ((Get-OwnerField $root "visual-1" "clientpid") -eq ([string]$PID))) "RENEWED and clientpid still there" $ren
Check "renew keeps rundir" ((Get-OwnerField $root "visual-1" "rundir") -eq $runDir) ("rundir=" + $runDir) $ren
$rel = Invoke-Gate -GateArgs @("release", "--holder", "n3", "--kind", "visual", "--force")
Check "release --force frees the slot" (($rel.Code -eq 0) -and ($rel.Text -match "WARNING: released slot")) "exit 0 and WARNING: released slot ..." $rel
End-Test

# ---- N4: verify answers only for the holder that owns the slot ------------
Begin-Test "N4" "verify --holder <owner> exits 0, verify --holder <stranger> exits 1"
$root = New-TestRoot "n4"
$acq = Acquire "n4" 5
Check "acquire exit 0" ($acq.Code -eq 0) "exit 0" $acq
$ok = Invoke-Gate -GateArgs @("verify", "--holder", "n4", "--kind", "visual")
Check "verify owner exits 0" (($ok.Code -eq 0) -and ($ok.Text -match "OK slot=visual-1")) "exit 0 and OK slot=visual-1" $ok
$no = Invoke-Gate -GateArgs @("verify", "--holder", "stranger", "--kind", "visual")
Check "verify stranger exits 1" (($no.Code -eq 1) -and ($no.Text -match "NO slot=visual")) "exit 1 and NO slot=visual holder=stranger" $no
Check "verify wrote nothing" ((Get-OwnerField $root "visual-1" "holder") -eq "n4") "holder is still n4" $no
$rel = Invoke-Gate -GateArgs @("release", "--holder", "n4", "--kind", "visual")
Check "release ok" (($rel.Code -eq 0) -and ($rel.Text -match "RELEASED slot=visual-1")) "RELEASED slot=visual-1" $rel
End-Test

# ---- N5: release refuses a slot whose client is still running ------------
Begin-Test "N5" "release with a live client exits 1; --force releases the slot but not the process"
$root = New-TestRoot "n5"
$fake = New-FakeProcess
try {
  $acq = Acquire "n5" 30
  Check "acquire exit 0" ($acq.Code -eq 0) "exit 0" $acq
  $at = Invoke-Gate -GateArgs @("attach", "--holder", "n5", "--client-pid", ([string]$fake.Id), "--kind", "visual")
  Check "attach of the fake client" ($at.Code -eq 0) "exit 0" $at
  $rel = Invoke-Gate -GateArgs @("release", "--holder", "n5", "--kind", "visual")
  Check "release refuses a live client" (($rel.Code -eq 1) -and ($rel.Text -match "still has a live client pid")) "exit 1 and 'still has a live client pid'" $rel
  Check "slot kept after the refusal" (Test-Path -LiteralPath (Join-Path (Join-Path $root "visual-1") "owner.txt")) "visual-1/owner.txt still present" $rel
  $fr = Invoke-Gate -GateArgs @("release", "--holder", "n5", "--kind", "visual", "--force")
  Check "release --force exits 0" (($fr.Code -eq 0) -and ($fr.Text -match "WARNING: released slot")) "exit 0 and WARNING: released slot ..." $fr
  Check "slot is gone" (-not (Test-Path -LiteralPath (Join-Path $root "visual-1"))) "visual-1 absent" $fr
  Check "client survived --force" ($null -ne (Get-Process -Id $fake.Id -ErrorAction SilentlyContinue)) "fake client still running" $fr
} finally { Stop-FakeProcess $fake }
End-Test

# ---- N6: idle reclaim kills the client before it frees the slot ----------
Begin-Test "N6" "idle reclaim kills the slot's client (KILLED) and only then frees the slot"
$root = New-TestRoot "n6"
$runDir = Join-Path $script:Base "client-run-n6"
New-Item -ItemType Directory -Path $runDir -Force | Out-Null
$oldMs = [DateTimeOffset]::UtcNow.AddMinutes(-5).ToUnixTimeMilliseconds()
[IO.File]::WriteAllText((Join-Path $runDir "aiscaffold-activity.txt"), ([string]$oldMs), (New-Object System.Text.UTF8Encoding($false)))
$fake = New-FakeProcess
try {
  $acq = Acquire "n6" 30 $runDir
  Check "acquire exit 0" ($acq.Code -eq 0) "exit 0" $acq
  $at = Invoke-Gate -GateArgs @("attach", "--holder", "n6", "--client-pid", ([string]$fake.Id), "--kind", "visual")
  Check "attach of the fake client" ($at.Code -eq 0) "exit 0" $at
  Set-OwnerStartAgo $root "visual-1" 5
  $st = Invoke-Gate -GateArgs @("status", "--kind", "visual", "--idle-min", "4")
  Check "reclaim reports KILLED" ($st.Text -match ("KILLED slot=visual-1 holder=n6 client=" + $fake.Id)) ("KILLED slot=visual-1 holder=n6 client=" + $fake.Id) $st
  Check "slot directory is gone" (-not (Test-Path -LiteralPath (Join-Path $root "visual-1"))) "visual-1 absent" $st
  Check "client process is gone" ($null -eq (Get-Process -Id $fake.Id -ErrorAction SilentlyContinue)) "fake client exited" $st
  Check "slot reads free afterwards" ($st.Text -match "\[visual-1\] free") "[visual-1] free" $st
} finally { Stop-FakeProcess $fake }
End-Test

# ---- N7: --no-kill keeps both the slot and the client --------------------
Begin-Test "N7" "status --no-kill keeps an idle slot and its client (KEPT)"
$root = New-TestRoot "n7"
$runDir = Join-Path $script:Base "client-run-n7"
New-Item -ItemType Directory -Path $runDir -Force | Out-Null
$oldMs = [DateTimeOffset]::UtcNow.AddMinutes(-5).ToUnixTimeMilliseconds()
[IO.File]::WriteAllText((Join-Path $runDir "aiscaffold-activity.txt"), ([string]$oldMs), (New-Object System.Text.UTF8Encoding($false)))
$fake = New-FakeProcess
try {
  $acq = Acquire "n7" 30 $runDir
  Check "acquire exit 0" ($acq.Code -eq 0) "exit 0" $acq
  $at = Invoke-Gate -GateArgs @("attach", "--holder", "n7", "--client-pid", ([string]$fake.Id), "--kind", "visual")
  Check "attach of the fake client" ($at.Code -eq 0) "exit 0" $at
  Set-OwnerStartAgo $root "visual-1" 5
  $st = Invoke-Gate -GateArgs @("status", "--kind", "visual", "--idle-min", "4", "--no-kill")
  Check "reclaim reports KEPT" ($st.Text -match "KEPT slot=visual-1") "KEPT slot=visual-1 ... not reclaimed (--no-kill)" $st
  Check "slot is still held" ((Test-Path -LiteralPath (Join-Path (Join-Path $root "visual-1") "owner.txt")) -and ($st.Text -match "\[visual-1\] BUSY")) "visual-1 still BUSY" $st
  Check "client still running" ($null -ne (Get-Process -Id $fake.Id -ErrorAction SilentlyContinue)) "fake client alive" $st
} finally {
  if ($null -ne $fake) {
    Invoke-Gate -GateArgs @("release", "--holder", "n7", "--kind", "visual", "--force") | Out-Null
    Stop-FakeProcess $fake
  }
}
End-Test

# ---- N8: a passed deadline reclaims the same way (it kills) --------------
Begin-Test "N8" "a passed deadline kills the client too, then frees the slot"
$root = New-TestRoot "n8"
$fake = New-FakeProcess
try {
  $acq = Acquire "n8" 30
  Check "acquire exit 0" ($acq.Code -eq 0) "exit 0" $acq
  $at = Invoke-Gate -GateArgs @("attach", "--holder", "n8", "--client-pid", ([string]$fake.Id), "--kind", "visual")
  Check "attach of the fake client" ($at.Code -eq 0) "exit 0" $at
  Set-OwnerDeadlinePast $root "visual-1"
  $st = Invoke-Gate -GateArgs @("status", "--kind", "visual")
  Check "deadline reclaim reports KILLED" ($st.Text -match "KILLED slot=visual-1") "KILLED slot=visual-1 holder=n8 client=<pid>" $st
  Check "slot directory is gone" (-not (Test-Path -LiteralPath (Join-Path $root "visual-1"))) "visual-1 absent" $st
  Check "client process is gone" ($null -eq (Get-Process -Id $fake.Id -ErrorAction SilentlyContinue)) "fake client exited" $st
} finally { Stop-FakeProcess $fake }
End-Test

# ---- N9: only real clients are counted as clients ------------------------
Begin-Test "N9" "status counts net.minecraft.client.main.Main as a client and fml.modFolders as a test JVM"
$root = New-TestRoot "n9"
$base0 = Invoke-Gate -GateArgs @("status", "--kind", "visual")
$c0 = Get-StatusCount $base0.Text "mc clients running"
$t0 = Get-StatusCount $base0.Text "mc test JVMs running"
Check "status prints both counters" (($c0 -ne -999999) -and ($t0 -ne -999999)) "mc clients running: N and mc test JVMs running: M" $base0
$fakeTest = $null
$fakeClient = $null
try {
  $fakeTest = New-FakeJava "-Dfml.modFolders=x"
  # 别 sleep 了：轮询 status，直到假测试 JVM 被数进来（客户端数不该跟着涨）。
  $withTest = Wait-Gate -GateArgs @("status", "--kind", "visual") `
    -Ready { param($r) (((Get-StatusCount $r.Text "mc clients running") -le $c0) -and ((Get-StatusCount $r.Text "mc test JVMs running") -ge ($t0 + 1))) } `
    -Expect ("clients<=" + $c0 + " 且 test JVMs>=" + ($t0 + 1)) `
    -Actual { param($r) ("clients=" + (Get-StatusCount $r.Text "mc clients running") + " test JVMs=" + (Get-StatusCount $r.Text "mc test JVMs running")) }
  $c1 = Get-StatusCount $withTest.Text "mc clients running"
  $t1 = Get-StatusCount $withTest.Text "mc test JVMs running"
  Check "a GameTest JVM is not counted as a client" (($c1 -le $c0) -and ($t1 -ge ($t0 + 1))) ("clients still " + $c0 + ", test JVMs >= " + ($t0 + 1)) $withTest
  $fakeClient = New-FakeJava "net.minecraft.client.main.Main"
  $withClient = Wait-Gate -GateArgs @("status", "--kind", "visual") `
    -Ready { param($r) (((Get-StatusCount $r.Text "mc clients running") -ge ($c0 + 1)) -and ((Get-StatusCount $r.Text "mc test JVMs running") -ge ($t0 + 1))) } `
    -Expect ("clients>=" + ($c0 + 1) + " 且 test JVMs>=" + ($t0 + 1)) `
    -Actual { param($r) ("clients=" + (Get-StatusCount $r.Text "mc clients running") + " test JVMs=" + (Get-StatusCount $r.Text "mc test JVMs running")) }
  $c2 = Get-StatusCount $withClient.Text "mc clients running"
  $t2 = Get-StatusCount $withClient.Text "mc test JVMs running"
  Check "a client JVM is counted as a client" (($c2 -ge ($c0 + 1)) -and ($t2 -ge ($t0 + 1))) ("clients >= " + ($c0 + 1) + ", test JVMs >= " + ($t0 + 1)) $withClient
} finally {
  Stop-FakeProcess $fakeTest
  Stop-FakeProcess $fakeClient
}
End-Test

# ---- N10: a visual slot without --run-dir must be asked for explicitly ----
Begin-Test "N10" "acquire --kind visual --no-idle-check without --accept-blind-slot exits 1"
$root = New-TestRoot "n10"
$acq = Invoke-Gate -GateArgs @("acquire", "--holder", "n10", "--kind", "visual", "--hold", "5", "--timeout", "5", "--no-idle-check")
Check "no-idle-check alone exits 1" ($acq.Code -eq 1) "exit 1" $acq
Check "error names the blind slot" ($acq.Text -match "blind slot") "ERROR: a visual slot without --run-dir is a blind slot ..." $acq
Check "error offers --accept-blind-slot" ($acq.Text -match "accept-blind-slot") "... pass --accept-blind-slot ..." $acq
Check "no slot was created" (-not (Test-Path -LiteralPath (Join-Path (Join-Path $root "visual-1") "owner.txt"))) "visual-1/owner.txt absent" $acq
End-Test

# ---- N11: a confirmed blind slot reports itself as UNATTACHED ------------
Begin-Test "N11" "a blind slot is marked blind=1 and shown as client=UNATTACHED (idle reclaim off)"
$root = New-TestRoot "n11"
$acq = Invoke-Gate -GateArgs @("acquire", "--holder", "n11", "--kind", "visual", "--hold", "5", "--timeout", "5", "--no-idle-check", "--accept-blind-slot")
Check "blind slot acquires" (($acq.Code -eq 0) -and ($acq.Text -match "ACQUIRED slot=visual-1")) "exit 0 and ACQUIRED slot=visual-1" $acq
Check "ACQUIRED line warns it is blind" ($acq.Text -match "blind=1") "... blind=1 (no rundir: idle reclaim off, free this slot by hand)" $acq
Check "owner.txt records blind=1" ((Get-OwnerField $root "visual-1" "blind") -eq "1") "blind=1" $acq
Check "owner.txt records idlecheck=0" ((Get-OwnerField $root "visual-1" "idlecheck") -eq "0") "idlecheck=0" $acq
$st = Invoke-Gate -GateArgs @("status", "--kind", "visual")
Check "status prints blind=1" ($st.Text -match "blind=1") "  blind=1" $st
Check "status calls the client UNATTACHED" ($st.Text -match "client=UNATTACHED \(rundir unknown; idle reclaim off\)") "client=UNATTACHED (rundir unknown; idle reclaim off)" $st
$js = Invoke-Gate -GateArgs @("status", "--kind", "visual", "--json")
Check "status --json marks blind" ($js.Text -match '"blind":true') '"blind":true' $js
Check "status --json marks unattached" ($js.Text -match '"unattached":true') '"unattached":true' $js
$rel = Invoke-Gate -GateArgs @("release", "--holder", "n11", "--kind", "visual")
Check "release ok" (($rel.Code -eq 0) -and ($rel.Text -match "RELEASED slot=visual-1")) "RELEASED slot=visual-1" $rel
End-Test

# ---- N12: attach --run-dir records the run dir it was given --------------
Begin-Test "N12" "attach --run-dir writes that run dir into the slot"
$root = New-TestRoot "n12"
$runA = Join-Path $script:Base "client-run-n12a"
$runB = Join-Path $script:Base "client-run-n12b"
New-Item -ItemType Directory -Path $runA -Force | Out-Null
New-Item -ItemType Directory -Path $runB -Force | Out-Null
$acq = Acquire "n12" 5 $runA
Check "acquire exit 0" ($acq.Code -eq 0) "exit 0" $acq
$at = Invoke-Gate -GateArgs @("attach", "--holder", "n12", "--client-pid", ([string]$PID), "--run-dir", $runB, "--kind", "visual")
Check "attach exit 0" (($at.Code -eq 0) -and ($at.Text -match "ATTACHED slot=visual-1")) "exit 0 and ATTACHED slot=visual-1" $at
Check "attach says where the run dir came from" ($at.Text -match "from --run-dir") "  rundir=... (from --run-dir)" $at
Check "owner.txt takes the given run dir" ((Get-OwnerField $root "visual-1" "rundir") -ieq $runB) ("rundir=" + $runB) $at
$js = Invoke-Gate -GateArgs @("status", "--kind", "visual", "--json")
Check "status --json shows that run dir" ($js.Text -match "client-run-n12b") ("rundir ~ ...\\client-run-n12b") $js
$rel = Invoke-Gate -GateArgs @("release", "--holder", "n12", "--kind", "visual", "--force")
Check "release --force ok" ($rel.Code -eq 0) "exit 0" $rel
End-Test

# ---- N13: attach without --run-dir probes the client's own command line ---
Begin-Test "N13" "attach without --run-dir reads --gameDir back from the client process"
$root = New-TestRoot "n13"
$runDir = Join-Path $script:Base "client-run-n13"
New-Item -ItemType Directory -Path $runDir -Force | Out-Null
$acq = Acquire "n13" 30
Check "blind slot acquired for the probe" ($acq.Code -eq 0) "exit 0" $acq
$fake = $null
try {
  $fake = New-FakeJava ("net.minecraft.client.main.Main --gameDir " + $runDir)
  # attach 要读这个进程的命令行，所以先等它真出现在 Win32_Process 里（别再赌 900ms）。
  $null = Wait-ProcessVisible $fake.Id $runDir
  $at = Invoke-Gate -GateArgs @("attach", "--holder", "n13", "--client-pid", ([string]$fake.Id), "--kind", "visual")
  Check "attach exit 0" ($at.Code -eq 0) "exit 0" $at
  Check "attach says it probed the process" ($at.Text -match "probed from client command line") "  rundir=... (probed from client command line)" $at
  Check "owner.txt gets the probed run dir" ((Get-OwnerField $root "visual-1" "rundir") -ieq $runDir) ("rundir=" + $runDir) $at
  Check "the slot stops being blind" ((Get-OwnerField $root "visual-1" "blind") -eq "0") "blind=0" $at
} finally { Stop-FakeProcess $fake }
$rel = Invoke-Gate -GateArgs @("release", "--holder", "n13", "--kind", "visual", "--force")
Check "release --force ok" ($rel.Code -eq 0) "exit 0" $rel
End-Test

# ---- N14: mcadb never launches a client it cannot verify/attach ----------
Begin-Test "N14" "mcadb --no-gate refuses a blind slot (verify --strict) and never starts a client"
$root = New-TestRoot "n14"
$mcadb = Join-Path $PSScriptRoot "mcadb.cmd"
$project = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$acq = Invoke-Gate -GateArgs @("acquire", "--holder", "n14", "--kind", "visual", "--hold", "5", "--timeout", "5", "--no-idle-check", "--accept-blind-slot")
Check "blind slot acquired" ($acq.Code -eq 0) "exit 0" $acq
if (Test-Path -LiteralPath $mcadb) {
  # mcadb 会把拒绝原因写到 stderr；本脚本是 $ErrorActionPreference=Stop，原生命令的 stderr
  # 会被当成 NativeCommandError 抛出，所以这一段单独放开。
  $prevEap = $ErrorActionPreference
  $ErrorActionPreference = "Continue"
  try {
    $launch = & cmd /c ('"' + $mcadb + '" launch --project "' + $project + '" --no-gate --gate-holder n14 --port 25998') 2>&1
    $code = $LASTEXITCODE
  } finally { $ErrorActionPreference = $prevEap }
  $text = ($launch | Out-String)
  $res = [pscustomobject]@{ Code = $code; Text = $text }
  Check "mcadb exits non-zero" ($code -ne 0) "exit 6" $res
  Check "mcadb says it refused" ($text -match "--no-gate refused") "ERROR: --no-gate refused: holder n14 does not own the visual slot ..." $res
  Check "mcadb says why (blind/UNSAFE)" ($text -match "blind") "UNSAFE slot=visual-1 ... (blind slot)" $res
} else {
  Check "mcadb.cmd exists" $false "bin/mcadb.cmd" ([pscustomobject]@{ Code = -1; Text = "not found" })
}
$body = ""
try { $body = [IO.File]::ReadAllText($mcadb) } catch { }
Check "mcadb has the stop-the-client branch" (($body -match "stopping the client this launch just started") -and ($body -match "exit 7")) "Stop-Process -Id <clientPid> ...; exit 7" ([pscustomobject]@{ Code = 0; Text = "" })
$rel = Invoke-Gate -GateArgs @("release", "--holder", "n14", "--kind", "visual")
Check "release ok" ($rel.Code -eq 0) "exit 0" $rel
End-Test

# ---- N15: verify --strict is the one that calls a blind slot unsafe ------
Begin-Test "N15" "verify --strict exits non-zero on a blind slot; plain verify still says OK"
$root = New-TestRoot "n15"
$acq = Acquire "n15" 5
Check "blind slot acquired" ($acq.Code -eq 0) "exit 0" $acq
$v = Invoke-Gate -GateArgs @("verify", "--holder", "n15", "--kind", "visual", "--strict")
Check "strict verify exits non-zero" ($v.Code -ne 0) "exit 1" $v
Check "strict verify says UNSAFE" ($v.Text -match "UNSAFE slot=visual-1") "UNSAFE slot=visual-1 holder=n15 ..." $v
Check "strict verify explains the blind slot" ($v.Text -match "slot is blind") "slot is blind: no clientpid/rundir, idle reclaim off" $v
$v2 = Invoke-Gate -GateArgs @("verify", "--holder", "n15", "--kind", "visual")
Check "plain verify still exits 0" (($v2.Code -eq 0) -and ($v2.Text -match "OK slot=visual-1")) "OK slot=visual-1 holder=n15 (not strict: blind slot accepted)" $v2
$rel = Invoke-Gate -GateArgs @("release", "--holder", "n15", "--kind", "visual")
Check "release ok" ($rel.Code -eq 0) "exit 0" $rel
End-Test

# ---- N16: a slot whose directory name disagrees with owner.txt is flagged --
Begin-Test "N16" "kind recorded in owner.txt must match the slot directory prefix"
$root = New-TestRoot "n16"
$dir = Join-Path $root "visual-1"
New-Item -ItemType Directory -Path $dir -Force | Out-Null
Set-Content -Path (Join-Path $dir "owner.txt") -Encoding UTF8 -Value @(
  "holder=n16", "kind=headless", "pid=0", "start=2026-12-07T00:00:00.0000000Z",
  "deadline=2099-01-01T00:00:00.0000000Z", "rundir=", "clientpid=", "idlecheck=0")
$st = Invoke-Gate -GateArgs @("status", "--kind", "visual")
Check "status flags the mismatch" ($st.Text -match "KIND-MISMATCH\(dir=visual recorded=headless\)") "  KIND-MISMATCH(dir=visual recorded=headless)" $st
$js = Invoke-Gate -GateArgs @("status", "--kind", "visual", "--json")
Check "status --json flags the mismatch" ($js.Text -match '"kindMismatch":true') '"kindMismatch":true' $js
$v = Invoke-Gate -GateArgs @("verify", "--holder", "n16", "--kind", "visual", "--strict")
Check "strict verify calls it UNSAFE" (($v.Code -ne 0) -and ($v.Text -match "UNSAFE slot=visual-1")) "exit 1 and UNSAFE slot=visual-1 : dir kind=visual != recorded kind=headless" $v
$at = Invoke-Gate -GateArgs @("attach", "--holder", "n16", "--client-pid", ([string]$PID), "--kind", "visual")
Check "attach refuses the mismatch" (($at.Code -eq 3) -and ($at.Text -match "says kind=visual but owner.txt records kind=headless")) "exit 3 and both kind names spelled out" $at
Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
End-Test

# ---- N17: two windows in one slot are reported, not hidden ---------------
Begin-Test "N17" "status lists every client of a slot (MULTI) instead of only the first"
$root = New-TestRoot "n17"
$runDir = Join-Path $script:Base "client-run-n17"
New-Item -ItemType Directory -Path $runDir -Force | Out-Null
$acq = Acquire "n17" 30 $runDir
Check "acquire exit 0" ($acq.Code -eq 0) "exit 0" $acq
$f1 = $null
$f2 = $null
try {
  $f1 = New-FakeJava ("net.minecraft.client.main.Main --gameDir " + $runDir)
  $f2 = New-FakeJava ("net.minecraft.client.main.Main --gameDir " + $runDir)
  # 两个假客户端都要等 Win32_Process 看得见；MULTI 里的先后顺序没有约定，两种都算对。
  $multi = ("client=MULTI\(" + $f1.Id + "," + $f2.Id + "\)|client=MULTI\(" + $f2.Id + "," + $f1.Id + "\)")
  $st = Wait-Gate -GateArgs @("status", "--kind", "visual") `
    -Ready { param($r) ($r.Text -match $multi) } `
    -Expect ("client=MULTI(" + $f1.Id + "," + $f2.Id + ") 或该两个 pid 的另一种顺序") `
    -Actual { param($r) ([string](@($r.Text -split "`r?`n") | Where-Object { $_ -match "client=" } | Select-Object -First 1)) }
  Check "status prints MULTI with both pids" ($st.Text -match $multi) ("client=MULTI(" + $f1.Id + "," + $f2.Id + ") (alive)") $st
  $js = Invoke-Gate -GateArgs @("status", "--kind", "visual", "--json")
  Check "status --json carries the MULTI text" ($js.Text -match "MULTI") '"client":"MULTI(..,..) (alive)"' $js
} finally {
  Stop-FakeProcess $f1
  Stop-FakeProcess $f2
}
$rel = Invoke-Gate -GateArgs @("release", "--holder", "n17", "--kind", "visual", "--force")
Check "release --force ok" ($rel.Code -eq 0) "exit 0" $rel
End-Test

Write-Host ""
if ($script:BadChecks -eq 0) {
  Write-Host ("mcgate selftest: OK " + $script:Checks + "/" + $script:Checks + " checks passed (" + $script:Groups + "/" + $script:Groups + " test groups)")
  exit 0
}
Write-Host ("mcgate selftest: FAILED " + $script:BadChecks + " of " + $script:Checks + " checks failed, " + ($script:Groups - $script:BadGroups) + "/" + $script:Groups + " groups passed")
exit 1

} finally {
  $env:MCGATE_ROOT = $origRoot
  Remove-Item -LiteralPath $script:Base -Recurse -Force -ErrorAction SilentlyContinue
}
