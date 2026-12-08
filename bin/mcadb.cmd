@echo off
rem =====================================================================
rem  mcadb - AI Scaffold command line client (adb style)
rem  Single-file polyglot: ASCII cmd bootstrap + UTF-8 PowerShell tail.
rem  Zero build, zero dependency. Requires Windows 10+ (curl.exe built in).
rem =====================================================================
chcp 65001 >nul
setlocal
set "PS1=%TEMP%\mcadb_%RANDOM%%RANDOM%.ps1"
rem NOTE: every line above the PSCODE marker must stay pure ASCII, and no comment
rem may repeat that marker literally (the extractor takes the first hit). cmd
rem re-reads this file by byte offset, so non-ASCII bytes in the bootstrap make
rem it resume at the wrong offset and execute fragments of the PowerShell tail.
rem The payload runs from %TEMP%, so $PSScriptRoot is the temp dir; %~dp0 is
rem handed over here so Find-Mcgate can look next to this .cmd first.
set "MCADB_SELF_DIR=%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$f=[IO.File]::ReadAllText('%~f0',[Text.Encoding]::UTF8);$m='###PS'+'CODE###';$i=$f.IndexOf($m);[IO.File]::WriteAllText('%PS1%',$f.Substring($i+$m.Length),(New-Object Text.UTF8Encoding $true))"
if errorlevel 1 (
  echo mcadb: failed to extract PowerShell payload
  if exist "%PS1%" del "%PS1%" 2>nul
  exit /b 2
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%PS1%" %*
set "EC=%errorlevel%"
del "%PS1%" 2>nul
rem Double-click (no args) would close the window before the help can be read.
rem Only pause when the window would actually vanish: stdin must be a real
rem console. Piped/redirected invocations (scripts, "| head", CI) skip it.
if "%~1"=="" (
  powershell -NoProfile -Command "if([Console]::IsInputRedirected){exit 1}else{exit 0}"
  if not errorlevel 1 pause
)
exit /b %EC%
###PSCODE###

# =====================================================================
#  mcadb PowerShell core (UTF-8, written with BOM by the cmd bootstrap)
# =====================================================================
$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }

$script:Token   = $env:AISCAFFOLD_TOKEN
$script:Port    = 0
$script:OutFile = $null
$script:RegPath = $null
# 客户端加载的那份 jar 的名字。run/mods 里是它，权威 jar（build/libs）也叫它。
$script:ModJarName = 'aiscaffold-1.0.0.jar'

function Err([string]$m) { [Console]::Error.WriteLine($m) }

function Show-Help {
    $lines = @(
        'mcadb - AI Scaffold 命令行客户端（adb 风格）',
        '',
        '用法:',
        '  mcadb devices                            列出所有实例',
        '  mcadb [-s <id>] status                    查看状态 (GET /api/state)',
        '  mcadb [-s <id>] functions                 列出函数 (GET /api/functions)',
        '  mcadb [-s <id>] call <fn> [json|k=v ...]  调用函数 (POST /api/call)',
        '  mcadb [-s <id>] command <text ...>        直通指令 (POST /api/clientcommand)',
        '  mcadb [-s <id>] shot [-o <file>]          截图 PNG (GET /api/screen/shot)',
        '  mcadb [-s <id>] ui                        当前界面 (GET /api/screen/ui)',
        '  mcadb [-s <id>] control [ai|human]        读/写接管状态 (GET|POST /api/control)',
        '  mcadb launch [--project <目录>] [--port <n>]  拿窗口槽并起客户端（详见 mcadb launch --help）',
        '  mcadb launch [--sync-jar <jar>]           启动前把本工区 run/mods 里的 jar 对齐到 <jar>（只复制不构建）',
        '  mcadb stop [--project <目录>] [--port <n>]    停掉 launch 起的客户端并还槽（详见 mcadb stop --help）',
        '',
        '选项:',
        '  -s, --serial <id>   指定实例（单实例可省略，多实例必须指定）',
        '  -o, --out <file>    截图保存路径（shot 专用）',
        '  -t, --token <tok>   HTTP token（默认取 AISCAFFOLD_TOKEN 环境变量）',
        '  -h, --help          显示本帮助',
        '',
        '说明:',
        '  - 用 --sync-jar 可以把 jar 对齐到指定路径；不带这个开关时 launch 不会覆盖已有 jar，',
        '    但新工区 run/mods 缺 jar 会自动补齐一次（打一行 auto-sync），jar 落后只打一行',
        '    warn、不动手。批量分发用 bin/sync-mod-jar.ps1，规则见 docs/mod-jar-distribution.md。',
        '',
        '退出码: 0 成功 / 1 参数错误 / 2 连不上 / 3 服务端 ok:false',
        '',
        '注册表: %APPDATA%\aiscaffold\instances.json（可用 AISCAFFOLD_HOME 覆盖）',
        '只连接 127.0.0.1，不对外暴露。'
    )
    foreach ($l in $lines) { [Console]::Out.WriteLine($l) }
}

function Get-RegPath {
    if ($script:RegPath) { return $script:RegPath }
    $baseDir = $env:AISCAFFOLD_HOME
    if (-not $baseDir) {
        $ad = $env:APPDATA
        if (-not $ad) { $ad = Join-Path $env:USERPROFILE 'AppData\Roaming' }
        $baseDir = Join-Path $ad 'aiscaffold'
    }
    $script:RegPath = Join-Path $baseDir 'instances.json'
    return $script:RegPath
}

function Get-Instances {
    $path = Get-RegPath
    if (-not (Test-Path -LiteralPath $path)) { return @() }
    $raw = $null
    try { $raw = [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8) }
    catch { try { $raw = [IO.File]::ReadAllText($path) } catch { return @() } }
    if ([string]::IsNullOrWhiteSpace($raw)) { return @() }
    try { $data = $raw | ConvertFrom-Json } catch { return @() }
    if ($data -is [array]) { return @($data) }
    if ($data.PSObject.Properties.Name -contains 'instances') { return @($data.instances) }
    return @($data)
}

function Out-Json($obj) {
    $s = $obj | ConvertTo-Json -Depth 30
    # PowerShell 5.1 escapes non-ASCII as \uXXXX; restore real characters.
    $s = [regex]::Replace($s, '\\u([0-9a-fA-F]{4})', { param($m) [char][int]('0x' + $m.Groups[1].Value) })
    [Console]::Out.WriteLine($s)
}

function Handle-Response([string]$raw) {
    if ([string]::IsNullOrWhiteSpace($raw)) {
        Err 'mcadb: 服务端返回空响应'
        exit 2
    }
    $obj = $null
    try { $obj = $raw | ConvertFrom-Json } catch { $obj = $null }
    if ($null -ne $obj) {
        Out-Json $obj
        if ($obj.PSObject.Properties.Name -contains 'ok' -and $obj.ok -eq $false) { exit 3 }
    } else {
        [Console]::Out.WriteLine($raw)
    }
    exit 0
}

function Invoke-Api([string]$Method, [string]$Path, [string]$BodyJson) {
    $url = "http://127.0.0.1:$($script:Port)$Path"
    $curlArgs = @('-s', '-S', '--max-time', '30')
    if ($script:Token) { $curlArgs += @('-H', "X-Scaffold-Token: $($script:Token)") }
    $tmp = $null
    if ($BodyJson) {
        $tmp = [IO.Path]::GetTempFileName()
        [IO.File]::WriteAllText($tmp, $BodyJson, (New-Object Text.UTF8Encoding($false)))
        $curlArgs += @('-H', 'Content-Type: application/json', '--data-binary', "@$tmp")
    }
    $curlArgs += $url
    try {
        $prev = $ErrorActionPreference
        $ErrorActionPreference = 'SilentlyContinue'
        try {
            $lines = & curl.exe @curlArgs 2>$null
            $code = $LASTEXITCODE
        } finally { $ErrorActionPreference = $prev }
        if ($code -ne 0) {
            Err "mcadb: 连不上 $url (curl 退出码 $code)"
            exit 2
        }
        return ($lines -join "`n")
    } finally {
        if ($tmp) { Remove-Item -LiteralPath $tmp -ErrorAction SilentlyContinue }
    }
}

function Resolve-Instance([string]$WantId) {
    $list = @(Get-Instances)
    if ($list.Count -eq 0) {
        Err '没有运行中的实例'
        exit 2
    }
    if ($WantId) {
        $hit = @($list | Where-Object { [string]$_.id -eq $WantId })
        if ($hit.Count -eq 0) {
            Err "找不到实例: $WantId"
            [Console]::Out.WriteLine('候选:')
            foreach ($e in $list) { [Console]::Out.WriteLine("  $($e.id)  (port=$($e.port), side=$($e.side))") }
            exit 1
        }
        return $hit[0]
    }
    if ($list.Count -gt 1) {
        Err '检测到多个实例，请用 -s <id> 指定'
        [Console]::Out.WriteLine('候选:')
        foreach ($e in $list) { [Console]::Out.WriteLine("  $($e.id)  (port=$($e.port), side=$($e.side))") }
        exit 1
    }
    return $list[0]
}

# =====================================================================
#  mcadb launch / mcadb stop
# =====================================================================
#  为什么要这么写：
#   - ./gradlew runClient -Dxxx 只进 Gradle 自己的 JVM，进不了 Minecraft 客户端 JVM；
#     唯一不依赖 Gradle 的传参方式就是改 run/config/aiscaffold-common.toml 的 [http] port。
#   - 全机只有一个 visual 窗口槽；launch 先拿槽再起客户端，槽被占就排队/超时退出，
#     绝不在别人跑客户端时再起第二个。
#   - stop 只按启动记录里的精确 PID 杀，且复核命令行含 net.minecraft.client.main.Main；
#     不做任何命令行模糊匹配批量杀进程。
# =====================================================================

function Show-LaunchHelp {
    $lines = @(
        'mcadb launch - 拿窗口槽并启动 Minecraft 客户端（一条指令，起来就占住槽）',
        '',
        '用法:',
        '  mcadb launch [--project <目录>] [--port <n>] [--hold <分钟>]',
        '               [--timeout <秒>] [--gate <mcgate.cmd>] [--wait]',
        '               [--no-gate --gate-holder <名字>] [--force]',
        '               [--sync-jar <jar>]',
        '',
        '选项:',
        '  --project <dir>    Gradle 项目目录（省略时从当前目录向上找 gradlew.bat + build.gradle）',
        '  --port <n>         客户端 HTTP 端口，写进 <project>/run/config/aiscaffold-common.toml',
        '  --hold <分钟>      窗口槽最长占用分钟数（默认 180）',
        '  --timeout <秒>     等窗口槽超时（默认 600）与等客户端就绪超时（默认 900）',
        '  --no-gate          不拿窗口槽直接启动，但必须先证明槽真的是你的：',
        '                     必须配 --gate-holder <名字>（mcgate verify 通过才放行）',
        '  --gate-holder <n>  已经持有的窗口槽 holder 名字（配合 --no-gate 使用）',
        '  --force            危险：绕过唯一客户端保护（有别的客户端也照起）和 --no-gate 校验',
        '  --gate <path>      指定 mcgate.cmd 路径（优先于 MCGATE_CMD / mcadb.json / PATH）',
        '  --wait             前台守着：每 20 分钟 mcgate renew，客户端退出后 mcgate release',
        '  --sync-jar <jar>   启动前把本工区 run/mods/aiscaffold-1.0.0.jar 对齐到 <jar>：',
        '                     只复制、绝不重新构建（rebuild 慢几分钟还会和 Gradle daemon 打架）；',
        '                     工区里还没有这个 jar 就新建；复制失败就退 1、一个客户端都不起',
        '',
        '默认行为（后台）：确认全机没有别的客户端 -> 拿到槽 -> 起 gradlew runClient ->',
        '等到 /api/health 返回 "ok":true -> 把真实客户端 PID 写进槽 -> 打印',
        '{"ok":true,"already":false,"serial":"...","port":...,"pid":...}，客户端继续在后台跑。',
        '',
        '不带 --sync-jar 时（默认行为，都在拿槽之前，只读不写已有 jar）：',
        '  - 新工区 run/mods 里还没有 jar、而权威 jar（和 sync-mod-jar.ps1 同仓库的 build/libs/',
        '    aiscaffold-1.0.0.jar）存在：自动对齐一次，打印',
        '    auto-sync: 新工区 run/mods 缺 jar，已对齐到 <md5>；补不上就退 1，',
        '    不起一个没加载 mod 的客户端。权威 jar 不存在就退回改动前的行为：照常启动、什么都不做。',
        '  - jar 已存在但 md5 和权威 jar 不同：只打一行',
        '    warn: 本工区 run/mods 的 jar md5=<x>，权威 jar 是 <y>（main <sha>）；要对齐就加 --sync-jar',
        '    绝不自动覆盖（有人可能是故意锁旧版）。想对齐就显式加 --sync-jar。',
        '  - 两条都不满足：一个字都不打；也不记录「上次用的是哪个 jar」。',
        '  判断「我这台是不是最新」只能比 md5（见 docs/mod-jar-distribution.md）。',
        '',
        '默认就是「有别的客户端就拒绝」：扫描所有 java 进程，只要有一个开着窗口的 Minecraft',
        '客户端且不是本项目的，直接退出 6，不拿槽也不起客户端。',
        '',
        '退出码: 0 成功 / 1 参数错误或找不到项目（含 --sync-jar 失败、新工区自动补 jar 失败） / 4 窗口槽被占 / 5 客户端没就绪 /',
        '        6 已有别的客户端在跑，或 --no-gate 校验不通过',
        '启动记录: <project>/run/.mcadb-launch.json（stop 据此精确 PID 收尾）'
    )
    foreach ($l in $lines) { [Console]::Out.WriteLine($l) }
}

function Show-StopHelp {
    $lines = @(
        'mcadb stop - 停掉 mcadb launch 起的客户端并还窗口槽（只杀启动记录里的精确 PID）',
        '',
        '用法:',
        '  mcadb stop [--project <目录>] [--port <n>] [--keep-gate]',
        '',
        '选项:',
        '  --project <dir>    Gradle 项目目录（省略时从当前目录向上找 gradlew.bat + build.gradle）',
        '  --port <n>         启动记录里的端口（多条记录时用来挑；仅一条时可省略）',
        '  --keep-gate        只杀客户端，不释放窗口槽',
        '',
        '只杀「启动记录里的 PID 且命令行含 net.minecraft.client.main.Main」的进程；',
        '不满足（进程已死 / PID 被复用）时只删记录并还槽，不动任何进程。',
        '',
        '退出码: 0 成功或记录已失效 / 1 没有启动记录或参数错误'
    )
    foreach ($l in $lines) { [Console]::Out.WriteLine($l) }
}

# ---- 路径 / 进程 / HTTP 小工具 ---------------------------------------

function Get-FullPath([string]$p) {
    if ([string]::IsNullOrWhiteSpace($p)) { return $null }
    try {
        $q = $p.Trim().Trim('"')
        if ($q -match '^~') { $q = $q -replace '^~', [regex]::Escape($env:USERPROFILE) }
        return [IO.Path]::GetFullPath([Environment]::ExpandEnvironmentVariables($q))
    } catch { return $null }
}

function Resolve-ProjectDir([string]$Given) {
    if (-not [string]::IsNullOrWhiteSpace($Given)) {
        $p = Get-FullPath $Given
        if (-not $p) { Err "mcadb: 无效的 --project 路径: $Given"; exit 1 }
        if (-not (Test-Path -LiteralPath $p)) { Err "mcadb: 目录不存在: $p"; exit 1 }
        return $p
    }
    $start = (Get-Location).Path
    $cur = $start
    while ($true) {
        if ((Test-Path -LiteralPath (Join-Path $cur 'gradlew.bat')) -and
            (Test-Path -LiteralPath (Join-Path $cur 'build.gradle'))) { return $cur }
        $parent = Split-Path -Parent $cur
        if (-not $parent -or $parent -eq $cur) { break }
        $cur = $parent
    }
    Err "not a gradle project: $start"
    exit 1
}

function Test-ProcessAlive([int]$ProcId) {
    if ($ProcId -le 0) { return $false }
    try { $null = Get-Process -Id $ProcId -ErrorAction Stop; return $true } catch { return $false }
}

function Get-ProcessCommandLine([int]$ProcId) {
    try {
        $p = Get-CimInstance Win32_Process -Filter "ProcessId=$ProcId" -ErrorAction Stop
        if ($p -and $p.CommandLine) { return [string]$p.CommandLine }
    } catch { }
    return ''
}

function Test-Health([int]$Port) {
    if ($Port -lt 1 -or $Port -gt 65535) { return $false }
    $curlArgs = @('-s', '-S', '--max-time', '3')
    if ($script:Token) { $curlArgs += @('-H', "X-Scaffold-Token: $($script:Token)") }
    $curlArgs += "http://127.0.0.1:$Port/api/health"
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'SilentlyContinue'
    try {
        $out = & curl.exe @curlArgs 2>$null
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $prev }
    if ($code -ne 0 -or $null -eq $out) { return $false }
    $body = ($out -join "`n")
    if ([string]::IsNullOrWhiteSpace($body)) { return $false }
    try { $obj = $body | ConvertFrom-Json } catch { return $false }
    if ($null -eq $obj) { return $false }
    if (-not ($obj.PSObject.Properties.Name -contains 'ok')) { return $false }
    return ($obj.ok -eq $true)
}

function ConvertTo-PortNumber([string]$s, [string]$who) {
    $n = 0
    if (-not [int]::TryParse($s, [ref]$n) -or $n -lt 1 -or $n -gt 65535) {
        Err "${who}: 端口必须是 1-65535 的整数（收到 '$s'）"
        exit 1
    }
    return $n
}

# ---- 配置文件读写（只碰 [http] 段的那几行） --------------------------

function Read-TextFile {
    param([string]$Path)
    $res = [PSCustomObject]@{ Exists = $false; Bom = $false; Text = '' }
    if (-not (Test-Path -LiteralPath $Path)) { return $res }
    $bytes = [IO.File]::ReadAllBytes($Path)
    $res.Exists = $true
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        $res.Bom = $true
        $res.Text = [Text.Encoding]::UTF8.GetString($bytes, 3, $bytes.Length - 3)
    } elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) {
        $res.Text = [Text.Encoding]::Unicode.GetString($bytes, 2, $bytes.Length - 2)
    } elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF) {
        $res.Text = [Text.Encoding]::BigEndianUnicode.GetString($bytes, 2, $bytes.Length - 2)
    } else {
        $res.Text = [Text.Encoding]::UTF8.GetString($bytes)
    }
    return $res
}

function Write-TextFileAtomic {
    param([string]$Path, [string]$Text, [bool]$Bom = $false)
    $dir = [IO.Path]::GetDirectoryName($Path)
    if (-not [IO.Directory]::Exists($dir)) { [IO.Directory]::CreateDirectory($dir) | Out-Null }
    $enc = New-Object Text.UTF8Encoding($Bom)
    $tmp = [IO.Path]::Combine($dir, ('.tmp-' + [guid]::NewGuid().ToString('N') + '.tmp'))
    [IO.File]::WriteAllText($tmp, $Text, $enc)
    if ([IO.File]::Exists($Path)) { [IO.File]::Delete($Path) }
    [IO.File]::Move($tmp, $Path)
}

function Split-KeepEol([string]$Text) {
    $items = @()
    if ([string]::IsNullOrEmpty($Text)) { return @() }
    foreach ($m in [regex]::Matches($Text, '[^\r\n]*(?:\r\n|\n|\r)?')) {
        if ($m.Length -eq 0) { continue }
        $items += $m.Value
    }
    return $items
}

function Get-LineBody([string]$piece) {
    return ($piece -replace '(\r\n|\n|\r)$', '')
}

function Get-ConfigString([string]$Path, [string]$Key) {
    $info = Read-TextFile $Path
    if (-not $info.Exists) { return $null }
    $inHttp = $false
    $pat = '^\s*' + [regex]::Escape($Key) + '\s*=\s*(.*)$'
    foreach ($piece in @(Split-KeepEol $info.Text)) {
        $body = Get-LineBody $piece
        if ($body -match '^\s*\[([^\]]+)\]') { $inHttp = ($Matches[1].Trim() -eq 'http'); continue }
        if ($inHttp -and $body -match $pat) {
            $v = $Matches[1].Trim()
            if ($v.Length -ge 2 -and $v.StartsWith('"') -and $v.EndsWith('"')) { $v = $v.Substring(1, $v.Length - 2) }
            return $v
        }
    }
    return $null
}
function Get-ConfigPort([string]$Path) {
    $info = Read-TextFile $Path
    if (-not $info.Exists) { return $null }
    $inHttp = $false
    foreach ($piece in @(Split-KeepEol $info.Text)) {
        $body = Get-LineBody $piece
        if ($body -match '^\s*\[([^\]]+)\]') {
            $inHttp = ($Matches[1].Trim() -eq 'http')
            continue
        }
        if ($inHttp -and $body -match '^\s*port\s*=\s*([0-9]+)') { return [int]$Matches[1] }
    }
    return $null
}

function Replace-TomlValue([string]$piece, [string]$key, [string]$value) {
    $body = Get-LineBody $piece
    $eol = $piece.Substring($body.Length)
    $m = [regex]::Match($body, '^(?<pre>\s*' + [regex]::Escape($key) + '\s*=\s*)(?<val>[^#\r\n]*?)(?<post>\s*(?:#.*)?)$')
    if (-not $m.Success) { return $piece }
    if ($m.Groups['val'].Value.Trim() -eq $value) { return $piece }
    return $m.Groups['pre'].Value + $value + $m.Groups['post'].Value + $eol
}

function Set-ConfigPort([string]$Path, [int]$Port) {
    $info = Read-TextFile $Path
    $eol = "`r`n"
    if ($info.Exists) {
        if ($info.Text.Contains("`r`n")) { $eol = "`r`n" }
        elseif ($info.Text.Contains("`n")) { $eol = "`n" }
        elseif ($info.Text.Contains("`r")) { $eol = "`r" }
    }
    if (-not $info.Exists) {
        $text = '[http]' + $eol + 'enabled = true' + $eol + 'port = ' + $Port + $eol
        Write-TextFileAtomic -Path $Path -Text $text -Bom $false
        return
    }
    $pieces = @(Split-KeepEol $info.Text)
    $httpHeader = -1; $portIdx = -1; $enabledIdx = -1; $inHttp = $false
    for ($k = 0; $k -lt $pieces.Count; $k++) {
        $body = Get-LineBody $pieces[$k]
        if ($body -match '^\s*\[([^\]]+)\]') {
            $inHttp = ($Matches[1].Trim() -eq 'http')
            if ($inHttp) { $httpHeader = $k }
            continue
        }
        if (-not $inHttp) { continue }
        if ($portIdx -lt 0 -and $body -match '^\s*port\s*=') { $portIdx = $k; continue }
        if ($enabledIdx -lt 0 -and $body -match '^\s*enabled\s*=') { $enabledIdx = $k; continue }
    }
    if ($httpHeader -lt 0) {
        # 没有 [http] 段：整份文件一字不动，只在尾部追加一个新段
        $textOut = $info.Text
        if ($textOut.Length -gt 0 -and -not ($textOut.EndsWith("`r`n") -or $textOut.EndsWith("`n") -or $textOut.EndsWith("`r"))) { $textOut += $eol }
        if ($textOut.Length -gt 0) { $textOut += $eol }
        $textOut += '[http]' + $eol + 'enabled = true' + $eol + 'port = ' + $Port + $eol
        Write-TextFileAtomic -Path $Path -Text $textOut -Bom $info.Bom
        return
    }
    $newPieces = @()
    for ($k = 0; $k -lt $pieces.Count; $k++) {
        $piece = $pieces[$k]
        if ($k -eq $portIdx) { $piece = Replace-TomlValue $piece 'port' ([string]$Port) }
        elseif ($k -eq $enabledIdx) { $piece = Replace-TomlValue $piece 'enabled' 'true' }
        $newPieces += $piece
    }
    if ($portIdx -lt 0) {
        $headerPiece = [string]$newPieces[$httpHeader]
        $headerBody = Get-LineBody $headerPiece
        if ($headerPiece.Length -eq $headerBody.Length) { $newPieces[$httpHeader] = $headerPiece + $eol }
        $newPieces = @($newPieces[0..$httpHeader]) + @('port = ' + $Port + $eol) + @($newPieces[($httpHeader + 1)..($newPieces.Count - 1)])
    }
    if ($enabledIdx -lt 0) {
        $headerPiece = [string]$newPieces[$httpHeader]
        $headerBody = Get-LineBody $headerPiece
        if ($headerPiece.Length -eq $headerBody.Length) { $newPieces[$httpHeader] = $headerPiece + $eol }
        $newPieces = @($newPieces[0..$httpHeader]) + @('enabled = true' + $eol) + @($newPieces[($httpHeader + 1)..($newPieces.Count - 1)])
    }
    Write-TextFileAtomic -Path $Path -Text ($newPieces -join '') -Bom $info.Bom
}

# ---- 窗口槽 / 启动记录 ------------------------------------------------

function Find-Mcgate([string]$Override) {
    $cands = @()
    # 最高优先：与 mcadb.cmd 同目录的 mcgate（仓库自带的 bin/mcgate.cmd，clone 下来就能用）。
    # 脚本正文运行时在 %TEMP%，靠引导阶段设好的 MCADB_SELF_DIR 找到 mcadb.cmd 所在目录。
    if (-not [string]::IsNullOrWhiteSpace($env:MCADB_SELF_DIR)) {
        foreach ($name in @('mcgate.cmd', 'mcgate')) {
            $cands += (Join-Path $env:MCADB_SELF_DIR $name)
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($Override)) { $cands += $Override }
    if (-not [string]::IsNullOrWhiteSpace($env:MCGATE_CMD)) { $cands += $env:MCGATE_CMD }
    $cfg = Join-Path (Split-Path -Parent (Get-RegPath)) 'mcadb.json'
    if (Test-Path -LiteralPath $cfg) {
        try {
            $j = (Read-TextFile $cfg).Text | ConvertFrom-Json
            if ($j -and ($j.PSObject.Properties.Name -contains 'gate') -and $j.gate) { $cands += [string]$j.gate }
        } catch { }
    }
    foreach ($name in @('mcgate.cmd', 'mcgate')) {
        $g = Get-Command $name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($g) { $cands += $g.Source }
    }
    foreach ($c in $cands) {
        if ([string]::IsNullOrWhiteSpace($c)) { continue }
        $p = Get-FullPath $c
        if ($p -and (Test-Path -LiteralPath $p)) { return $p }
    }
    return $null
}

function Invoke-Mcgate([string]$Exe, [string[]]$Arguments) {
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = & $Exe @Arguments 2>&1
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $prev }
    $lines = @()
    if ($null -ne $out) { foreach ($o in $out) { $lines += [string]$o } }
    return [PSCustomObject]@{ Code = $code; Lines = $lines; Text = ($lines -join "`n") }
}

function Find-SyncModJarScript {
    # 分发脚本和 mcadb.cmd 是同一个 bin/ 里的兄弟；mcadb 自己跑在 %TEMP%，靠引导阶段的
    # MCADB_SELF_DIR 找回来（和 Find-Mcgate 同一个办法）。
    if (-not [string]::IsNullOrWhiteSpace($env:MCADB_SELF_DIR)) {
        $cand = Join-Path $env:MCADB_SELF_DIR 'sync-mod-jar.ps1'
        if (Test-Path -LiteralPath $cand) { return $cand }
    }
    return $null
}

function Invoke-SyncModJar([string]$ProjectDir, [string]$JarArg) {
    # --sync-jar：只从给定 jar 复制，绝不 rebuild。rebuild 要几分钟，还会和正在跑的
    # Gradle daemon 抢锁；用户要的是「对齐到我已经有的那份 jar」，不是「重新造一份」。
    $jarPath = Get-FullPath $JarArg
    if (-not $jarPath -or -not [IO.File]::Exists($jarPath)) {
        Err "mcadb launch: --sync-jar 找不到 jar: $JarArg"
        exit 1
    }
    $scriptPath = Find-SyncModJarScript
    if (-not $scriptPath) {
        Err 'mcadb launch: --sync-jar 需要 bin/sync-mod-jar.ps1（和 mcadb.cmd 放在同一目录）'
        exit 1
    }
    $target = Join-Path (Join-Path (Join-Path $ProjectDir 'run') 'mods') $script:ModJarName
    # 必须另起进程跑：sync-mod-jar.ps1 结尾是 exit，直接 & 调用会把 mcadb 自己也 exit 掉。
    $syncArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $scriptPath, '-Jar', $jarPath, '-Target', $target)
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = & powershell.exe @syncArgs 2>&1
        $code = $LASTEXITCODE
    } catch {
        Err ('mcadb launch: --sync-jar 调用失败: ' + $_.Exception.Message)
        exit 1
    } finally { $ErrorActionPreference = $prev }
    foreach ($o in @($out)) { if ($null -ne $o) { [Console]::Out.WriteLine([string]$o) } }
    if ($code -ne 0) {
        Err "mcadb launch: --sync-jar 失败（sync-mod-jar.ps1 退出码 $code），不启动客户端"
        exit 1
    }
}

function Get-Md5OfFile([string]$Path) {
    # 和 sync-mod-jar.ps1 同一个做法：本机 PS 5.1 的 PSModulePath 里混进了 PS7 的
    # Microsoft.PowerShell.Utility，Get-FileHash 会报 CommandNotFound，所以自己算。
    try {
        $fs = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        try {
            $md5 = [Security.Cryptography.MD5]::Create()
            try {
                $bytes = $md5.ComputeHash($fs)
                return [BitConverter]::ToString($bytes).Replace('-', '').ToLowerInvariant()
            } finally { $md5.Dispose() }
        } finally { $fs.Dispose() }
    } catch { return $null }
}

function Resolve-AuthoritativeJar([string]$SyncScript) {
    # 权威 jar 复用 sync-mod-jar.ps1 自己的 -Jar 默认值（脚本目录上一级的 build/libs），
    # 不在这里新造路径常量、更不写死的仓库绝对路径：脚本被拷到别处，这里跟着走。
    if (-not $SyncScript) { return $null }
    $repoRoot = Split-Path -Parent (Split-Path -Parent $SyncScript)
    if (-not $repoRoot) { return $null }
    $jar = Join-Path (Join-Path (Join-Path $repoRoot 'build') 'libs') $script:ModJarName
    if ([IO.File]::Exists($jar)) { return $jar }
    return $null
}

function Get-RefSha([string]$RepoRoot) {
    # 只给 warn 行做注脚，取不到就返回 $null、整行照打；git 不在 PATH 也不许拦住 launch。
    foreach ($ref in @('main', 'HEAD')) {
        try {
            $out = & git -C $RepoRoot rev-parse --short $ref 2>$null
            $sha = ''
            foreach ($o in @($out)) { if ($null -ne $o) { $sha = ([string]$o).Trim() } }
            if ($sha -match '^[0-9a-f]{4,40}$') { return @{ Sha = $sha; Ref = $ref } }
        } catch { }
    }
    return $null
}

function Invoke-JarFreshnessCheck([string]$ProjectDir, [string]$SyncScript) {
    # 不带 --sync-jar 时的两条「提示」，都不改你现在「不覆盖已有 jar」的语义：
    #   1) run/mods 里 jar 不存在（新工区第一次起客户端）+ 权威 jar 存在 → 自动对齐一次；
    #      补不上就退 1：宁可报错，也不起一个没加载 mod 的客户端。
    #   2) jar 存在但 md5 和权威 jar 不同 → 只 warn，绝不覆盖（有人可能是故意锁旧版）。
    # 找不到 sync 脚本或权威 jar，就整段跳过（保持改动前的行为：照常启动，什么都不做）。
    if (-not $SyncScript) { return }
    $jarPath = Resolve-AuthoritativeJar $SyncScript
    if (-not $jarPath) { return }
    $target = Join-Path (Join-Path (Join-Path $ProjectDir 'run') 'mods') $script:ModJarName
    $wantMd5 = Get-Md5OfFile $jarPath
    if (-not $wantMd5) { return }
    if (-not [IO.File]::Exists($target)) {
        Invoke-SyncModJar $ProjectDir $jarPath
        $nowMd5 = Get-Md5OfFile $target
        [Console]::Out.WriteLine("auto-sync: 新工区 run/mods 缺 jar，已对齐到 $nowMd5")
        return
    }
    $haveMd5 = Get-Md5OfFile $target
    if ($haveMd5 -and $haveMd5 -ne $wantMd5) {
        $note = ''
        $repoRoot = Split-Path -Parent (Split-Path -Parent $SyncScript)
        $r = Get-RefSha $repoRoot
        if ($r) { $note = "（$($r.Ref) $($r.Sha)）" }
        [Console]::Out.WriteLine("warn: 本工区 run/mods 的 jar md5=$haveMd5，权威 jar 是 $wantMd5$note；要对齐就加 --sync-jar")
    }
}

function Invoke-GateRelease([string]$Holder, [string]$GateOverride) {
    if ([string]::IsNullOrWhiteSpace($Holder)) { return }
    $gate = Find-Mcgate $GateOverride
    if (-not $gate) {
        Err "warn: no mcgate found, cannot release window slot for holder '$Holder'"
        return
    }
    $r = Invoke-Mcgate $gate @('release', '--holder', $Holder, '--kind', 'visual')
    if ($r.Code -ne 0) { Err "warn: mcgate release failed (exit $($r.Code)): $($r.Text)" }
}

function Invoke-GateVerify([string]$GatePath, [string]$Holder) {
    # 只读：问槽到底是不是这个 holder 拿着（mcgate verify，0=是 1=不是）。
    # 2026-12-07: --strict 让「持了槽但没有 clientpid/rundir 的盲槽」也算不安全，
    # 盲槽既看不见客户端也做不了空闲回收，正是「窗口开着没人管」的来源。
    if ([string]::IsNullOrWhiteSpace($GatePath)) { return $null }
    if ([string]::IsNullOrWhiteSpace($Holder)) { return $null }
    return Invoke-Mcgate $GatePath @('verify', '--holder', $Holder, '--kind', 'visual', '--strict')
}

function Invoke-GateAttach([string]$GatePath, [string]$Holder, [int]$ClientPid, [string]$RunDir = '') {
    # 把真实客户端 PID 写进槽，回收时门才知道该杀哪个进程；顺手写进 --run-dir
    # （mcgate 也会从客户端命令行反查，这里给出已知值更可靠）。
    if ([string]::IsNullOrWhiteSpace($GatePath)) { return $null }
    if ([string]::IsNullOrWhiteSpace($Holder)) { return $null }
    if ($ClientPid -le 0) { return $null }
    $a = @('attach', '--holder', $Holder, '--client-pid', [string]$ClientPid, '--kind', 'visual')
    if (-not [string]::IsNullOrWhiteSpace($RunDir)) { $a += @('--run-dir', $RunDir) }
    return Invoke-Mcgate $GatePath $a
}

# Windows 路径比较：斜杠统一成反斜杠、去尾部反斜杠、去引号，再 -ieq。
# 故意不用 [/\\] 这种正则字符集：Windows PowerShell 里写错就报「未终止的 [] 集」。
function ConvertTo-NormPath([string]$p) {
    if ([string]::IsNullOrWhiteSpace($p)) { return '' }
    $v = $p.Trim()
    if ($v.Length -ge 2 -and $v.StartsWith('"') -and $v.EndsWith('"')) { $v = $v.Substring(1, $v.Length - 2) }
    $v = $v -replace '/', '\'
    while ($v.Length -gt 2 -and $v.EndsWith('\')) { $v = $v.Substring(0, $v.Length - 1) }
    return $v
}

# 从命令行里取 `--name value` / `--name=value`（值可能带引号）
function Get-CmdlineValue([string]$Cmd, [string]$Name) {
    if ([string]::IsNullOrWhiteSpace($Cmd)) { return '' }
    $m = [regex]::Match($Cmd, ('--' + $Name + '(?:=|\s+)(?:"([^"]*)"|([^\s"]+))'))
    if (-not $m.Success) { return '' }
    if ($m.Groups[1].Success) { return $m.Groups[1].Value }
    return $m.Groups[2].Value
}

# 全机所有「开着窗口的 Minecraft 客户端」java 进程
function Get-RunningClients {
    $list = @()
    $procs = Get-CimInstance Win32_Process -Filter "Name='java.exe' or Name='javaw.exe'" -ErrorAction SilentlyContinue
    foreach ($p in $procs) {
        if (-not $p.CommandLine) { continue }
        $cl = [string]$p.CommandLine
        if ($cl -notmatch 'net\.minecraft\.client\.main\.Main') { continue }
        $list += [PSCustomObject]@{
            Pid = [int]$p.ProcessId
            CommandLine = $cl
            GameDir = (Get-CmdlineValue $cl 'gameDir')
        }
    }
    return $list
}

# 找一个「不是本项目」的活客户端。本项目自己的（gameDir 等于本项目 run 目录，
# 或 PID 就是启动记录里那个）不算——幂等检查已经先处理过它了。
function Find-ForeignClient([string]$ThisRunDir, [int]$ThisPid) {
    $want = ConvertTo-NormPath $ThisRunDir
    foreach ($p in @(Get-RunningClients)) {
        if ($ThisPid -gt 0 -and $p.Pid -eq $ThisPid) { continue }
        $gd = ConvertTo-NormPath $p.GameDir
        if ($want -and $gd -and ($gd -ieq $want)) { continue }
        return $p
    }
    return $null
}

function Read-LaunchRecord([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    try {
        $raw = (Read-TextFile $Path).Text
        if ([string]::IsNullOrWhiteSpace($raw)) { return $null }
        return ($raw | ConvertFrom-Json)
    } catch { return $null }
}

function Write-LaunchRecord([string]$Path, $Record) {
    $json = $Record | ConvertTo-Json -Depth 10
    $json = [regex]::Replace($json, '\\u([0-9a-fA-F]{4})', { param($m) [char][int]('0x' + $m.Groups[1].Value) })
    Write-TextFileAtomic -Path $Path -Text ($json + "`r`n") -Bom $false
}

function Test-RecordGateUsed($rec) {
    if ($null -eq $rec) { return $false }
    if (-not ($rec.PSObject.Properties.Name -contains 'gate')) { return $true }
    if ($rec.gate -eq $false) { return $false }
    if ([string]$rec.gate -eq 'false') { return $false }
    return $true
}

# ---- launch -----------------------------------------------------------

function Invoke-Launch([string[]]$Arguments) {
    $opt = @{
        Project = $null; Port = 0; Hold = 180; Timeout = 0; NoGate = $false; Gate = $null; Wait = $false
        GateHolder = $null; Force = $false; SyncJar = $null
    }
    $k = 0
    while ($k -lt $Arguments.Count) {
        $a = [string]$Arguments[$k]
        if ($a -eq '-h' -or $a -eq '--help' -or $a -eq '-?') { Show-LaunchHelp; exit 0 }
        elseif ($a -eq '--project') { $k++; if ($k -ge $Arguments.Count) { Err 'mcadb launch: --project 缺少参数'; exit 1 }; $opt.Project = [string]$Arguments[$k] }
        elseif ($a -like '--project=*') { $opt.Project = $a.Substring(10) }
        elseif ($a -eq '--port') { $k++; if ($k -ge $Arguments.Count) { Err 'mcadb launch: --port 缺少参数'; exit 1 }; $opt.Port = ConvertTo-PortNumber $Arguments[$k] 'mcadb launch' }
        elseif ($a -like '--port=*') { $opt.Port = ConvertTo-PortNumber $a.Substring(7) 'mcadb launch' }
        elseif ($a -eq '--hold') { $k++; if ($k -ge $Arguments.Count) { Err 'mcadb launch: --hold 缺少参数'; exit 1 }; $opt.Hold = [int]$Arguments[$k] }
        elseif ($a -like '--hold=*') { $opt.Hold = [int]$a.Substring(7) }
        elseif ($a -eq '--timeout') { $k++; if ($k -ge $Arguments.Count) { Err 'mcadb launch: --timeout 缺少参数'; exit 1 }; $opt.Timeout = [int]$Arguments[$k] }
        elseif ($a -like '--timeout=*') { $opt.Timeout = [int]$a.Substring(10) }
        elseif ($a -eq '--no-gate') { $opt.NoGate = $true }
        elseif ($a -eq '--gate-holder') { $k++; if ($k -ge $Arguments.Count) { Err 'mcadb launch: --gate-holder 缺少参数'; exit 1 }; $opt.GateHolder = [string]$Arguments[$k] }
        elseif ($a -like '--gate-holder=*') { $opt.GateHolder = $a.Substring(14) }
        elseif ($a -eq '--force') { $opt.Force = $true }
        elseif ($a -eq '--gate') { $k++; if ($k -ge $Arguments.Count) { Err 'mcadb launch: --gate 缺少参数'; exit 1 }; $opt.Gate = [string]$Arguments[$k] }
        elseif ($a -like '--gate=*') { $opt.Gate = $a.Substring(7) }
        elseif ($a -eq '--wait') { $opt.Wait = $true }
        elseif ($a -eq '--sync-jar') { $k++; if ($k -ge $Arguments.Count) { Err 'mcadb launch: --sync-jar 缺少参数'; exit 1 }; $opt.SyncJar = [string]$Arguments[$k] }
        elseif ($a -like '--sync-jar=*') { $opt.SyncJar = $a.Substring(11) }
        else { Err "mcadb launch: 未知参数: $a"; exit 1 }
        $k++
    }
    if ($opt.Hold -lt 1) { $opt.Hold = 1 }
    if ($opt.Hold -gt 180) { $opt.Hold = 180 }
    if ($opt.Timeout -lt 0) { $opt.Timeout = 0 }

    $project = Resolve-ProjectDir $opt.Project
    $runDir = Join-Path $project 'run'
    $recPath = Join-Path $runDir '.mcadb-launch.json'
    $configPath = Join-Path $runDir 'config\aiscaffold-common.toml'
    # 配置里配了 token 的话，/api/health 也要带 token，否则永远等不到就绪
    if (-not $script:Token) {
        $cfgToken = Get-ConfigString $configPath 'token'
        if ($cfgToken) { $script:Token = [string]$cfgToken }
    }
    # ---- 2) 幂等：同一活实例 + 真 healthy 就不再起第二个
    $rec = Read-LaunchRecord $recPath
    if ($null -ne $rec) {
        $rPid = 0; [void][int]::TryParse([string]$rec.pid, [ref]$rPid)
        $rPort = 0; [void][int]::TryParse([string]$rec.port, [ref]$rPort)
        if ($rPid -gt 0 -and (Test-ProcessAlive $rPid) -and $rPort -gt 0 -and (Test-Health $rPort)) {
            if ($opt.Port -gt 0 -and $opt.Port -ne $rPort) {
                Err "ignoring --port $($opt.Port): an instance is already running on $rPort"
            }
            Out-Json ([ordered]@{ ok = $true; already = $true; serial = [string]$rec.serial; port = $rPort; pid = $rPid })
            exit 0
        }
    }

    # ---- 2.5) --no-gate 必须先证明槽真的是自己的 ------------------------
    # 之前 --no-gate 只打一行 warn 就放行，18:37 那个工人就是这么在不持槽的情况下
    # 起了第二个客户端的。现在不持槽（verify 不过）就退出 6，--force 才是唯一例外。
    $gateVerified = $false
    $gatePath = $null
    if ($opt.NoGate -and -not $opt.Force) {
        if ([string]::IsNullOrWhiteSpace($opt.GateHolder)) {
            Err 'ERROR: --no-gate requires --gate-holder <holder> (the slot you already hold); or pass --force'
            exit 1
        }
        $gatePath = Find-Mcgate $opt.Gate
        if (-not $gatePath) {
            Err 'ERROR: --no-gate refused: no mcgate found, cannot verify the window slot; pass --force to skip'
            exit 6
        }
        $v = Invoke-GateVerify $gatePath $opt.GateHolder
        if ($null -eq $v -or $v.Code -ne 0) {
            $why = ''
            if ($null -ne $v) { $why = ' (' + $v.Text + ')' }
            Err ('ERROR: --no-gate refused: holder ' + $opt.GateHolder + ' does not own the visual slot' + $why + '; acquire it first or pass --force')
            exit 6
        }
        $gateVerified = $true
    }

    # ---- 2.6) 全机唯一客户端：本项目之外还有一个开窗口的客户端就退出 ------
    # 主人要求「任何时刻这台机器上最多一个开窗口的客户端」。本项目自己的客户端已经被
    # 上面的幂等检查处理掉，所以走到这里还扫到客户端，说明是别人的。
    if (-not $opt.Force) {
        $recPid = 0
        if ($null -ne $rec) { [void][int]::TryParse([string]$rec.pid, [ref]$recPid) }
        $other = Find-ForeignClient $runDir $recPid
        if ($null -ne $other) {
            $gd = $other.GameDir
            if ([string]::IsNullOrWhiteSpace($gd)) { $gd = 'unknown' }
            Err ('ERROR: another Minecraft client is already running (pid ' + $other.Pid + ', gameDir ' + $gd + '); use ''mcadb devices'' / ask its owner to stop it, or pass --force')
            exit 6
        }
    }

    # ---- 3) 定端口：--port > 配置 [http] port > 25599
    $configPort = Get-ConfigPort $configPath
    $port = 25599
    if ($null -ne $configPort -and [int]$configPort -gt 0) { $port = [int]$configPort }
    if ($opt.Port -gt 0) { $port = [int]$opt.Port }

    # ---- 4) 写端口：只在 --port 给了且与现有值不同时动文件
    if ($opt.Port -gt 0 -and ($null -eq $configPort -or [int]$configPort -ne [int]$opt.Port)) {
        Set-ConfigPort $configPath $opt.Port
    }

    # ---- 4.5) options.txt: 补 onboardAccessibility:false -------------------
    # 原版首次启动的辅助功能引导（AccessibilityOnboardingScreen，标题 Welcome to
    # Minecraft!）只要 options.txt 里没有 onboardAccessibility:false 就会排在主菜单之前，
    # 不点 Continue 就一直挡着，无人值守的客户端等于死在门口。Java 侧本来还有一道自动按
    # （client.autoDismissBlockingScreens），这里再兜一层：launch 前直接把这个键写成 false，
    # 即使 Java 侧开关被关掉，走 mcadb 的客户端也不会被卡。
    try {
        if (-not [IO.Directory]::Exists($runDir)) { [IO.Directory]::CreateDirectory($runDir) | Out-Null }
        $optionsPath = Join-Path $runDir 'options.txt'
        $onboardLine = 'onboardAccessibility:false'
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        if (-not (Test-Path -LiteralPath $optionsPath)) {
            [IO.File]::WriteAllText($optionsPath, $onboardLine + "`r`n", $utf8NoBom)
            Write-Host ('options.txt: 新建 ' + $optionsPath + '，写入 ' + $onboardLine)
        } else {
            $lines = @([IO.File]::ReadAllLines($optionsPath))
            $idx = -1
            for ($i = 0; $i -lt $lines.Count; $i++) {
                if ($lines[$i] -match '^\s*onboardAccessibility\s*:') { $idx = $i; break }
            }
            if ($idx -lt 0) {
                $sep = if ($lines.Count -gt 0) { "`r`n" } else { '' }
                [IO.File]::AppendAllText($optionsPath, $sep + $onboardLine + "`r`n", $utf8NoBom)
                Write-Host ('options.txt: 补写 ' + $onboardLine)
            } elseif ($lines[$idx].Trim() -ne $onboardLine) {
                $lines[$idx] = $onboardLine
                $sw = New-Object System.IO.StreamWriter($optionsPath, $false, $utf8NoBom)
                try { $sw.Write([string]::Join("`r`n", $lines) + "`r`n") } finally { $sw.Close() }
                Write-Host ('options.txt: 修正 ' + $onboardLine)
            }
        }
    } catch {
        Err ('warn: 补 options.txt 的 onboardAccessibility:false 失败: ' + $_.Exception.Message)
    }

    # ---- 4.6) jar 对齐（只复制，不 rebuild）。放在拿槽之前：jar 没弄对就不该占槽，
    #      更不该起客户端（Invoke-SyncModJar 内部 exit 1）。
    $syncScript = Find-SyncModJarScript
    if (-not [string]::IsNullOrWhiteSpace([string]$opt.SyncJar)) {
        Invoke-SyncModJar $project ([string]$opt.SyncJar)
    } elseif ($syncScript) {
        # 不带 --sync-jar：不覆盖已有 jar（可能有人故意锁旧版），只做两条提示——
        # 新工区缺 jar 自动补齐一次；jar 落后只 warn 不动手。见 Invoke-JarFreshnessCheck。
        Invoke-JarFreshnessCheck $project $syncScript
    }

    $holder = 'mcadb:' + (Split-Path -Leaf $project)
    $gateAcquired = $false
    # $gatePath 在 2.5) 里可能已经找到了（--no-gate --gate-holder 那条路），这里不能清空
    $keepGate = $false
    $gateTimeout = 600
    $readyTimeout = 900
    if ($opt.Timeout -gt 0) { $gateTimeout = [int]$opt.Timeout; $readyTimeout = [int]$opt.Timeout }

    try {
        # ---- 5) 拿窗口槽
        if (-not $opt.NoGate) {
            $gatePath = Find-Mcgate $opt.Gate
            if (-not $gatePath) {
                Err 'warn: no mcgate found, launching without a window slot'
            } else {
                $r = Invoke-Mcgate $gatePath @('acquire', '--holder', $holder, '--kind', 'visual', '--hold', [string]$opt.Hold, '--timeout', [string]$gateTimeout, '--run-dir', $runDir)
                if ($r.Code -eq 2) {
                    $timeoutLine = @($r.Lines | Where-Object { $_ -match '^TIMEOUT' }) | Select-Object -First 1
                    if (-not $timeoutLine) { $timeoutLine = $r.Text }
                    Err ('gate busy: ' + $timeoutLine)
                    exit 4
                }
                if ($r.Code -ne 0) {
                    Err ("mcadb launch: mcgate acquire 失败（退出码 $($r.Code)）: " + $r.Text)
                    exit 1
                }
                $gateAcquired = $true
            }
        }

        # ---- 6) 起客户端（后台）
        if (-not [IO.Directory]::Exists($runDir)) { [IO.Directory]::CreateDirectory($runDir) | Out-Null }
        $gradlew = Join-Path $project 'gradlew.bat'
        if (-not (Test-Path -LiteralPath $gradlew)) { Err "mcadb launch: 找不到 $gradlew"; exit 1 }
        $logPath = Join-Path $runDir 'mcadb-launch.log'
        $errLogPath = Join-Path $runDir 'mcadb-launch.err.log'
        # 用 ShellExecute 起 cmd /c，让客户端进程完全不继承本进程的 stdout/stderr 句柄。
        # 否则 `mcadb launch | jq` 这类管道调用会一直等不到 EOF（客户端把管道写端带走了）。
        $comspec = $env:ComSpec
        if (-not $comspec) { $comspec = Join-Path $env:SystemRoot 'System32\cmd.exe' }
        $clientCmd = '/c ""' + $gradlew + '" runClient --console=plain > "' + $logPath + '" 2> "' + $errLogPath + '""'
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $comspec
        $psi.Arguments = $clientCmd
        $psi.WorkingDirectory = $project
        $psi.UseShellExecute = $true
        $psi.WindowStyle = 'Hidden'
        $client = [System.Diagnostics.Process]::Start($psi)

        # ---- 7) 等 /api/health 真的 ok
        $deadline = [datetime]::UtcNow.AddSeconds($readyTimeout)
        $ready = $false
        while ([datetime]::UtcNow -lt $deadline) {
            if (Test-Health $port) { $ready = $true; break }
            Start-Sleep -Seconds 3
        }
        if (-not $ready) {
            Err "client did not become ready in ${readyTimeout}s, see run/mcadb-launch.log"
            exit 5
        }

        # ---- 8) 从注册表找这条实例，写启动记录
        $hit = $null
        $regDeadline = [datetime]::UtcNow.AddSeconds(15)
        while ([datetime]::UtcNow -lt $regDeadline) {
            $hit = @(Get-Instances) | Where-Object { [string]$_.port -eq [string]$port } | Select-Object -First 1
            if ($hit) { break }
            Start-Sleep -Seconds 1
        }
        if (-not $hit) {
            Err "client is healthy on port $port but did not register in instances.json"
            exit 5
        }
        $clientPid = 0
        [void][int]::TryParse([string]$hit.pid, [ref]$clientPid)

        # ---- 8.5) 把真实客户端 PID 写回窗口槽
        # 槽里原来记的是「跑 acquire 的那个 PowerShell 的 PID」，门根本判不出窗口还在不在。
        # 拿槽或用 --gate-holder 证明了持槽时，把真正的 java PID 写进去；失败只 warn。
        $attachHolder = $null
        if ($gateAcquired) { $attachHolder = $holder }
        elseif ($gateVerified) { $attachHolder = $opt.GateHolder }
        if ($attachHolder -and $gatePath) {
            $ar = Invoke-GateAttach $gatePath $attachHolder $clientPid $runDir
            if ($null -eq $ar -or $ar.Code -ne 0) {
                $why = 'no mcgate'
                if ($null -ne $ar) { $why = 'exit ' + $ar.Code + ': ' + ($ar.Text -replace "`r?`n", ' | ') }
                # 客户端已经起来了但门不认识它：这就是 2026-12-06 那个幽灵窗口的来源。
                # 以前只 warn 了事，于是窗口开着没人管。现在必须把刚起好的客户端停掉再退出，
                # 只停自己这一个 PID，绝不碰别人的。
                Err ('ERROR: mcgate attach failed (' + $why + ') -- stopping the client this launch just started (pid ' + $clientPid + ') instead of leaving a window nobody owns')
                if (Test-ProcessAlive $clientPid) {
                    try { Stop-Process -Id $clientPid -Force -ErrorAction Stop } catch { }
                }
                exit 7
            }
        }

        $record = [ordered]@{
            project = $project
            port = $port
            serial = [string]$hit.id
            pid = $clientPid
            holder = $holder
            gateHolder = [string]$attachHolder
            startedAt = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
            gate = [bool]$gateAcquired
            gatePath = [string]$gatePath
        }
        Write-LaunchRecord $recPath $record
        Out-Json ([ordered]@{ ok = $true; already = $false; serial = [string]$hit.id; port = $port; pid = $clientPid })

        if ($opt.Wait) {
            # 前台守着：每 20 分钟续一次槽，客户端进程消失就还槽退出
            $nextRenew = [datetime]::UtcNow.AddMinutes(20)
            while (Test-ProcessAlive $clientPid) {
                Start-Sleep -Seconds 15
                if ([datetime]::UtcNow -ge $nextRenew) {
                    if ($gateAcquired -and $gatePath) {
                        $null = Invoke-Mcgate $gatePath @('renew', '--holder', $holder, '--hold', [string]$opt.Hold)
                    }
                    $nextRenew = [datetime]::UtcNow.AddMinutes(20)
                }
            }
            [Console]::Out.WriteLine("client exited: $clientPid")
            exit 0
        }
        $keepGate = $true
        exit 0
    } finally {
        if ($gateAcquired -and -not $keepGate) {
            Invoke-GateRelease $holder $gatePath
        }
    }
}

# ---- stop -------------------------------------------------------------

function Invoke-Stop([string[]]$Arguments) {
    $opt = @{ Project = $null; Port = 0; KeepGate = $false }
    $k = 0
    while ($k -lt $Arguments.Count) {
        $a = [string]$Arguments[$k]
        if ($a -eq '-h' -or $a -eq '--help' -or $a -eq '-?') { Show-StopHelp; exit 0 }
        elseif ($a -eq '--project') { $k++; if ($k -ge $Arguments.Count) { Err 'mcadb stop: --project 缺少参数'; exit 1 }; $opt.Project = [string]$Arguments[$k] }
        elseif ($a -like '--project=*') { $opt.Project = $a.Substring(10) }
        elseif ($a -eq '--port') { $k++; if ($k -ge $Arguments.Count) { Err 'mcadb stop: --port 缺少参数'; exit 1 }; $opt.Port = ConvertTo-PortNumber $Arguments[$k] 'mcadb stop' }
        elseif ($a -like '--port=*') { $opt.Port = ConvertTo-PortNumber $a.Substring(7) 'mcadb stop' }
        elseif ($a -eq '--keep-gate') { $opt.KeepGate = $true }
        else { Err "mcadb stop: 未知参数: $a"; exit 1 }
        $k++
    }

    $project = Resolve-ProjectDir $opt.Project
    $recPath = Join-Path (Join-Path $project 'run') '.mcadb-launch.json'
    $rec = Read-LaunchRecord $recPath
    if ($null -eq $rec) { Err "no launch record for $project"; exit 1 }
    $rPid = 0; [void][int]::TryParse([string]$rec.pid, [ref]$rPid)
    $rPort = 0; [void][int]::TryParse([string]$rec.port, [ref]$rPort)
    if ($opt.Port -gt 0 -and $rPort -gt 0 -and $opt.Port -ne $rPort) {
        Err "no launch record for $project (port $($opt.Port))"
        exit 1
    }
    $holder = [string]$rec.holder
    $gateUsed = Test-RecordGateUsed $rec
    $gatePath = [string]$rec.gatePath
    if (-not $gatePath) { $gatePath = Find-Mcgate $null }
    $alive = ($rPid -gt 0 -and (Test-ProcessAlive $rPid))
    $isClient = $false
    if ($alive) {
        $cmdline = Get-ProcessCommandLine $rPid
        if ($cmdline -match 'net\.minecraft\.client\.main\.Main') { $isClient = $true }
    }
    if (-not ($alive -and $isClient)) {
        # 进程已死 / PID 被复用：只清记录，绝不杀任何进程
        Remove-Item -LiteralPath $recPath -Force -ErrorAction SilentlyContinue
        if ($gateUsed -and -not $opt.KeepGate) { Invoke-GateRelease $holder $gatePath }
        [Console]::Out.WriteLine('stale launch record removed')
        exit 0
    }
    Stop-Process -Id $rPid -Force -ErrorAction Stop
    $deadline = [datetime]::UtcNow.AddSeconds(10)
    while ((Test-ProcessAlive $rPid) -and [datetime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 200 }
    if (Test-ProcessAlive $rPid) {
        # mcgate release 现在会拒绝「槽里客户端还活着」的请求；杀不掉就绝不能还槽，
        # 否则下一个人看到空格子又会起一个客户端（就是这次要堵的漏）。
        Err "client $rPid did not exit within 10s; window slot kept (retry 'mcadb stop' or use 'mcgate release --force')"
        exit 1
    }
    Remove-Item -LiteralPath $recPath -Force -ErrorAction SilentlyContinue
    if ($gateUsed -and -not $opt.KeepGate) { Invoke-GateRelease $holder $gatePath }
    Out-Json ([ordered]@{ ok = $true; stopped = $rPid })
    exit 0
}

# ---------------------------------------------------------------- launch/stop 直通
# 这两个子命令自己解析参数（含 --help），必须在通用参数解析器之前分流，
# 否则 `mcadb launch --help` 会被通用解析器先当成全局帮助吃掉。
if ($args.Count -ge 1) {
    $firstArg = [string]$args[0]
    if ($firstArg -eq 'launch' -or $firstArg -eq 'stop') {
        $subArgs = @()
        if ($args.Count -gt 1) { $subArgs = @($args[1..($args.Count - 1)]) }
        try {
            if ($firstArg -eq 'launch') { Invoke-Launch $subArgs } else { Invoke-Stop $subArgs }
        } catch {
            Err "mcadb: $($_.Exception.Message)"
            exit 2
        }
        exit 1
    }
}

# ---------------------------------------------------------------- 参数解析
$serial = $null
$rest = @()
$i = 0
while ($i -lt $args.Count) {
    $a = [string]$args[$i]
    if ($a -eq '-s' -or $a -eq '--serial') {
        $i++; if ($i -lt $args.Count) { $serial = [string]$args[$i] }
    } elseif ($a -like '-s=*') { $serial = $a.Substring(3) }
    elseif ($a -eq '-t' -or $a -eq '--token') {
        $i++; if ($i -lt $args.Count) { $script:Token = [string]$args[$i] }
    } elseif ($a -like '-t=*') { $script:Token = $a.Substring(3) }
    elseif ($a -eq '-o' -or $a -eq '--out') {
        $i++; if ($i -lt $args.Count) { $script:OutFile = [string]$args[$i] }
    } elseif ($a -like '-o=*') { $script:OutFile = $a.Substring(3) }
    elseif ($a -eq '-h' -or $a -eq '--help' -or $a -eq '-?') { Show-Help; exit 0 }
    else { $rest += $a }
    $i++
}

if ($rest.Count -eq 0) { Show-Help; exit 1 }
$cmd = [string]$rest[0]
$sub = @()
if ($rest.Count -gt 1) { $sub = @($rest[1..($rest.Count - 1)]) }

try {
    switch ($cmd) {
        'devices' {
            $list = @(Get-Instances)
            if ($list.Count -eq 0) {
                [Console]::Out.WriteLine('没有运行中的实例')
                exit 0
            }
            [Console]::Out.WriteLine(('{0,-24} {1,-6} {2,-12} {3,-24} {4}' -f 'ID', 'PORT', 'SIDE', 'WORLD', 'PLAYER'))
            foreach ($e in $list) {
                [Console]::Out.WriteLine(('{0,-24} {1,-6} {2,-12} {3,-24} {4}' -f $e.id, $e.port, $e.side, $e.world, $e.player))
            }
            exit 0
        }
        'status' {
            $inst = Resolve-Instance $serial; $script:Port = $inst.port
            Handle-Response (Invoke-Api 'GET' '/api/state' $null)
        }
        'functions' {
            $inst = Resolve-Instance $serial; $script:Port = $inst.port
            Handle-Response (Invoke-Api 'GET' '/api/functions' $null)
        }
        'ui' {
            $inst = Resolve-Instance $serial; $script:Port = $inst.port
            Handle-Response (Invoke-Api 'GET' '/api/screen/ui' $null)
        }
        'call' {
            if ($sub.Count -eq 0) { Err 'mcadb call: 缺少函数名'; exit 1 }
            $fn = [string]$sub[0]
            $body = $null
            if ($sub.Count -gt 1) {
                $argTokens = @($sub[1..($sub.Count - 1)])
                $first = ([string]$argTokens[0]).TrimStart()
                if ($first.StartsWith('{')) {
                    $argStr = $argTokens -join ' '
                    try { $argsObj = $argStr | ConvertFrom-Json }
                    catch { Err "mcadb call: JSON 参数解析失败: $argStr"; exit 1 }
                    $body = @{ name = $fn; args = $argsObj } | ConvertTo-Json -Compress -Depth 30
                } else {
                    $argsObj = @{}
                    foreach ($pair in $argTokens) {
                        $idx = ([string]$pair).IndexOf('=')
                        if ($idx -lt 0) { Err "mcadb call: 参数格式错误（需 key=value 或 JSON）: $pair"; exit 1 }
                        $k = ([string]$pair).Substring(0, $idx)
                        $v = ([string]$pair).Substring($idx + 1)
                        try { $argsObj[$k] = ($v | ConvertFrom-Json -ErrorAction Stop) } catch { $argsObj[$k] = $v }
                    }
                    $body = @{ name = $fn; args = $argsObj } | ConvertTo-Json -Compress -Depth 30
                }
            } else {
                $body = '{"name":' + ($fn | ConvertTo-Json -Compress) + '}'
            }
            $inst = Resolve-Instance $serial; $script:Port = $inst.port
            Handle-Response (Invoke-Api 'POST' '/api/call' $body)
        }
        'command' {
            if ($sub.Count -eq 0) { Err 'mcadb command: 缺少指令文本'; exit 1 }
            $text = $sub -join ' '
            if ([string]::IsNullOrWhiteSpace($text)) { Err 'mcadb command: 指令文本为空'; exit 1 }
            $body = '{"command":' + ($text | ConvertTo-Json -Compress) + '}'
            $inst = Resolve-Instance $serial; $script:Port = $inst.port
            Handle-Response (Invoke-Api 'POST' '/api/clientcommand' $body)
        }
        'control' {
            $inst = Resolve-Instance $serial; $script:Port = $inst.port
            if ($sub.Count -eq 0) {
                Handle-Response (Invoke-Api 'GET' '/api/control' $null)
            } else {
                $state = [string]$sub[0]
                if ($state -notin @('ai', 'human')) {
                    Err "mcadb control: 状态只能是 ai 或 human（收到 '$state'）"
                    exit 1
                }
                $body = '{"state":"' + $state + '"}'
                Handle-Response (Invoke-Api 'POST' '/api/control' $body)
            }
        }
        'shot' {
            $inst = Resolve-Instance $serial; $script:Port = $inst.port
            $url = "http://127.0.0.1:$($script:Port)/api/screen/shot"
            $tmp = [IO.Path]::GetTempFileName()
            try {
                $prev = $ErrorActionPreference
                $ErrorActionPreference = 'SilentlyContinue'
                try {
                    & curl.exe -s -S --max-time 30 -o $tmp $url 2>$null
                    $code = $LASTEXITCODE
                } finally { $ErrorActionPreference = $prev }
                if ($code -ne 0) { Err "mcadb: 连不上 $url (curl 退出码 $code)"; exit 2 }
                $bytes = [IO.File]::ReadAllBytes($tmp)
            } finally { Remove-Item -LiteralPath $tmp -ErrorAction SilentlyContinue }
            if ($bytes.Length -lt 8 -or $bytes[0] -ne 0x89 -or $bytes[1] -ne 0x50 -or $bytes[2] -ne 0x4E -or $bytes[3] -ne 0x47) {
                Handle-Response ([Text.Encoding]::UTF8.GetString($bytes))
            }
            if ($script:OutFile) {
                [IO.File]::WriteAllBytes($script:OutFile, $bytes)
                [Console]::Out.WriteLine("saved: $script:OutFile")
            } else {
                $so = [Console]::OpenStandardOutput()
                $so.Write($bytes, 0, $bytes.Length)
                $so.Flush()
            }
            exit 0
        }
        default {
            Err "未知子命令: $cmd"
            Show-Help
            exit 1
        }
    }
} catch {
    Err "mcadb: $($_.Exception.Message)"
    exit 2
}