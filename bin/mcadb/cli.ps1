# =====================================================================
#  cli.ps1 - 参数解析 + 子命令分发
# =====================================================================
#  这是唯一知道「命令行长什么样」的模块：全局选项、子命令分流、
#  每个子命令发哪个 HTTP 请求。main.ps1 只负责把 $args 交进来。
# =====================================================================

function Invoke-McadbMain([string[]]$Arguments) {

    # ---------------------------------------------------------- launch/stop 直通
    # 这两个子命令自己解析参数（含 --help），必须在通用参数解析器之前分流，
    # 否则 `mcadb launch --help` 会被通用解析器先当成全局帮助吃掉。
    if ($Arguments.Count -ge 1) {
        $firstArg = [string]$Arguments[0]
        if ($firstArg -eq 'launch' -or $firstArg -eq 'stop') {
            $subArgs = @()
            if ($Arguments.Count -gt 1) { $subArgs = @($Arguments[1..($Arguments.Count - 1)]) }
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
    while ($i -lt $Arguments.Count) {
        $a = [string]$Arguments[$i]
        if ($a -eq '-s' -or $a -eq '--serial') {
            $i++; if ($i -lt $Arguments.Count) { $serial = [string]$Arguments[$i] }
        } elseif ($a -like '-s=*') { $serial = $a.Substring(3) }
        elseif ($a -eq '-t' -or $a -eq '--token') {
            $i++; if ($i -lt $Arguments.Count) { $script:Token = [string]$Arguments[$i] }
        } elseif ($a -like '-t=*') { $script:Token = $a.Substring(3) }
        elseif ($a -eq '-o' -or $a -eq '--out') {
            $i++; if ($i -lt $Arguments.Count) { $script:OutFile = [string]$Arguments[$i] }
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
}
