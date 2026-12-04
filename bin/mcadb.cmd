@echo off
rem =====================================================================
rem  mcadb - AI Scaffold command line client (adb style)
rem  Single-file polyglot: ASCII cmd bootstrap + UTF-8 PowerShell tail.
rem  Zero build, zero dependency. Requires Windows 10+ (curl.exe built in).
rem =====================================================================
chcp 65001 >nul
setlocal
set "PS1=%TEMP%\mcadb_%RANDOM%%RANDOM%.ps1"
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
        '',
        '选项:',
        '  -s, --serial <id>   指定实例（单实例可省略，多实例必须指定）',
        '  -o, --out <file>    截图保存路径（shot 专用）',
        '  -t, --token <tok>   HTTP token（默认取 AISCAFFOLD_TOKEN 环境变量）',
        '  -h, --help          显示本帮助',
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