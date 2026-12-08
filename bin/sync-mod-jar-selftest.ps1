# sync-mod-jar-selftest.ps1 -- sync-mod-jar.ps1 的自动验证（CI windows-selftest job 里跑）。
# 造 3 个假工区（2 份旧 jar、1 份新 jar）+ 1 个 build/libs 诱饵，断言：
#   真跑后 3 份 run/mods 全变成新 md5、诱饵一根毫毛没动、-DryRun 不写盘、-Target 越界被拒。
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

function New-FixtureFile([string]$path, [string]$content) {
    $dir = Split-Path -Parent $path
    if (-not [IO.Directory]::Exists($dir)) { [void][IO.Directory]::CreateDirectory($dir) }
    [IO.File]::WriteAllText($path, $content, (New-Object System.Text.UTF8Encoding($false)))
}

$script:Base = Join-Path ([IO.Path]::GetTempPath()) ('sync-mod-jar-selftest-' + [guid]::NewGuid().ToString('N'))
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
} finally {
    if ([IO.Directory]::Exists($script:Base)) {
        try { Remove-Item -LiteralPath $script:Base -Recurse -Force -ErrorAction SilentlyContinue } catch { }
    }
}

Write-Host ''
if ($script:BadChecks -eq 0) {
    Write-Host ('sync-mod-jar selftest: OK ' + $script:Checks + '/' + $script:Checks + ' checks passed (' + $script:Groups + '/' + $script:Groups + ' test groups)')
    exit 0
}
Write-Host ('sync-mod-jar selftest: FAILED ' + $script:BadChecks + ' of ' + $script:Checks + ' checks (' + $script:BadGroups.Count + '/' + $script:Groups + ' groups bad: ' + ($script:BadGroups -join ', ') + ')')
exit 1