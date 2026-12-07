param(
  #动作：这次要干什么（status 看坑位 / acquire 拿坑 / release 还坑 / renew 续期 / attach 认窗口 / verify 查持槽 / help）；默认 status，只读不抢槽
  [Parameter(Position=0)][string]$Action = "status",
  #槽类型：visual 是开窗口的真机客户端（一窗口一槽），headless 是无窗口的 runData / GameTest 服务端；默认 visual，填错不会崩，只是按 visual 处理
  [string]$Kind = "visual",
  #持有者名字：谁拿的坑就叫谁（一般填任务名），不填就读环境变量 MCGATE_HOLDER；acquire / release / renew / attach / verify 必须给，否则 exit 1
  [string]$Holder = $env:MCGATE_HOLDER,
  #等坑超时：坑被占时 acquire 最多等这么多秒，等不到就退出码 2；默认 1800 秒（30 分钟），调小客户端更快失败退出，调大占着终端等更久
  [int]$Timeout = 1800,
  #占坑时长：拿到坑后多少分钟自动到期回收；默认 30 分钟，调大活儿能干更久、调小到期回收得更早（写进 owner 文件的 deadline）
  [int]$Hold = 30,
  #强制释放：release 时不管槽里客户端还活着也把槽记录删掉（只删记录不杀进程）；默认关，平时 release 是「客户端没关就不放槽」
  [switch]$Force,
  #回收不杀客户端：到期的槽只打印 KEPT 保留现场、不 Stop-Process；默认关，即默认先杀客户端再放槽，调开它适合抓崩溃现场
  [Alias("no-kill")][switch]$NoKill,
  #不查空闲：建 visual 槽时不要求 --run-dir（这样门看不到活动戳，也不会空闲回收）；默认关，单独用它不够，还得配 --accept-blind-slot
  [Alias("no-idle-check")][switch]$NoIdleCheck,
  # 2026-12-07：visual 槽不带 rundir 时，门既看不到活动戳也找不回客户端，只能等 deadline。
  # 以前 --no-idle-check 只打一条 WARNING 就发槽，于是「窗口开着没人管」的幽灵槽就是从这来的。
  # 现在这种槽必须额外给这个确认值，否则 acquire 直接 exit 1。
  #盲槽确认：明知不给 --run-dir、门管不了这只客户端也照样发槽；默认关（不给就 exit 1 拦住幽灵槽），只在实在拿不到 run 目录时才开
  [Alias("accept-blind-slot", "force-blind-slot")][switch]$AcceptBlindSlot,
  # 注意：这里不能加 [Alias("json")] —— PowerShell 5.1 的别名不区分大小写，会把
  # 别名 "json" 当成和参数名 $Json 同名，直接 ParameterNameConflictsWithAlias 报错。
  # --json 本来就能按参数名命中（大小写不敏感），所以别名多余。
  #机器可读输出：status 时吐一行 JSON 给脚本 / mcadb 解析，不打印人读表格；默认关，开了终端里看不出坑位得自己 jq
  [switch]$Json,
  #严格模式：自检和门禁用，任何异常都不吞、直接抛出去；默认关，平时跑着更皮实，出错只 WARN 不中断
  [switch]$Strict,
  #客户端进程号：把这台客户端 pid 记进槽里，release / 回收时按它杀进程；默认 0（不认识任何客户端，只按名字判断）
  [Alias("client-pid")][int]$ClientPid = 0,
  #空闲回收（分钟）：槽里客户端多久没动作就自动退位；默认 3 分钟，设 0 = 关闭空闲回收、只认 deadline，调大更宽容但更容易留下没人管的槽
  [Alias("idle-min")][int]$IdleMin = 3,
  #开机宽限（分钟）：客户端还没写过活动戳时，至少替它保住槽这么久，免得刚启动就被判空闲；默认 10 分钟，调小刚开机容易被误回收
  [Alias("boot-grace-min")][int]$BootGraceMin = 10,
  #run 目录：这只客户端用的游戏 run 目录，门靠它读活动戳判空闲、靠它认回进程；默认空（visual 槽不给会被拦，除非加 --accept-blind-slot）
  [Alias("run-dir")][string]$RunDir = "",
  #视觉槽数量：同时只允许几个开窗口的真机客户端；默认 1，改大就能同时开多个窗口（每个窗口占一个坑），改小多开的会被回收
  [Alias("visual-slots")][int]$VisualSlots = 1,
  #无头槽数量：同时只允许几个无窗口的 runData / GameTest 服务端；默认 2，改大能并行多跑几份服务端，改小同时跑的会被拦
  [Alias("headless-slots")][int]$HeadlessSlots = 2
)
$ErrorActionPreference = "Stop"

# ---- 默认参数配置文件 mcgate.conf（Item 116，2026-12-07）-------------------------
# 背景：主人不想为了改个超时去动 PowerShell 脚本，而脚本一 ff 就会被上游覆盖。
# 所以所有能调的默认值都落到一份 conf 里：纯 KEY = value，整行 # 是中文注释。
# 这台机器上有几十个 worktree、每个都有自己的 bin\mcgate.ps1；conf 要是跟着脚本走就会散成几十份，
# 所以真正的 conf 只有一份、放全机：
#   %LOCALAPPDATA%\mc-dev-gate\mcgate.conf —— 第一次跑自动生成（UTF-8 带 BOM、每个键上面一行中文注释）。
# 想让单个仓库单独配：在 mcgate.ps1 同目录放一份 mcgate.conf，它优先于全机那份；这个文件不会被自动创建，
# 没有就静默跳过（不许为它打 WARN，否则每个 worktree 都会挂一条）。
# 想临时换一份：设环境变量 MCGATE_CONF=<路径>，它最优先（自检和门禁都靠它指到临时目录，不碰真机配置）。
# 优先级：命令行参数 > MCGATE_CONF > 同目录 conf > 全机 conf > 脚本内置默认值。
# 只有「文件存在但某行写错」才 WARN；文件不存在会自动生成，生成成功只打一行 NOTE，不算错。
# 门在「配置文件坏掉」这件事上绝不罢工：conf 只是默认值，不是启动前提。

# 自动生成用的模板。每个键上面一行中文注释，话跟上面 param 块里的注释是同一套。
# gate-root 默认是「不写这一项」（= %LOCALAPPDATA%\mc-dev-gate），所以模板里把它注释成例子：
# 写成空值的 gate-root 会被当成坏值报警，那样每次读 conf 都挂一条 WARN，等于白生成。
$script:GateConfTemplate = @'
# mcgate 默认参数（全机一份；改完存盘即生效：下一条 mcgate 命令就读到新值，没有进程要重启）
#
# 只有两种行算数：整行以 # 开头的注释，和 KEY = value。
# 优先级：命令行参数 > 本文件 > 脚本内置默认值。整数项不许写负数或小数；hold 与 timeout 最小 1。
# 本文件由 mcgate 第一次运行时自动生成；删掉它也不会坏，下次运行会再生成一份。
#
# 想让单个仓库单独配：在 mcgate.ps1 同目录放一份 mcgate.conf（那份优先于本文件）。
# 想临时换一份（自检 / 门禁用）：设环境变量 MCGATE_CONF=<路径>，它最优先。

#槽数（visual）：同时允许几个开窗口的真机客户端；默认 1，改大就能同时开多个窗口（每个窗口占一个坑），改小多开的会被回收
visual-slots = 1

#无头槽数（headless）：同时允许几个无窗口的 runData / GameTest 服务端；默认 2，改大能并行多跑几份服务端，改小同时跑的会被拦
headless-slots = 2

#占坑时长（分钟）：acquire 不写 --hold 时，槽多久自动到期回收；默认 30，调大活儿能干更久，调小到期回收得更早
hold = 30

#空闲回收（分钟）：客户端多久没提请就自动退位放槽；默认 3，设 0 = 关掉（只认占坑到期），调大容忍更久、更容易留下没人管的槽
idle-min = 3

#开机宽限（分钟）：客户端还没写过活动戳时至少替它保住槽多久，免得刚启动就被判空闲回收；默认 10，调小刚开机容易被误回收
boot-grace-min = 10

#等坑超时（秒）：槽被占时 acquire 最多等多少秒，等不到就退出码 2；默认 1800（30 分钟），调小客户端更快失败退出，调大占着终端等更久
timeout = 1800

#门根目录：槽记录（owner.txt / 活动戳）放在哪；不写这一项 = 用 %LOCALAPPDATA%\mc-dev-gate。
#想换地方就把下面这行前面的 # 去掉再填路径（目录不存在会自动建）；环境变量 MCGATE_ROOT 优先于这一项。
#gate-root = D:\mc-dev-gate
'@

# 三个候选路径：环境变量指定的、脚本同目录的、全机的那份。
$script:GateConfRepoPath = if ($PSScriptRoot) { Join-Path $PSScriptRoot "mcgate.conf" } else { "" }
$script:GateConfMachinePath = ""
try {
  $lad = [Environment]::GetFolderPath("LocalApplicationData")
  if ($lad) { $script:GateConfMachinePath = Join-Path (Join-Path $lad "mc-dev-gate") "mcgate.conf" }
} catch { $script:GateConfMachinePath = "" }

# 按模板写一份 conf：UTF-8 带 BOM（PowerShell 5.1 读不带 BOM 的中文会按 GBK 解，注释变乱码）。
# 目录不存在就先建目录。写不出来返回 $false，调用方退回内置默认值。
function New-GateConfFile([string]$p) {
  try {
    $dir = Split-Path -Parent $p
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force -ErrorAction Stop | Out-Null }
    $enc = New-Object System.Text.UTF8Encoding($true)
    # 统一成 CRLF，并且保证文件以换行结尾：主人在文件末尾手写一行时不会被粘到最后一行注释上去。
    $body = ($script:GateConfTemplate -replace "`r?`n", "`r`n")
    if (-not $body.EndsWith("`r`n")) { $body += "`r`n" }
    [IO.File]::WriteAllText($p, $body, $enc)
    return $true
  } catch { return $false }
}

# 挑这次命令用哪个 conf。前两档只在文件存在时才算数；全机那份不存在就自动生成（只生成一次）。
# 同目录那份永远不自动创建：没有就静默跳过，一个 WARN 都不打。
$script:GateConfPath = ""
$script:GateConfSource = "built-in"
$script:GateConfCreated = ""
$script:GateConfSetupWarns = @()
if ($env:MCGATE_CONF) {
  $script:GateConfPath = $env:MCGATE_CONF
  $script:GateConfSource = "env"
} elseif ($script:GateConfRepoPath -and (Test-Path -LiteralPath $script:GateConfRepoPath)) {
  $script:GateConfPath = $script:GateConfRepoPath
  $script:GateConfSource = "repo"
} elseif ($script:GateConfMachinePath) {
  $script:GateConfPath = $script:GateConfMachinePath
  $script:GateConfSource = "machine"
}
if ($script:GateConfPath -and -not (Test-Path -LiteralPath $script:GateConfPath)) {
  if (New-GateConfFile $script:GateConfPath) { $script:GateConfCreated = $script:GateConfPath }
  else { $script:GateConfSetupWarns += ("cannot create " + $script:GateConfPath + " -- using the built-in defaults") }
}
# 内置默认值。conf 没写、写错、键不认识的键都用它；和上面 param 的默认值逐一对齐。
$script:GateDefaults = [ordered]@{
  'visual-slots'   = 1
  'headless-slots' = 2
  'hold'           = 30
  'idle-min'       = 3
  'boot-grace-min' = 10
  'timeout'        = 1800
  'gate-root'      = ""
}
# conf 的键 -> 命令行参数名（$PSBoundParameters 里查的就是这个名字）。
# gate-root 没有对应的命令行参数（它本来就是配置项），映射为空。
$script:GateConfParam = @{
  'visual-slots'   = 'VisualSlots'
  'headless-slots' = 'HeadlessSlots'
  'hold'           = 'Hold'
  'idle-min'       = 'IdleMin'
  'boot-grace-min' = 'BootGraceMin'
  'timeout'        = 'Timeout'
  'gate-root'      = ""
}

# gate-root 取值体检（只看形状，不碰磁盘）：空、含非法字符、盘符不存在都算坏值。
function Test-GateConfRoot([string]$p) {
  if (-not $p) { return $false }
  try { $null = [IO.Path]::GetFullPath($p) } catch { return $false }
  $drive = [IO.Path]::GetPathRoot($p)
  if (-not $drive) { return $true }    # 相对路径：形状合法，能不能建出来留到用的时候再判
  return [IO.Directory]::Exists($drive)
}

# conf 里给的 gate-root 是不是真能用（要能建出来）。用不了就 WARN，调用方退回默认根。
function Test-GateRootDir([string]$p) {
  if (-not $p) { return $false }
  try {
    if (-not (Test-Path -LiteralPath $p)) { New-Item -ItemType Directory -Path $p -Force -ErrorAction Stop | Out-Null }
    return $true
  } catch { return $false }
}

# 读这份 conf。任何失败都只进 Warns，绝不抛异常。
function Read-GateConf {
  $vals = @{}
  $warns = @($script:GateConfSetupWarns)
  $path = $script:GateConfPath
  if (-not $path -or -not (Test-Path -LiteralPath $path)) {
    # 到这里还没文件，只有两种可能：这台机器连全机路径都算不出来，或者刚才自动生成失败了。
    # 前者不该报错（没配置就是走内置默认），后者已经在 SetupWarns 里报过了，别重复。
    return [pscustomobject]@{ Found = $false; Values = $vals; Warns = $warns; Path = $path }
  }
  $lines = @()
  try {
    $lines = @(Get-Content -LiteralPath $path -Encoding UTF8 -ErrorAction Stop)
  } catch {
    $warns += ("cannot read " + $path + " (" + $_.Exception.Message + ") -- using the built-in defaults")
    return [pscustomobject]@{ Found = $false; Values = $vals; Warns = $warns; Path = $path }
  }
  $no = 0
  foreach ($line in $lines) {
    $no++
    $t = ([string]$line).Trim()
    if (-not $t -or $t.StartsWith("#")) { continue }
    $i = $t.IndexOf("=")
    if ($i -lt 1) {
      $warns += ("line " + $no + ": expected 'KEY = value', got '" + $t + "' -- ignoring this line")
      continue
    }
    $key = $t.Substring(0, $i).Trim().ToLower()
    $val = $t.Substring($i + 1).Trim()
    # 值两端带引号也认（"C:\mc-gate" 这种写法）。
    if ($val.Length -ge 2 -and $val.StartsWith('"') -and $val.EndsWith('"')) { $val = $val.Substring(1, $val.Length - 2) }
    if (-not $script:GateConfParam.ContainsKey($key)) {
      $warns += ("line " + $no + ": unknown key '" + $key + "' -- ignoring this line (known keys: " + (($script:GateDefaults.Keys) -join ", ") + ")")
      continue
    }
    if ($key -eq "gate-root") {
      if (-not $val) {
        $warns += ("line " + $no + ": gate-root is empty -- ignoring it, MCGATE_ROOT / the default root is used")
        continue
      }
      if (-not (Test-GateConfRoot $val)) {
        $warns += ("line " + $no + ": gate-root '" + $val + "' is not usable (bad path or missing drive) -- ignoring it")
        continue
      }
      $vals[$key] = $val
      continue
    }
    # 数字键的最小值：hold/timeout 至少要 1 分钟/秒，其余 0 起（0 = 关）。
    $min = 0
    switch ($key) {
      'hold'           { $min = 1 }
      'timeout'        { $min = 1 }
      'visual-slots'   { $min = 0 }
      'headless-slots' { $min = 0 }
      'idle-min'       { $min = 0 }
      'boot-grace-min' { $min = 0 }
    }
    $n = 0
    if (-not [int]::TryParse($val, [ref]$n)) {
      $warns += ("line " + $no + ": " + $key + " = '" + $val + "' is not an integer -- keeping the built-in default " + $script:GateDefaults[$key])
      continue
    }
    if ($n -lt $min) {
      $warns += ("line " + $no + ": " + $key + " = " + $n + " is below its minimum " + $min + " -- keeping the built-in default " + $script:GateDefaults[$key])
      continue
    }
    $vals[$key] = $n
  }
  return [pscustomobject]@{ Found = $true; Values = $vals; Warns = $warns; Path = $path }
}

$script:GateConf = Read-GateConf
# --json 时不往 stdout 打 NOTE / WARN（否则 JSON 前面多出几行就没法给脚本解析了）；
# 那几行改成 JSON 里的 confCreated / confWarns 字段，机器照样看得见。
if (-not $Json) {
  if ($script:GateConfCreated) { Write-Host ("NOTE   conf created: " + $script:GateConfCreated + " (编辑它就能改默认值，存盘即生效)") }
  foreach ($w in $script:GateConf.Warns) { Write-Host ("WARN   conf " + $w) }
}
# 命令行优先：param 里写死的默认值就是内置默认，主人没在命令行给的键才轮到 conf。
foreach ($k in @($script:GateConf.Values.Keys)) {
  $p = $script:GateConfParam[$k]
  if ($p) {
    $bound = $false
    foreach ($bn in @($PSBoundParameters.Keys)) { if ([string]$bn -ieq $p) { $bound = $true; break } }
    if ($bound) { continue }
  }
  $v = $script:GateConf.Values[$k]
  switch ($k) {
    'visual-slots'   { $VisualSlots = [int]$v }
    'headless-slots' { $HeadlessSlots = [int]$v }
    'hold'           { $Hold = [int]$v }
    'idle-min'       { $IdleMin = [int]$v }
    'boot-grace-min' { $BootGraceMin = [int]$v }
    'timeout'        { $Timeout = [int]$v }
  }
}
# status 上一行 config：把「此刻真正生效的默认值」和「它从哪来」摊开，改完 conf 一眼看出来。
$idleTxt = if ($IdleMin -gt 0) { ("idle-min=" + $IdleMin + " (reclaim at " + ($IdleMin * 60) + "s)") } else { "idle-min=0 (off)" }
$script:GateConfLine = ($idleTxt + "  boot-grace-min=" + $BootGraceMin + "  hold=" + $Hold + "  timeout=" + $Timeout + "  visual-slots=" + $VisualSlots + "  headless-slots=" + $HeadlessSlots)

# 根目录选法：MCGATE_ROOT 优先（自检与临时假根靠它）；其次 conf 里的 gate-root；
# 再其次沿用旧版写死的那个根（本机已有活槽时不丢现场）；最后才是 %LOCALAPPDATA%\mc-dev-gate。
$legacyRoot = "C:\Users\Administrator\.mc-dev-gate"
$confRoot = ""
if ($script:GateConf.Values.ContainsKey("gate-root")) { $confRoot = [string]$script:GateConf.Values["gate-root"] }
$root = $env:MCGATE_ROOT
if (-not $root -and $confRoot) {
  if (Test-GateRootDir $confRoot) { $root = $confRoot }
  else { Write-Host ("WARN   conf gate-root '" + $confRoot + "' cannot be created -- falling back to the default root") }
}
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
  $known = @("holder", "kind", "pid", "start", "deadline", "rundir", "clientpid", "idlecheck", "blind")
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
  return ConvertTo-GateSecs ($d - [datetime]::UtcNow).TotalSeconds
}

# How long has this slot gone without an aiscaffold API request?
# -1 = cannot tell (no --run-dir recorded, or the client never wrote a stamp).
function Get-IdleSecs($owner, [bool]$Quiet = $false) {
  if (-not (Test-IdleReclaimable $owner)) { return -1 }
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
  return ConvertTo-GateSecs $age
}

# 秒数裁到 Int32 范围。
# deadline 可以被人写成很远（selftest 里就写过 2099-01-01），(deadline - now).TotalSeconds
# 会到 20 亿以上，[int] 强转直接抛 "Value was too large or too small for Int32"，
# 结果是连 `mcgate status` 都会崩。这里裁到 [int]::MaxValue：上限约 68 年，够看，也不会溢出。
function ConvertTo-GateSecs([double]$Seconds) {
  if ([double]::IsNaN($Seconds) -or $Seconds -lt 0) { return 0 }
  if ($Seconds -gt [int]::MaxValue) { return [int]::MaxValue }
  return [int]$Seconds
}

# ---- path / process helpers ------------------------------------------------

# 槽目录名（visual-1 / headless-2）里的 kind 前缀必须和 owner.txt 记的 kind 一致。
# 2026-12-07: 以前完全不校验，`--kind visual` 却落在 headless-* 目录（或反过来）也照样跑，
# 于是 status/回收按目录名找、owner 却自称另一种 kind，两边对不上就成了没人认领的槽。
function Get-SlotDirKind([string]$slotName) {
  $i = $slotName.LastIndexOf("-")
  if ($i -le 0) { return "" }
  return $slotName.Substring(0, $i)
}

function Test-SlotKindMatch([string]$slotName, $owner) {
  $want = Get-SlotDirKind $slotName
  if (-not $want) { return $true }
  if ($null -eq $owner) { return $true }
  $have = [string]$owner.kind
  if ([string]::IsNullOrWhiteSpace($have)) { return $true }
  return ($have -ieq $want)
}

# 永远不可能触发，客户端也没有任何活动戳可看。blind=1 只是给人/工具看的一个标记，
# 真正判定的是 rundir 可不可读。
function Test-BlindOwner($owner) {
  if ($null -eq $owner) { return $true }
  $rd = [string]$owner.rundir
  if ([string]::IsNullOrWhiteSpace($rd)) { return $true }
  if ($rd -ieq "unknown") { return $true }
  return $false
}

# 这个槽能不能被 idle 回收：盲槽不行（没有可读的活动戳）。
function Test-IdleReclaimable($owner) {
  if (Test-BlindOwner $owner) { return $false }
  return $true
}

# 从 java 进程的命令行里反查它的工作目录（--gameDir / -Dfml.gameDir / --assetsDir）。
# 2026-12-07: attach 不再依赖调用方给对 --run-dir，能从客户端自己读出来。
function Get-ProcessGameDir([int]$ProcessId) {
  if ($ProcessId -le 0) { return "" }
  if ($script:ProcCache) {
    $hit = $script:ProcCache | Where-Object { $_.Pid -eq $ProcessId } | Select-Object -First 1
    if ($hit) {
      $gd = Get-CmdValue $hit.CommandLine "gameDir"
      if (-not $gd) { $gd = Get-CmdValue $hit.CommandLine "assetsDir" }
      if (-not $gd) { $gd = Get-CmdValue $hit.CommandLine "fml.gameDir" }
      if ($gd) { return ConvertTo-GatePath $gd }
    }
  }
  try {
    $procs = @(Get-CimInstance Win32_Process -Filter "Name='java.exe' or Name='javaw.exe'" -ErrorAction Stop)
  } catch { return "" }
  foreach ($x in $procs) {
    if ([int]$x.ProcessId -ne $ProcessId) { continue }
    $cl = [string]$x.CommandLine
    $gd = Get-CmdValue $cl "gameDir"
    if (-not $gd) { $gd = Get-CmdValue $cl "assetsDir" }
    if (-not $gd) { $gd = Get-CmdValue $cl "fml.gameDir" }
    if ($gd) { return ConvertTo-GatePath $gd }
  }
  return ""
}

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
    # 记了 pid 但进程已经没了，又没有 rundir 可以反查 -> 门对这个槽完全是瞎的。
    if (Test-BlindOwner $owner) { return "client=UNATTACHED (rundir unknown; idle reclaim off)" }
    return ("client=" + $cp + " (dead)")
  }
  $found = @(Get-SlotClients $owner)
  if ($found.Count -eq 1) { return ("client=" + $found[0] + " (alive)") }
  # 2026-12-07: 没有 clientpid 又没有 rundir 的槽就是幽灵窗口的来源（rundir 空 = 既读不到
  # 活动戳也反查不到客户端），status 必须把它喊出来，不能一句 not-recorded 带过。
  if (Test-BlindOwner $owner) { return "client=UNATTACHED (rundir unknown; idle reclaim off)" }
  if ($found.Count -gt 1) { return ("client=MULTI(" + ($found -join ",") + ") (alive)") }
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
  # conf 从哪来：报实际生效的那份路径（MCGATE_CONF / 同目录 / 全机），没文件就报内置默认值，
  # 方便一眼排查「改了没生效」——改错文件是这类问题最常见的原因。
  $confSrc = "built-in defaults (no conf file)"
  if ($script:GateConf.Path) {
    $confSrc = $script:GateConf.Path
    if (-not $script:GateConf.Found) { $confSrc = "missing: " + $script:GateConf.Path + " (built-in defaults)" }
  }
  if ($Json) {
    $items = @()
    foreach ($s in $slots) {
      $dir = Join-Path $root $s
      if (-not (Test-Path $dir)) {
        $items += ([ordered]@{ slot = $s; state = "free" })
        continue
      }
      $o = Read-Owner $dir
      $idle = Get-IdleSecs $o $true
      $ct = Get-SlotClientText $o
      $items += ([ordered]@{
        slot = $s
        state = "busy"
        holder = [string]$o.holder
        kind = [string]$o.kind
        pid = [string]$o.pid
        remaining = (Get-RemainingSecs $o)
        idle = $(if ($idle -ge 0) { $idle } else { $null })
        clientpid = [string]$o.clientpid
        rundir = [string]$o.rundir
        blind = (Test-BlindOwner $o)
        kindMismatch = (-not (Test-SlotKindMatch $s $o))
        unattached = ($ct -match "UNATTACHED")
        client = $ct
      })
    }
    $cnt = Get-McProcessCounts
    $doc = [ordered]@{
      ok = $true
      root = $root
      kind = $k
      conf = $confSrc
      confCreated = $script:GateConfCreated
      confWarns = @($script:GateConf.Warns)
      defaults = [ordered]@{
        idleMin = $IdleMin
        bootGraceMin = $BootGraceMin
        hold = $Hold
        timeout = $Timeout
        visualSlots = $VisualSlots
        headlessSlots = $HeadlessSlots
      }
      slots = $items
      clients = $cnt.Clients
      tests = $cnt.Tests
    }
    Write-Output ($doc | ConvertTo-Json -Depth 6 -Compress)
    return
  }
  Write-Output ("gate root : " + $root)
  Write-Output ("kind      : " + $k)
  Write-Output ("config    : " + $confSrc + "  " + $script:GateConfLine + "  (keys absent from the conf use the built-in defaults)")
  foreach ($s in $slots) {
    $dir = Join-Path $root $s
    if (Test-Path $dir) {
      $o = Read-Owner $dir
      $left = Get-RemainingSecs $o
      $idleTxt = ""
      $idle = Get-IdleSecs $o
      if ($IdleMin -gt 0 -and $idle -ge 0) { $idleTxt = "  idle=" + [int]$idle + "s (reclaim at " + ($IdleMin * 60) + "s)" }
      $blindTxt = ""
      if (Test-BlindOwner $o) { $blindTxt = "  blind=1" }
      $kindTxt = ""
      if (-not (Test-SlotKindMatch $s $o)) {
        $kindTxt = "  KIND-MISMATCH(dir=" + (Get-SlotDirKind $s) + " recorded=" + $o.kind + ")"
      }
      Write-Output ("  [" + $s + "] BUSY   holder=" + $o.holder + "  pid=" + $o.pid + "  remaining=" + $left + "s" + $idleTxt + $blindTxt + $kindTxt + "  " + (Get-SlotClientText $o))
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
    if (-not (Test-SlotKindMatch $targetSlot $target)) {
      Write-Output ("ERROR: slot dir " + $targetSlot + " says kind=" + (Get-SlotDirKind $targetSlot) + " but owner.txt records kind=" + $target.kind + "; fix or release the slot first (mcgate release --holder " + $Holder + ")")
      exit 3
    }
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
    # 2026-12-07: attach 自己补 rundir -- 槽里没有 rundir 就没法看活动戳、也没法在回收时
    # 找回客户端，attach 正好手里有真实 PID，顺手从命令行反查一次，别再依赖调用方给对。
    $rundirTxt = ""
    if ($RunDir) {
      $target.rundir = (ConvertTo-GatePath $RunDir)
      $rundirTxt = " rundir=" + $target.rundir + " (from --run-dir)"
    } elseif (Test-BlindOwner $target) {
      $gd = Get-ProcessGameDir $cp
      if ($gd) {
        $target.rundir = $gd
        $rundirTxt = " rundir=" + $gd + " (probed from client command line)"
      } else {
        $target.rundir = "unknown"
        $rundirTxt = " rundir=unknown (probe failed)"
        Write-Output ("WARN: slot holder=" + $Holder + " has clientpid but no rundir; idle reclaim will stay off")
      }
    }
    if (Test-BlindOwner $target) { $target.blind = "1" } else { $target.blind = "0" }
    Write-Owner $targetDir $target
    Write-Output ("ATTACHED slot=" + $targetSlot + " holder=" + $Holder + " client=" + $cp + $rundirTxt)
    exit 0
  }
  "verify" {
    # Read-only: does this holder own the slot right now? (mcadb --no-gate asks this.)
    if (-not $Holder) { Write-Output "ERROR: --holder <name> required"; exit 1 }
    foreach ($s in $slots) {
      $dir = Join-Path $root $s
      if (-not (Test-Path $dir)) { continue }
      $o = Read-Owner $dir
      if ($o.holder -eq $Holder) {
        if (-not (Test-SlotKindMatch $s $o)) {
          Write-Output ("UNSAFE slot=" + $s + " holder=" + $Holder + ": dir kind=" + (Get-SlotDirKind $s) + " != recorded kind=" + $o.kind)
          if ($Strict) { exit 1 }
        }
        # 2026-12-07: 持槽不等于安全。盲槽（没有 rundir）的 idle 回收永远不触发，
        # deadline 到了也杀不到进程，窗口就挂到天荒地老。strict 下直接判不安全。
        if (Test-BlindOwner $o) {
          Write-Output ("slot is blind: no clientpid/rundir, idle reclaim off")
          Write-Output ("UNSAFE slot=" + $s + " holder=" + $Holder + " rundir='" + $o.rundir + "' clientpid='" + $o.clientpid + "'")
          if ($Strict) { exit 1 }
          Write-Output ("OK slot=" + $s + " holder=" + $Holder + " (not strict: blind slot accepted)")
          exit 0
        }
        Write-Output ("OK slot=" + $s + " holder=" + $Holder)
        exit 0
      }
    }
    Write-Output ("NO slot=" + $Kind + " holder=" + $Holder)
    exit 1
  }
  "acquire" {
    if (-not $Holder) { Write-Output "ERROR: --holder <name> required (put your task name here so others can see who holds it)"; exit 1 }
    # A visual slot without a run dir can never be idle-reclaimed (no stamp to look at),
    # and it can never find its client again -- that is how stale windows piled up.
    if ($Kind -eq "visual" -and -not $RunDir -and -not $NoIdleCheck) {
      Write-Output "ERROR: visual slots require --run-dir <worktree>/run (idle reclaim would be impossible); pass --no-idle-check --accept-blind-slot to override"
      exit 1
    }
    # 2026-12-07: --no-idle-check 以前只打一条 WARNING 就发槽，于是有人拿到一个既看不到
    # 活动戳、又找不回客户端的槽（现场：owner.txt 里 rundir= clientpid= idlecheck=0），
    # 4 分钟空闲回收永远不触发，deadline 到了也只删 owner.txt，窗口就成了没人管的幽灵。
    # 现在这条路必须显式确认，缺了确认值直接拒绝。
    if ($Kind -eq "visual" -and -not $RunDir -and -not $AcceptBlindSlot) {
      Write-Output "ERROR: a visual slot without --run-dir is a blind slot: idle reclaim and client reclaim both stop working, so the window keeps running until the deadline. Pass --accept-blind-slot if you really want it (and free it by hand), or pass --run-dir <worktree>/run"
      exit 1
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
            rundir = (ConvertTo-GatePath $RunDir)
            clientpid = ""
            idlecheck = "1"
            blind = "0"
          }
          # 盲槽（没有 rundir）必须同时标 idlecheck=0 与 blind=1，status / verify / selftest
          # 都靠这两个字段一眼认出「这个槽门管不了」。
          if ($NoIdleCheck -or -not $RunDir) { $body.idlecheck = "0" }
          if (-not $RunDir) { $body.blind = "1" }
          Write-Owner $dir $body
          $blindTxt = ""
          if ($body.blind -eq "1") { $blindTxt = " blind=1 (no rundir: idle reclaim off, free this slot by hand)" }
          Write-Output ("ACQUIRED slot=" + $s + " holder=" + $Holder + " hold=" + $Hold + "min deadline=" + $deadline.ToString("o") + $blindTxt)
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
    Write-Output "  mcgate status  [--kind visual|headless] [--visual-slots N] [--headless-slots N] [--no-kill] [--json]"
    Write-Output "  mcgate acquire --holder <name> [--kind visual|headless] [--hold <minutes>] [--timeout <seconds>] [--run-dir <client run dir>] [--no-idle-check --accept-blind-slot]"
    Write-Output "  mcgate attach  --holder <name> [--client-pid <pid>] [--run-dir <client run dir>] [--kind visual]"
    Write-Output "  mcgate verify  --holder <name> [--kind visual] [--strict]"
    Write-Output "  mcgate renew   --holder <name> [--hold <minutes>]"
    Write-Output "  mcgate release --holder <name> [--kind ...] [--force]"
    Write-Output ""
    Write-Output "  gate root : %MCGATE_ROOT% if set; else gate-root from mcgate.conf; else %LOCALAPPDATA%\mc-dev-gate"
    Write-Output "              (on a machine that already has <user home>\.mc-dev-gate, that old root is kept"
    Write-Output "               so slots acquired before this change are not lost). All slots live under the root."
    Write-Output ""
    Write-Output "  mcgate.conf : 'KEY = value' defaults, ONE file for the whole machine:"
    Write-Output "              %LOCALAPPDATA%\mc-dev-gate\mcgate.conf  -- auto-created on first run (UTF-8 with BOM,"
    Write-Output "              every key commented in Chinese). Edit + save is enough: the next mcgate command reads"
    Write-Output "              it, nothing to restart. A malformed line only WARNs and keeps that key's built-in"
    Write-Output "              default -- a broken conf never stops the gate. Keys absent from the file keep the"
    Write-Output "              built-in defaults (mcgate status prints the effective file + values on its config line)."
    Write-Output "              Keys: visual-slots, headless-slots, hold, idle-min, boot-grace-min, timeout, gate-root."
    Write-Output "              Want one repo configured differently? Put a mcgate.conf next to mcgate.ps1 -- it wins"
    Write-Output "              over the machine file (but is never auto-created). %MCGATE_CONF%=<path> wins over both."
    Write-Output ""
    Write-Output "  visual   = 1 slot (--visual-slots N)  : ./gradlew runClient (opens a window, ~2.5GB; 同时只允许一个客户端，第二个请求自动排队)"
    Write-Output "  headless = 2 slots (--headless-slots N): ./gradlew runData | runGameTestServer (no window, ~1.5GB)"
    Write-Output ""
    Write-Output "  --visual-slots N   : number of visual slots (default 1). Each slot is one window."
    Write-Output "  --headless-slots N : number of headless slots (default 2)."
    Write-Output "  --idle-min N : reclaim a slot whose client has made no aiscaffold request for N minutes"
    Write-Output "                 (default 3, 0 = off; overridable in mcgate.conf as idle-min). Needs --run-dir so the stamp file can be found."
    Write-Output "  --boot-grace-min N : a slot whose client has never written a stamp keeps the slot for N"
    Write-Output "                 minutes before --idle-min applies (default 10; covers a cold build + boot)."
    Write-Output "  --run-dir D  : the client run dir holding aiscaffold-activity.txt (usually <worktree>\run)"
    Write-Output "                 Required for visual slots: without it the gate can neither see the client"
    Write-Output "                 going idle nor find the window again."
    Write-Output "  --no-idle-check : create a visual slot without a run dir anyway (no idle reclaim)."
    Write-Output "                 A visual slot without --run-dir is a BLIND slot: idle reclaim and client"
    Write-Output "                 reclaim both stop working, so nothing frees it before the deadline."
    Write-Output "                 It now needs --accept-blind-slot as an explicit confirmation."
    Write-Output "  --accept-blind-slot : confirm you really want a blind slot (visual + no --run-dir)."
    Write-Output "  --strict    : verify treats a blind slot (no clientpid/rundir) as UNSAFE and exits 1."
    Write-Output "  --json      : status prints one JSON document instead of the human report."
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
