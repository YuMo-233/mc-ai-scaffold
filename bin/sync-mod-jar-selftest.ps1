# sync-mod-jar-selftest.ps1 -- sync-mod-jar.ps1 的自动验证（CI windows-selftest job 里跑）。
# 造 3 个假工区（2 份旧 jar、1 份新 jar）+ 1 个 build/libs 诱饵，断言：
#   真跑后 3 份 run/mods 全变成新 md5、诱饵一根毫毛没动、-DryRun 不写盘、-Target 越界被拒。
# S6 另外经 mcadb.cmd launch 验证三态：缺 jar 自动补齐 / jar 落后只 warn 不写盘 / 已最新什么都不说。
# 用法：powershell -NoProfile -ExecutionPolicy Bypass -File bin/sync-mod-jar-selftest.ps1
# 退出码：0 = 全过；1 = 有断言失败。
$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }

$script:Script = Join-Path $PSScriptRoot 'sync-mod-jar.ps1'
if (-not (Test-Path -LiteralPath $script:Script)) {
    [Console]::Error.WriteLine("sync-mod-jar selftest: 找不到 $script:Script")
    exit 1
}
$script:JarName = 'aiscaffold-1.0.0.jar'

$script:Checks = 0
$script:BadChecks = 0
$script:GChecks = 0
$script:GBad = 0
$script:Groups = 0
$script:BadGroups = New-Object System.Collections.ArrayList
$script:Cur = ''

function Begin-Test([string]$Name) {
    $script:Cur = $Name
    $script:Groups++
    $script:GChecks = 0
    $script:GBad = 0
    Write-Host ''
    Write-Host ('== ' + $Name)
}

function End-Test {
    if ($script:GBad -gt 0) { [void]$script:BadGroups.Add($script:Cur) }
}

function Check([string]$Name, [bool]$Ok, [string]$Detail = '') {
    $script:Checks++
    $script:GChecks++
    if ($Ok) {
        Write-Host ('  ok   ' + $Name)
        return
    }
    $script:BadChecks++
    $script:GBad++
    if ($Detail) { Write-Host ('  FAIL ' + $Name + '  [' + $Detail + ']') }
    else { Write-Host ('  FAIL ' + $Name) }
}

# 不用 Get-FileHash：Windows PowerShell 5.1 在某些 PSModulePath 下压根没有这个 cmdlet。
function Get-Md5Of([string]$path) {
    $fs = $null
    $md5 = $null
    try {
        $fs = [IO.File]::Open($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        $md5 = [Security.Cryptography.MD5]::Create()
        return [BitConverter]::ToString($md5.ComputeHash($fs)).Replace('-', '').ToLowerInvariant()
    } catch { return $null }
    finally {
        if ($md5) { $md5.Dispose() }
        if ($fs) { $fs.Dispose() }
    }
}

# 子进程跑真脚本：脚本结尾是 exit，必须另起进程，不然会把 selftest 自己也 exit 掉。
# 断言只看 ASCII 标记（summary / copied / refusing ...），中文只给人看，不参与判断。
function Invoke-Sync([string[]]$SyncArgs) {
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $script:Script @SyncArgs 2>&1
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $prev }
    $text = (@($out) | ForEach-Object { if ($null -eq $_) { '' } else { [string]$_ } }) -join "`n"
    return @{ Code = $code; Text = $text }
}

# mcadb.cmd 是 .cmd（自己会再拉一个 powershell 跑 payload），同样得走子进程；
# 断言只看 ASCII 标记（warn: / auto-sync: / --sync-jar / summary 数字），中文只给人看。
function Invoke-McadbLaunch([string]$Exe, [string]$Project) {
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = & $Exe 'launch' '--project' $Project '--no-gate' '--force' '--timeout' '2' 2>&1
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $prev }
    $text = (@($out) | ForEach-Object { if ($null -eq $_) { '' } else { [string]$_ } }) -join "`n"
    return @{ Code = $code; Text = $text }
}

function New-FixtureFile([string]$path, [string]$content) {
    $dir = Split-Path -Parent $path
    if (-not [IO.Directory]::Exists($dir)) { [void][IO.Directory]::CreateDirectory($dir) }
    [IO.File]::WriteAllText($path, $content, (New-Object System.Text.UTF8Encoding($false)))
}

$script:Base = Join-Path ([IO.Path]::GetTempPath()) ('sync-mod-jar-selftest-' + [guid]::NewGuid().ToString('N'))
$script:LBase = $null
$oldText = 'OLD-JAR-PAYLOAD'
$newText = 'NEW-JAR-PAYLOAD-v2'
$decoyText = 'DECOY-BUILD-OUTPUT'
$oldMd5 = $null
$newMd5 = $null
$decoyMd5 = $null
$ws1 = Join-Path $script:Base 'ws1/run/mods/aiscaffold-1.0.0.jar'
$ws2 = Join-Path $script:Base 'ws2/run/mods/aiscaffold-1.0.0.jar'
$ws3 = Join-Path $script:Base 'ws3/run/mods/aiscaffold-1.0.0.jar'
$decoy = Join-Path $script:Base 'ws1/build/libs/aiscaffold-1.0.0.jar'
$newJar = Join-Path $script:Base 'dist/aiscaffold-1.0.0.jar'

try {
    New-FixtureFile $ws1 $oldText
    New-FixtureFile $ws2 $oldText
    New-FixtureFile $ws3 $newText
    New-FixtureFile $decoy $decoyText
    New-FixtureFile $newJar $newText
    $oldMd5 = Get-Md5Of $ws1
    $newMd5 = Get-Md5Of $newJar
    $decoyMd5 = Get-Md5Of $decoy

    # ---- S0) 夹具自检：新旧必须真的不同，否则后面全绿也没意义
    Begin-Test 'S0 fixture'
    Check 'new jar md5 readable' ($null -ne $newMd5) ''
    Check 'old jar md5 readable' ($null -ne $oldMd5) ''
    Check 'fixture old != new' ($oldMd5 -ne $newMd5) ("old=$oldMd5 new=$newMd5")
    Check 'ws3 starts at new md5' ((Get-Md5Of $ws3) -eq $newMd5) ''
    Check 'decoy is a build/libs jar' ($decoy.Contains('build\libs') -or $decoy.Contains('build/libs')) $decoy
    End-Test

    # ---- S1) -DryRun 只打印不写盘
    Begin-Test 'S1 dry-run'
    $r = Invoke-Sync @('-Jar', $newJar, '-Root', $script:Base, '-DryRun')
    Check 'exit 0' ($r.Code -eq 0) ("code=" + $r.Code)
    Check 'sees 3 targets' ($r.Text -match 'summary: targets=3') ''
    Check '2 jars would be copied' ($r.Text -match 'would=2') ''
    Check '1 jar already same' ($r.Text -match 'same=1') ''
    Check 'ws1 untouched' ((Get-Md5Of $ws1) -eq $oldMd5) ''
    Check 'ws2 untouched' ((Get-Md5Of $ws2) -eq $oldMd5) ''
    Check 'ws3 untouched' ((Get-Md5Of $ws3) -eq $newMd5) ''
    Check 'decoy untouched' ((Get-Md5Of $decoy) -eq $decoyMd5) ''
    End-Test

    # ---- S2) 真跑：3 份 run/mods 全对齐，诱饵不动
    Begin-Test 'S2 real sync'
    $r = Invoke-Sync @('-Jar', $newJar, '-Root', $script:Base)
    Check 'exit 0' ($r.Code -eq 0) ("code=" + $r.Code)
    Check 'copied=2' ($r.Text -match 'copied=2') ''
    Check 'failed=0' ($r.Text -match 'failed=0') ''
    Check 'ws1 now new' ((Get-Md5Of $ws1) -eq $newMd5) ''
    Check 'ws2 now new' ((Get-Md5Of $ws2) -eq $newMd5) ''
    Check 'ws3 still new' ((Get-Md5Of $ws3) -eq $newMd5) ''
    Check 'decoy untouched' ((Get-Md5Of $decoy) -eq $decoyMd5) ("md5=" + (Get-Md5Of $decoy))
    End-Test

    # ---- S3) 再跑一次：幂等，不重复复制
    Begin-Test 'S3 idempotent rerun'
    $r = Invoke-Sync @('-Jar', $newJar, '-Root', $script:Base)
    Check 'exit 0' ($r.Code -eq 0) ("code=" + $r.Code)
    Check 'copied=0' ($r.Text -match 'copied=0') ''
    Check 'same=3' ($r.Text -match 'same=3') ''
    Check 'no target line says copied' (-not ($r.Text -match '  copied\s*$')) ''
    End-Test

    # ---- S4) -Target：越界拒绝 + 缺文件新建
    Begin-Test 'S4 -Target'
    $r = Invoke-Sync @('-Jar', $newJar, '-Target', $decoy)
    Check 'build/libs target refused (exit 1)' ($r.Code -eq 1) ("code=" + $r.Code)
    Check 'refusal message' ($r.Text -match 'refusing to touch a path outside') ''
    Check 'decoy untouched after refusal' ((Get-Md5Of $decoy) -eq $decoyMd5) ''
    $fresh = Join-Path $script:Base 'ws4/run/mods/aiscaffold-1.0.0.jar'
    $r = Invoke-Sync @('-Jar', $newJar, '-Target', $fresh)
    Check 'missing target created (exit 0)' ($r.Code -eq 0) ("code=" + $r.Code)
    Check 'created=1' ($r.Text -match 'created=1') ''
    Check 'created file exists' ([IO.File]::Exists($fresh)) ''
    Check 'created file has new md5' ((Get-Md5Of $fresh) -eq $newMd5) ''
    End-Test

    # ---- S5) 边界：没有目标 / 权威 jar 不存在
    Begin-Test 'S5 edges'
    $empty = Join-Path $script:Base 'empty'
    if (-not [IO.Directory]::Exists($empty)) { [void][IO.Directory]::CreateDirectory($empty) }
    $r = Invoke-Sync @('-Jar', $newJar, '-Root', $empty)
    Check 'no targets -> exit 0' ($r.Code -eq 0) ("code=" + $r.Code)
    Check 'says no target jars found' ($r.Text -match 'no target jars found') ''
    $decoyRoot = Join-Path $script:Base 'decoyonly'
    New-FixtureFile (Join-Path $decoyRoot 'build/libs/aiscaffold-1.0.0.jar') $decoyText
    $r = Invoke-Sync @('-Jar', $newJar, '-Root', $decoyRoot)
    Check 'build/libs only -> no targets, exit 0' ($r.Code -eq 0 -and $r.Text -match 'no target jars found') ("code=" + $r.Code)
    Check 'decoy in decoyonly untouched' ((Get-Md5Of (Join-Path $decoyRoot 'build/libs/aiscaffold-1.0.0.jar')) -eq $decoyMd5) ''
    $r = Invoke-Sync @('-Jar', (Join-Path $script:Base 'nope.jar'), '-Root', $script:Base)
    Check 'missing authoritative jar -> exit 1' ($r.Code -eq 1) ("code=" + $r.Code)
    Check 'says authoritative jar not found' ($r.Text -match 'authoritative jar not found') ''
    End-Test
    # ---- S6) mcadb launch 不带 --sync-jar 的三态：
    #   缺 jar -> 自动补齐；jar 落后 -> 只 warn 不写盘；jar 已最新 -> 两行提示都不出；
    #   另加「找不到权威 jar -> 什么都不做」。假工区只有 stub gradlew，客户端永远起不来，
    #   所以每次都按 5（没就绪）收尾——断言里写死 5，是为了让「launch 还会照常往下走」这件事也被盯住。
    Begin-Test 'S6 mcadb launch jar freshness'
    $script:LBase = Join-Path ([IO.Path]::GetTempPath()) ('sync-mod-jar-launch-' + [guid]::NewGuid().ToString('N'))
    $fakeBin = Join-Path $script:LBase 'fakebin'
    # 第二个假 bin 埋深一层：权威 jar 按「脚本目录上一级/build/libs」解析，深一层就没有权威 jar
    $norepoBin = Join-Path $script:LBase 'norepo/fakebin'
    foreach ($d in @($fakeBin, $norepoBin)) { [void][IO.Directory]::CreateDirectory($d) }
    foreach ($b in @($fakeBin, $norepoBin)) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'mcadb.cmd') -Destination (Join-Path $b 'mcadb.cmd') -Force
        Copy-Item -LiteralPath $script:Script -Destination (Join-Path $b 'sync-mod-jar.ps1') -Force
    }
    $authJar = Join-Path $script:LBase 'build/libs/aiscaffold-1.0.0.jar'
    New-FixtureFile $authJar $newText
    $authMd5 = Get-Md5Of $authJar
    Check 'authoritative jar readable' ($null -ne $authMd5) ''
    Check 'no authoritative jar next to the deep fake bin' (-not [IO.File]::Exists((Join-Path $script:LBase 'norepo/build/libs/aiscaffold-1.0.0.jar'))) ''

    $pA = Join-Path $script:LBase 'wsA'
    $pB = Join-Path $script:LBase 'wsB'
    $pC = Join-Path $script:LBase 'wsC'
    $pD = Join-Path $script:LBase 'wsD'
    $wsA = Join-Path $pA 'run/mods/aiscaffold-1.0.0.jar'
    $wsB = Join-Path $pB 'run/mods/aiscaffold-1.0.0.jar'
    $wsC = Join-Path $pC 'run/mods/aiscaffold-1.0.0.jar'
    $wsD = Join-Path $pD 'run/mods/aiscaffold-1.0.0.jar'
    New-FixtureFile $wsA $oldText
    New-FixtureFile $wsC $newText
    New-FixtureFile $wsD $oldText
    [void][IO.Directory]::CreateDirectory((Join-Path $pB 'run/mods'))
    # wsA 里放一份 build/libs 诱饵：证明 launch 这条路也只认 run/mods
    $wsADecoy = Join-Path $pA 'build/libs/aiscaffold-1.0.0.jar'
    New-FixtureFile $wsADecoy $decoyText
    foreach ($w in @($pA, $pB, $pC, $pD)) {
        New-FixtureFile (Join-Path $w 'gradlew.bat') "@echo off`r`nrem stub gradlew: never starts a client`r`n"
    }
    $oldL = Get-Md5Of $wsA
    Check 'launch fixture: workspace jar != authoritative' ($oldL -ne $authMd5) ("old=$oldL auth=$authMd5")

    $mcadb = Join-Path $fakeBin 'mcadb.cmd'
    $mcadbNoAuth = Join-Path $norepoBin 'mcadb.cmd'

    # A) jar 落后：只 warn，不覆盖
    $rA = Invoke-McadbLaunch $mcadb $pA
    Check 'A stale: exit 5 (stub client never ready)' ($rA.Code -eq 5) ("code=" + $rA.Code)
    Check 'A stale: warn line printed' ($rA.Text -match 'warn:') ''
    Check 'A stale: warn carries workspace md5' ($rA.Text -match ('jar md5=' + $oldL)) ''
    Check 'A stale: warn carries authoritative md5' ($rA.Text -match $authMd5) ''
    Check 'A stale: warn points at --sync-jar' ($rA.Text -match '--sync-jar') ''
    Check 'A stale: no auto-sync' (-not ($rA.Text -match 'auto-sync:')) ''
    Check 'A stale: jar NOT overwritten' ((Get-Md5Of $wsA) -eq $oldL) ("md5=" + (Get-Md5Of $wsA))
    Check 'A stale: build/libs decoy untouched' ((Get-Md5Of $wsADecoy) -eq $decoyMd5) ''

    # B) 缺 jar：自动补齐一次
    $rB = Invoke-McadbLaunch $mcadb $pB
    Check 'B missing: exit 5 (stub client never ready)' ($rB.Code -eq 5) ("code=" + $rB.Code)
    Check 'B missing: jar created' ([IO.File]::Exists($wsB)) ''
    Check 'B missing: jar at authoritative md5' ((Get-Md5Of $wsB) -eq $authMd5) ("md5=" + (Get-Md5Of $wsB))
    Check 'B missing: auto-sync line printed' ($rB.Text -match 'auto-sync:') ''
    Check 'B missing: auto-sync carries md5' ($rB.Text -match ('auto-sync:.*' + $authMd5)) ''
    Check 'B missing: sync reported created=1' ($rB.Text -match 'created=1') ''
    Check 'B missing: no warn line' (-not ($rB.Text -match 'warn:')) ''

    # C) 已是最新：一个字都不打
    $rC = Invoke-McadbLaunch $mcadb $pC
    Check 'C fresh: exit 5 (stub client never ready)' ($rC.Code -eq 5) ("code=" + $rC.Code)
    Check 'C fresh: no auto-sync' (-not ($rC.Text -match 'auto-sync:')) ''
    Check 'C fresh: no warn' (-not ($rC.Text -match 'warn:')) ''
    Check 'C fresh: jar untouched' ((Get-Md5Of $wsC) -eq $authMd5) ''

    # D) 找不到权威 jar：退回改动前的行为，照常启动、什么都不做
    $rD = Invoke-McadbLaunch $mcadbNoAuth $pD
    Check 'D no auth: exit 5 (still launches)' ($rD.Code -eq 5) ("code=" + $rD.Code)
    Check 'D no auth: no auto-sync' (-not ($rD.Text -match 'auto-sync:')) ''
    Check 'D no auth: no warn' (-not ($rD.Text -match 'warn:')) ''
    Check 'D no auth: stale jar untouched' ((Get-Md5Of $wsD) -eq $oldL) ("md5=" + (Get-Md5Of $wsD))

    Check 'authoritative jar (build/libs) untouched' ((Get-Md5Of $authJar) -eq $authMd5) ''
    End-Test
} finally {
    foreach ($b in @($script:Base, $script:LBase)) {
        if ($b -and [IO.Directory]::Exists($b)) {
            try { Remove-Item -LiteralPath $b -Recurse -Force -ErrorAction SilentlyContinue } catch { }
        }
    }
}

Write-Host ''
if ($script:BadChecks -eq 0) {
    Write-Host ('sync-mod-jar selftest: OK ' + $script:Checks + '/' + $script:Checks + ' checks passed (' + $script:Groups + '/' + $script:Groups + ' test groups)')
    exit 0
}
Write-Host ('sync-mod-jar selftest: FAILED ' + $script:BadChecks + ' of ' + $script:Checks + ' checks (' + $script:BadGroups.Count + '/' + $script:Groups + ' groups bad: ' + ($script:BadGroups -join ', ') + ')')
exit 1