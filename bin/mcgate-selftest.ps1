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
  # A visual slot without --run-dir is refused now (N1). The T-groups below check slot /
  # holder / renew / reclaim semantics, not that rule, so they opt out explicitly.
  elseif ($Kind -eq "visual") { $a += "--no-idle-check" }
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

# ---- N2: --no-idle-check is the documented escape hatch -------------------
Begin-Test "N2" "--no-idle-check lets a visual slot be created without a run dir"
$acq = Invoke-Gate -GateArgs @("acquire", "--holder", "n2", "--kind", "visual", "--hold", "5", "--timeout", "5", "--no-idle-check")
Check "--no-idle-check acquires" (($acq.Code -eq 0) -and ($acq.Text -match "ACQUIRED slot=visual-1")) "exit 0 and ACQUIRED slot=visual-1" $acq
Check "slot exists" (Test-Path -LiteralPath (Join-Path (Join-Path $root "visual-1") "owner.txt")) "visual-1/owner.txt present" $acq
Check "record marks idlecheck=0" ((Get-OwnerField $root "visual-1" "idlecheck") -eq "0") "idlecheck=0" $acq
Check "warns about the missing idle reclaim" ($acq.Text -match "slot created without idle reclaim") "WARNING: slot created without idle reclaim" $acq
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
  Start-Sleep -Milliseconds 800
  $withTest = Invoke-Gate -GateArgs @("status", "--kind", "visual")
  $c1 = Get-StatusCount $withTest.Text "mc clients running"
  $t1 = Get-StatusCount $withTest.Text "mc test JVMs running"
  Check "a GameTest JVM is not counted as a client" (($c1 -eq $c0) -and ($t1 -eq ($t0 + 1))) ("clients still " + $c0 + ", test JVMs " + ($t0 + 1)) $withTest
  $fakeClient = New-FakeJava "net.minecraft.client.main.Main"
  Start-Sleep -Milliseconds 800
  $withClient = Invoke-Gate -GateArgs @("status", "--kind", "visual")
  $c2 = Get-StatusCount $withClient.Text "mc clients running"
  $t2 = Get-StatusCount $withClient.Text "mc test JVMs running"
  Check "a client JVM is counted as a client" (($c2 -eq ($c0 + 1)) -and ($t2 -eq ($t0 + 1))) ("clients " + ($c0 + 1) + ", test JVMs " + ($t0 + 1)) $withClient
} finally {
  Stop-FakeProcess $fakeTest
  Stop-FakeProcess $fakeClient
}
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
