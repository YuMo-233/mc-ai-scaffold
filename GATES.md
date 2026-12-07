# GATES.md — AI Scaffold 验收门禁

每条门禁都必须能原样复制执行。EXPECT 是判定标准，不是描述。

## 机器判（每次提交前必须全绿）

- [ ] G1: 编译打包通过
  - CHECK: `./gradlew build --console=plain`
  - EXPECT: 输出包含 `BUILD SUCCESSFUL`
  - CWD: .

- [ ] G2: jar 产物存在
  - CHECK: `ls build/libs/aiscaffold-*.jar`
  - EXPECT: 输出包含 `aiscaffold-1.0.0.jar`
  - CWD: .

- [ ] G3: 数据生成不崩
  - CHECK: `./gradlew runData --console=plain`
  - EXPECT: 输出包含 `BUILD SUCCESSFUL`
  - CWD: .

- [ ] G4: mod 元数据正确
  - CHECK: `unzip -p build/libs/aiscaffold-1.0.0.jar META-INF/neoforge.mods.toml`
  - EXPECT: 输出包含 `modId="aiscaffold"`
  - CWD: .

- [ ] G5: 无第三方依赖（v1 刻意保持零依赖）
  - CHECK: `unzip -l build/libs/aiscaffold-1.0.0.jar | grep -c "META-INF/jarjar/"`
  - EXPECT: 输出 `0`
  - CWD: .

## 半自动（能起服务器就能验）

- [ ] G6: 本地 HTTP 服务起来
  - CHECK: 先启动 `./gradlew runServer --console=plain`，等日志出现 `Done (`，另开终端执行 `curl -s http://127.0.0.1:25599/api/health`
  - EXPECT: 返回 JSON 包含 `"ok":true`
  - CWD: .

- [ ] G7: 函数列表可查
  - CHECK: `curl -s http://127.0.0.1:25599/api/functions`
  - EXPECT: 返回 JSON 包含 `mc.getBlock` 与 `mc.setBlock`
  - CWD: .

- [ ] G8: 调用内置函数能改世界
  - CHECK: `curl -s -X POST http://127.0.0.1:25599/api/call -H "Content-Type: application/json" -d '{"name":"mc.setBlock","args":{"x":0,"y":64,"z":0,"block":"minecraft:stone"}}'`
  - EXPECT: 返回 JSON 包含 `"ok":true`
  - CWD: .

## 只能人工看

- [ ] G9: 进游戏 `/scaffold list`、`/scaffold state` 能正常显示，不卡聊天。
- [ ] G10: 进游戏 `/scaffold call mc.getBlock {"x":0,"y":64,"z":0}` 能用。
- [ ] G11: 端口被占用时只打警告、游戏不崩。

## 客户端控制层（ADB 风格，需要客户端窗口）

- [ ] G12: 截图是 PNG 且尺寸对
  - CHECK: 先启动 `./gradlew runClient --console=plain`，进到世界里，另开终端执行 `curl -s -o shot.png -w "%{http_code}" http://127.0.0.1:25599/api/screen/shot`
  - EXPECT: 输出 `200`，且 `file shot.png` 是 PNG
  - CWD: .

- [ ] G13: 控件树能列出来
  - CHECK: 标题界面 `curl -s http://127.0.0.1:25599/api/screen/ui`，进背包后同上
  - EXPECT: 标题界面至少 1 个 `type=Button`；背包界面的 `screen` 含 `InventoryScreen` 且至少 1 个 `type=Slot`
  - CWD: .

- [ ] G14: 点按钮能跳界面
  - CHECK: `curl -s -X POST http://127.0.0.1:25599/api/input/tap -H "Content-Type: application/json" -d '{"x":640,"y":180}'` 后看 `/api/screen/ui` 的 screen
  - EXPECT: 标题界面点「单人游戏」后 `screen` 变为 `SelectWorldScreen`（坐标按实际按钮位置调）
  - CWD: .

- [ ] G15: 按 E 开/关背包
  - CHECK: `curl -s -X POST http://127.0.0.1:25599/api/input/key -H "Content-Type: application/json" -d '{"key":"KEYCODE_E"}'`
  - EXPECT: 世界内执行后 `/api/screen/ui` 的 `screen` 含 `InventoryScreen`，再按一次恢复为 `null`
  - CWD: .

- [ ] G16: 打字能发聊天
  - CHECK: `curl -s -X POST http://127.0.0.1:25599/api/input/text -H "Content-Type: application/json" -d '{"text":"scaffold hello"}'` 再 `curl -s -X POST http://127.0.0.1:25599/api/input/key -H "Content-Type: application/json" -d '{"key":"KEYCODE_ENTER"}'`
  - EXPECT: 游戏里出现「scaffold hello」这条聊天消息
  - CWD: .

- [ ] G17: 进存档 / 退世界
  - CHECK: `curl -s -X POST http://127.0.0.1:25599/api/game/create -H "Content-Type: application/json" -d '{"name":"scaffold测试"}'` 再 `curl -s http://127.0.0.1:25599/api/state`
  - EXPECT: `/api/state` 的 `player` 非 null；随后 `curl -s -X POST http://127.0.0.1:25599/api/game/leave` 能退回标题界面
  - CWD: .

## 只能人工看（客户端层）

- [ ] G18: 游戏窗口最小化或失焦时，tap 依然生效，且用户鼠标键盘没被抢。

## AI 接管层（失焦不暂停 + 接管按钮 + 人类输入拦截）

- [ ] G19: 失焦不暂停
  - CHECK: 进单人世界后，隔几秒两次 `curl -s http://127.0.0.1:25599/api/state` 比 `world.time`
  - EXPECT: 两次 `time` 不同（窗口失焦也不暂停）
  - CWD: .

- [ ] G20: AI 操作时人类点击/拖动不影响 AI
  - CHECK: 发一次 `POST /api/input/tap` 进入 AI 态后，人工在窗口里点几下/拖几把，再比 `/api/state` 的 `player.x/y/z` 与 `/api/screen/ui` 的 `screen`
  - EXPECT: 点击前后玩家位置与界面一致（人类输入被拦截）
  - CWD: .

- [ ] G21: 人点接管后 AI 不会自动抢回
  - CHECK: 人工点「接管」后 `curl -s http://127.0.0.1:25599/api/control` 的 `state`；再 `curl -s -X POST http://127.0.0.1:25599/api/input/tap -H "Content-Type: application/json" -d '{"x":640,"y":360}'` 看返回；随后 `curl -s -X POST http://127.0.0.1:25599/api/control -H "Content-Type: application/json" -d '{"state":"ai"}'` 再 tap
  - EXPECT: 接管后 `state=human` 且 tap 返回 `human_control`（AI 输入被拒）；显式 `state=ai` 后 tap 正常执行、按钮重新出现
  - CWD: .

- [ ] G22（关键）: 截图不含接管按钮
  - CHECK: AI 态下 `curl -s -o api.png http://127.0.0.1:25599/api/screen/shot`，取接管按钮矩形内像素；再用窗口截屏（BitBlt/系统截图）取同点像素
  - EXPECT: API 截图里按钮底色（navy）像素计数 = 0；窗口截图同点是按钮颜色；即 API 截图与窗口截图该点不同（按钮在截图图层之上，不进帧缓冲）
  - CWD: .

- [ ] G23: 接管按钮在屏幕顶部居中、文字清晰、AI 操作时始终可见，点一下即把控制权交回人类（人工看）。

- [ ] G24: AI 点不到接管按钮
  - CHECK: AI 态下 `POST /api/input/tap` 打接管按钮矩形中心（连打 3 次），每次后 `curl -s http://127.0.0.1:25599/api/control`
  - EXPECT: `state` 始终为 `ai`（AI 的自动化点击穿透到下面游戏内容，触发不了接管）；`/api/screen/ui` 里不含接管按钮节点
  - CWD: .

## 指令直通（不经过聊天框）

- [ ] G25: `/api/clientcommand` 能发服务端指令
  - CHECK: 在游戏内 `curl -s -X POST http://127.0.0.1:25599/api/clientcommand -H "Content-Type: application/json" -d '{"command":"/time set day"}'`，随后 `curl -s http://127.0.0.1:25599/api/state`
  - EXPECT: 返回 `{"ok":true,"executed":"server"}`；`/api/state` 的 `world.time` 落在 0–12000（白天）
  - CWD: .

- [ ] G26: `/api/clientcommand` 能发客户端指令
  - CHECK: `curl -s http://127.0.0.1:25599/api/screen/state` 记 `clientPingCount`，再 `curl -s -X POST http://127.0.0.1:25599/api/clientcommand -H "Content-Type: application/json" -d '{"command":"/aiscaffoldclient ping"}'`，最后再读一次
  - EXPECT: 返回 `{"ok":true,"executed":"client"}`；`clientPingCount` 比调用前多 1，聊天栏出现 `[aiscaffold] 客户端指令通道正常`
  - CWD: .

## 用户设置还原（不悄悄改玩家自己的选项）

- [ ] G31: 关掉失焦不暂停后能还原玩家原值
  - CHECK: 先确认 `run/options.txt` 里 `pauseOnLostFocus:true`，`./gradlew runClient` 起来后日志出现「已关闭失焦自动暂停」；正常关掉游戏窗口退出，再看退出日志与 `run/options.txt`；`git diff --stat` 确认 `AiscaffoldClient.java` 与 `AiControl.java` 都动过
  - EXPECT: `./gradlew build` 成功；退出日志出现「已还原「窗口失焦自动暂停」为玩家原值 pauseOnLostFocus=true（客户端退出）」；`options.txt` 里仍是 `pauseOnLostFocus:true`（玩家设置没被悄悄改掉）
  - CWD: .

## 接管按钮反馈（悬停高亮 + 音效，Item #48）

- [ ] G32: 鼠标悬在接管按钮上时走高亮分支
  - CHECK: `./gradlew runClient`（端口用 `-Daiscaffold.port=25601`），进 AI 态后把鼠标移到按钮矩形内，日志里找「接管按钮悬停」；`curl -s http://127.0.0.1:25601/api/control` 看 `hover` 字段
  - EXPECT: `./gradlew build` 成功；日志出现 `接管按钮悬停：false -> true`；`/api/control` 的 `hover` 变成 `true`（鼠标移出后回到 `false`，且不会每 tick 重复打印）
  - CWD: .

- [ ] G33: 三处音效都接在 `client.soundEnabled` 上
  - CHECK: `grep -n "UI_BUTTON_CLICK\|EXPERIENCE_ORB_PICKUP" src/main/java/com/yumo233/aiscaffold/client/AiControl.java`；再把 `run/config/aiscaffold-common.toml` 的 `[client] soundEnabled` 改成 `false` 重启，重复悬停 / 点击 / 切 AI
  - EXPECT: 代码里能看到三处播放（悬停进入 `UI_BUTTON_CLICK` vol 0.35、点击接管 `UI_BUTTON_CLICK` vol 1.0、切到 AI `EXPERIENCE_ORB_PICKUP` vol 0.5）；`soundEnabled=false` 时日志出现「跳过 … 音效」且没有声音
  - CWD: .

- [ ] G34: AI 态下点击不改玩家视角
  - CHECK: 进 AI 态，记 `curl -s http://127.0.0.1:25601/api/state` 里的 `player.yaw/pitch`，`POST /api/input/tap` 打屏幕中心 20 次，再读一次
  - EXPECT: `yaw/pitch` 变化都在 ±0.001 之内（AI 操作期间人类鼠标输入被拦住）
  - CWD: .

- [ ] G35: AI 态下点标题界面不生效
  - CHECK: 回到标题界面并进 AI 态，`POST /api/input/tap` 打「单人游戏」按钮矩形 5 次，每次后读 `/api/screen/ui`
  - EXPECT: `screen` 始终是 `TitleScreen`（AI 的点击穿透到标题界面，不会被当成玩家的界面操作）
  - CWD: .

## 发现层（mc.mods / mc.registry，Item #49）

- [ ] G36: `mc.mods` 能列出全部已加载模组
  - CHECK: `curl -s -X POST http://127.0.0.1:25601/api/call -H "Content-Type: application/json" -d '{"fn":"mc.mods"}'`
  - EXPECT: `{"ok":true,...}`，`mods` 里同时有 `"id":"minecraft"` 与 `"id":"aiscaffold"`，每条含 `id/displayName/version/side/scaffoldFunctions/registry`
  - CWD: .

- [ ] G37: `mc.registry` 默认只给统计
  - CHECK: `curl -s -X POST http://127.0.0.1:25601/api/call -H "Content-Type: application/json" -d '{"fn":"mc.registry","args":{"mod":"minecraft"}}'`
  - EXPECT: `types` 里各 type 的计数总和 ≤ 5000；响应里不含任何条目名（没有 `items`/`sample` 这种带 `namespace:path` 的数组）
  - CWD: .

- [ ] G38: `mc.registry` 的 `full=1` 能给条目名
  - CHECK: `curl -s -X POST http://127.0.0.1:25601/api/call -H "Content-Type: application/json" -d '{"fn":"mc.registry","args":{"mod":"minecraft","type":"item","full":1}}'`（工单原写法是 `mod":"aiscaffold"`，见报告说明）
  - EXPECT: `total ≥ 100`，`items` 里每条都是 `minecraft:` 开头的 `namespace:path`
  - CWD: .

- [ ] G39: 标题界面（没有世界）也能查发现层
  - CHECK: 停在标题界面，确认 `/api/state` 的 `world` 为 `false`，再 `curl -s -X POST http://127.0.0.1:25601/api/call -H "Content-Type: application/json" -d '{"fn":"mc.mods"}'` 并计时
  - EXPECT: 仍然 `{"ok":true,...}`，且响应时间 < 2s（不碰 `SingleplayerServer`，不 NPE）
  - CWD: .

- [ ] G40: 加发现层不回归
  - CHECK: `./gradlew build` + `curl -s http://127.0.0.1:25601/api/functions`，并跑 G1–G26
  - EXPECT: build 成功；原有的 24 个函数（12 `mc.*` + 12 `client.*`）行为与 `builtin/mod/scope/params` 字段完全不变，只多出 `mc.mods` 与 `mc.registry` 两个（客户端合计 26 个）；G1–G26 全绿
  - CWD: .

## 注解自动挂函数（@ScaffoldExpose，Item #50）

- [ ] G41: `@ScaffoldExpose` 的方法能自动变成函数并调用
  - CHECK: `curl -s http://127.0.0.1:25601/api/functions | grep exposeProbe`，再 `curl -s -X POST http://127.0.0.1:25601/api/call -H "Content-Type: application/json" -d '{"name":"aiscaffold.exposeProbe","args":{"tag":"hello"}}'`
  - EXPECT: 函数表里有 `aiscaffold.exposeProbe`（带 `"exposed":true`）；调用返回 `{"ok":true,"result":{"tag":"hello","n":1}}`；日志有「已挂载注解函数」
  - CWD: .

- [ ] G42: 注解函数可以被手动注册覆盖
  - CHECK: `ScaffoldSelfTest.registerManualOverrides()` 在扫描之后用 `ScaffoldApi.register` 注册同名 `aiscaffold.overrideProbe`；`curl -s -X POST http://127.0.0.1:25601/api/call -H "Content-Type: application/json" -d '{"name":"aiscaffold.overrideProbe","args":{"tag":"x"}}'`，再看 `/api/functions`
  - EXPECT: 启动不抛 `function already registered`；函数表里只有一条 `aiscaffold.overrideProbe` 且不再带 `"exposed":true`；调用返回 `{"ok":true,"result":{"from":"manual","tag":"x"}}`
  - CWD: .

- [ ] G43: 没注解的方法不会被挂上
  - CHECK: `curl -s http://127.0.0.1:25601/api/functions | grep unannotatedProbe`
  - EXPECT: 没有任何输出（`ScaffoldSelfTest.unannotatedProbe` 是 public static 但没有注解，必须被忽略）
  - CWD: .

- [ ] G44: 非静态的注解方法被拒绝
  - CHECK: `grep -n "annotatedInstanceProbe" run/logs/latest.log`，并确认 `/api/functions` 里没有它
  - EXPECT: 日志出现 `ScaffoldSelfTest.annotatedInstanceProbe 不是 static，@ScaffoldExpose 拒绝非静态方法` 的 WARN；函数表里没有 `aiscaffold.annotatedInstanceProbe`
  - CWD: .

- [ ] G45: 加注解层不回归
  - CHECK: `./gradlew build` + `./gradlew runData`，再跑 G1–G44
  - EXPECT: 两条命令都成功；G1–G44 全绿，`dependencies {}` 仍为空、jar 里没有 `META-INF/jarjar/`
  - CWD: .

## mcadb 命令行客户端（bin/mcadb.cmd）

清单：Windows 单文件 `bin/mcadb.cmd`，cmd 引导段 + 内嵌 UTF-8 PowerShell 尾段，零构建零依赖，HTTP 走系统自带 `curl.exe`。子命令 `devices / status / functions / call / command / shot / ui / control`，`-s <id>` 选实例。退出码：0 成功、1 参数错、2 连不上、3 服务端 `ok:false`。只连 `127.0.0.1`；注册表默认 `%APPDATA%\aiscaffold\instances.json`，可用 `AISCAFFOLD_HOME` 覆盖（值应为含 `instances.json` 的目录，对齐 `-Daiscaffold.home`）。

- [ ] G27: mcadb 能列实例并调用函数
  - CHECK: 先起一个客户端实例（`./gradlew runClient`），再执行 `bin/mcadb.cmd devices`，然后 `bin/mcadb.cmd call mc.getBlock '{"x":0,"y":64,"z":0}'`
  - EXPECT: `devices` 打印表头 `ID PORT SIDE WORLD PLAYER` 且含当前实例一行（如 id 为玩家名 `Dev`、port 25599）；`call` 输出 `"ok":  true` 且带 `block` 字段，退出码 0
  - CWD: .

- [ ] G28: 实例选择规则（0 / 1 / 多）
  - CHECK: (a) 空注册表：`mkdir -p .tmp-g28-empty && AISCAFFOLD_HOME=.tmp-g28-empty bin/mcadb.cmd devices`；(b) 单实例：`bin/mcadb.cmd status`（只有一个实例时省略 `-s`）；(c) 多实例：造两份条目后不给 `-s`，`mkdir -p .tmp-g28-two && printf '%s' '[{"id":"alpha","port":25601,"side":"client","world":"w1","player":"Alice","startedAt":1,"pid":4},{"id":"beta","port":25602,"side":"client","world":"w2","player":"Bob","startedAt":2,"pid":4}]' > .tmp-g28-two/instances.json && AISCAFFOLD_HOME=.tmp-g28-two bin/mcadb.cmd devices && AISCAFFOLD_HOME=.tmp-g28-two bin/mcadb.cmd status`
  - EXPECT: (a) 输出「没有运行中的实例」，退出码 0；(b) 正常返回 `{"ok":true,...}`，退出码 0；(c) `devices` 列出 alpha 与 beta 两行；`status` 不给 `-s` 时报「检测到多个实例，请用 -s <id> 指定」并列出候选 alpha/beta，退出码 1；再加 `-s alpha` 则按该实例端口连（若端口无监听则退出码 2）
  - CWD: .

- [ ] G29: 截图落盘 + 接管往返
  - CHECK: `bin/mcadb.cmd shot -o a.png`；然后 `bin/mcadb.cmd control human`，`bin/mcadb.cmd control`，`bin/mcadb.cmd call client.tap '{"x":10,"y":10}'`，最后 `bin/mcadb.cmd control ai`
  - EXPECT: `a.png` 前 4 字节为 PNG 魔数 `89 50 4E 47`（文件类型确为 PNG）；`control human` 返回 `"state": "human"` 且 `control` 读回 `human`；HUMAN 下 `call client.tap` 返回 `"ok": false`、`"error": "human_control"`，退出码 3；`control ai` 复位为 `ai`，退出码 0
  - CWD: .

- [ ] G30: 双击可用、中文不乱码、帮助可读（人工）
  - CHECK: 在资源管理器里双击 `bin/mcadb.cmd`（等价于无参运行），或终端执行 `bin/mcadb.cmd -h`
  - EXPECT: 窗口正常启动并打印帮助，中文标题/用法不出现「豆腐块」或问号乱码；无参双击时窗口以 `pause` 停留不秒关；帮助列出 8 个子命令与退出码说明，退出码 0
  - CWD: .

## mcadb launch / stop（一条指令起客户端并占住窗口槽）

清单：`bin/mcadb.cmd launch` 把「拿窗口闸（`mcgate acquire`）」和「起 `gradlew runClient`」焊成一条指令——拿槽 → 起客户端 → 等 `/api/health` 回 `"ok": true` → 打一行 JSON 退出，客户端继续在后台跑；`stop` 只按启动记录 `run/.mcadb-launch.json` 里的 PID 精确收尾并还槽。端口走 `run/config/aiscaffold-common.toml`（`./gradlew runClient -Dfoo=bar` 只进 Gradle 自己的 JVM，改配置文件是唯一不依赖 Gradle 的传参方式），只改 `[http]` 段里 `port =` 那一行、写临时文件再原子改名，其它字节一律照抄。幂等：记录里的 PID 活着、且该端口 `/api/health` 真回 `ok` 时不再起第二个（`--port` 与记录端口不同只 warning，照样复用）。退出码补充：`0` 成功（含 `"already":true`）、`1` 参数错或无启动记录、`4` 窗口槽被占（超时，一个客户端都不起）、`5` 客户端就绪超时。拿到槽之后任何失败路径都先还槽再退（try/finally）。

L1–L8 用假根假实例跑，不需要真客户端。夹具（Git Bash 里执行一次，只落 `%TEMP%/mcadb-gates`）：

```bash
T="$(cygpath -u "${TEMP:-/tmp}")/mcadb-gates"; rm -rf "$T"; mkdir -p "$T"
FAKE="$T/fake-client.ps1"
cat > "$FAKE" <<'FAKE'
param(
  [Parameter(Mandatory=$true)][string]$ProjectDir,
  [string]$Serial = 'Steve',
  [string]$Marker = 'net.minecraft.client.main.Main'
)
$ErrorActionPreference = 'Stop'
$runDir = Join-Path $ProjectDir 'run'
if (-not (Test-Path $runDir)) { New-Item -ItemType Directory -Path $runDir -Force | Out-Null }
$port = 25599
$cfgToken = ''
$cfg = Join-Path $runDir 'config\aiscaffold-common.toml'
if (Test-Path $cfg) {
  $inHttp = $false
  foreach ($line in [IO.File]::ReadAllLines($cfg)) {
    if ($line -match '^\s*\[([^\]]+)\]') { $inHttp = ($Matches[1].Trim() -eq 'http'); continue }
    if ($inHttp -and $line -match '^\s*port\s*=\s*(\d+)') { $port = [int]$Matches[1]; continue }
    if ($inHttp -and $line -match '^\s*token\s*=\s*"(.*)"') { $cfgToken = $Matches[1] }
  }
}
$now = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
[IO.File]::WriteAllText((Join-Path $runDir 'aiscaffold-activity.txt'), [string]$now)
$home2 = $env:AISCAFFOLD_HOME
if (-not $home2) { $home2 = Join-Path $env:APPDATA 'aiscaffold' }
if (-not (Test-Path $home2)) { New-Item -ItemType Directory -Path $home2 -Force | Out-Null }
$regFile = Join-Path $home2 'instances.json'
$list = @()
if (Test-Path $regFile) {
  try { $raw = [IO.File]::ReadAllText($regFile); if ($raw.Trim().Length -gt 0) { $list = @($raw | ConvertFrom-Json) } } catch { $list = @() }
}
$list = @($list | Where-Object { $_.id -and [string]$_.id -ne $Serial })
$list += [PSCustomObject]@{ id = $Serial; port = $port; side = 'client'; world = 'FakeWorld'; player = $Serial; startedAt = $now; pid = $PID }
[IO.File]::WriteAllText($regFile, (ConvertTo-Json -InputObject @($list) -Depth 5), (New-Object Text.UTF8Encoding($false)))
Add-Content -LiteralPath (Join-Path $runDir 'fake-client-spawns.log') -Value ("pid=$PID port=$port marker=$Marker")
$listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, $port)
$listener.Start()
while ($true) {
  $tcp = $listener.AcceptTcpClient()
  try {
    $stream = $tcp.GetStream()
    $stream.ReadTimeout = 3000
    $buf = New-Object byte[] 4096
    $n = $stream.Read($buf, 0, $buf.Length)
    $reqText = [Text.Encoding]::UTF8.GetString($buf, 0, $n)
    if ($cfgToken -and $reqText -notmatch ('X-Scaffold-Token:\s*' + [regex]::Escape($cfgToken))) {
      $deny = '{"ok":false,"error":"unauthorized"}'
      $r = "HTTP/1.1 403 Forbidden`r`nContent-Length: $([Text.Encoding]::UTF8.GetByteCount($deny))`r`nConnection: close`r`n`r`n" + $deny
      $b = [Text.Encoding]::UTF8.GetBytes($r); $stream.Write($b, 0, $b.Length); $stream.Flush(); $tcp.Close(); continue
    }
    $body = '{"ok":true,"mod":"aiscaffold","version":"1.0.0","port":' + $port + ',"side":"client","world":true,"client":true,"instance":"' + $Serial + '","functions":0}'
    $resp = "HTTP/1.1 200 OK`r`nContent-Type: application/json`r`nContent-Length: $([Text.Encoding]::UTF8.GetByteCount($body))`r`nConnection: close`r`n`r`n" + $body
    $bytes = [Text.Encoding]::UTF8.GetBytes($resp)
    $stream.Write($bytes, 0, $bytes.Length); $stream.Flush()
  } catch { }
  finally { $tcp.Close() }
}
FAKE
mkproj() {  # $1=目录 $2=端口 $3=dead（gradlew 立刻退出，不装假客户端）
  local d="$1" p="$2" dead="${3:-}"
  mkdir -p "$d/run/config"
  printf '[http]\r\nenabled = true\r\nport = %s\r\n' "$p" > "$d/run/config/aiscaffold-common.toml"
  if [ "$dead" = "dead" ]; then
    printf '@echo off\r\necho dead gradlew\r\nexit /b 0\r\n' > "$d/gradlew.bat"
  else
    printf '@echo off\r\npowershell -NoProfile -ExecutionPolicy Bypass -File "%s" -ProjectDir "%%~dp0." -Marker net.minecraft.client.main.Main\r\n' "$(cygpath -w "$FAKE")" > "$d/gradlew.bat"
  fi
  printf '// fake\r\n' > "$d/build.gradle"
}
TW="$(cygpath -w "$T")"
GATE="$(cygpath -w 'C:\Users\Administrator\.orca\bots\bot\bin\mcgate.cmd')"   # 按本机实际路径改
```

- [ ] L1: launch / stop 的 --help 可用
  - CHECK: `bin/mcadb.cmd launch --help`；`bin/mcadb.cmd stop --help`
  - EXPECT: 两条都退出码 0，输出都含 `--project` 与 `--port`；`stop` 那条约写明 `--port` 只用来在多条记录里挑实例
  - CWD: .

- [ ] L2: 幂等——同一活实例连跑两次不起第二个
  - CHECK: 先用夹具手起一个假客户端并写好启动记录，再连跑两次 launch：
    ```bash
    export AISCAFFOLD_HOME="$T/l2home"; rm -rf "$AISCAFFOLD_HOME"; mkdir -p "$AISCAFFOLD_HOME"
    mkproj "$(cygpath -u "$TW/l2proj")" 25599
    powershell -NoProfile -ExecutionPolicy Bypass -File "$FAKE" -ProjectDir "$TW/l2proj" -Marker net.minecraft.client.main.Main &
    sleep 3
    CPID=$(powershell -NoProfile -Command "(Get-CimInstance Win32_Process | Where-Object { \$_.CommandLine -like '*fake-client*' -and \$_.CommandLine -like '*l2proj*' } | Select-Object -First 1).ProcessId" | tr -d '\r')
    printf '{"project":"%s","port":25599,"serial":"Steve","pid":%s,"holder":"mcadb:l2proj","startedAt":1,"gate":false}\r\n' "$(cygpath -m "$T/l2proj")" "$CPID" > "$T/l2proj/run/.mcadb-launch.json"
    bin/mcadb.cmd launch --project "$TW/l2proj" --no-gate
    bin/mcadb.cmd launch --project "$TW/l2proj" --no-gate
    ```
  - EXPECT: 两次都退出码 0、输出 `"already":  true` 且 `pid` 就是 `$CPID`；`run/fake-client-spawns.log` 仍只有 1 行，假客户端进程数不变（没起第二个）
  - CWD: .

- [ ] L3: 拿槽——launch 先 acquire 再起客户端
  - CHECK:
    ```bash
    export AISCAFFOLD_HOME="$T/l3home"; rm -rf "$AISCAFFOLD_HOME"; mkdir -p "$AISCAFFOLD_HOME"
    export MCGATE_ROOT="$T/l3gate"; rm -rf "$MCGATE_ROOT"; mkdir -p "$MCGATE_ROOT"; export MCGATE_CMD="$GATE"
    mkproj "$(cygpath -u "$TW/l3proj")" 25599
    mcgate status
    bin/mcadb.cmd launch --project "$TW/l3proj" --timeout 40
    cat "$MCGATE_ROOT/visual-1/owner.txt"
    ```
  - EXPECT: 跑前 `[visual-1] free`；launch 退出码 0 且 `"already": false`；`owner.txt` 里 `holder=mcadb:l3proj`、`kind=visual`、`rundir=` 指向 `...\l3proj\run`、`deadline=` 非空（默认 hold 180 分钟）；`bin/mcadb.cmd stop --project ...` 之后 `owner.txt` 消失、假客户端进程没了
  - CWD: .

- [ ] L4: 槽被占就不许起客户端
  - CHECK:
    ```bash
    export AISCAFFOLD_HOME="$T/l4home"; rm -rf "$AISCAFFOLD_HOME"; mkdir -p "$AISCAFFOLD_HOME"
    export MCGATE_ROOT="$T/l4gate"; rm -rf "$MCGATE_ROOT"; mkdir -p "$MCGATE_ROOT/visual-1"
    printf 'holder=other-task\r\nkind=visual\r\npid=999999\r\nstart=%s\r\ndeadline=%s\r\nrundir=%s\r\n' \
      "$(date '+%Y-%m-%dT%H:%M:%SZ')" "$(date -d '+30 minutes' '+%Y-%m-%dT%H:%M:%SZ')" "$TW/other" > "$MCGATE_ROOT/visual-1/owner.txt"
    mkproj "$(cygpath -u "$TW/l4proj")" 25599
    bin/mcadb.cmd launch --project "$TW/l4proj" --timeout 5
    ```
  - EXPECT: 退出码 4；stderr 一行 `gate busy: TIMEOUT ...`（带占槽者名字）；`$AISCAFFOLD_HOME/instances.json` 不存在；`run/` 下没有 `mcadb-launch.log`、没有 `fake-client-spawns.log`
  - CWD: .

- [ ] L5: 端口优先级 `--port` > 配置 `[http] port` > 25599
  - CHECK: 配置写 `port = 25677`，先 `bin/mcadb.cmd launch --project "$TW/l5proj" --no-gate --timeout 30`，stop 后再 `bin/mcadb.cmd launch --project "$TW/l5proj" --port 25688 --no-gate --timeout 30`；两次都看 `run/.mcadb-launch.json` 的 `port`
  - EXPECT: 第一次记录 `"port":  25677`；第二次 `"port":  25688` 且 `run/config/aiscaffold-common.toml` 里变成 `port = 25688`
  - CWD: .

- [ ] L6: 写端口只动一行
  - CHECK: 预置带注释与 `[scheduler]` 段的配置 → `cp` 一份 → `bin/mcadb.cmd launch --project "$TW/l6proj" --port 25688 --no-gate --timeout 3` → `diff -u` 两份
  - EXPECT: 退出码 5（`client did not become ready in 3s`）；diff 只有 `-port = 25602   # 旧端口` / `+port = 25688   # 旧端口` 一行，注释、`[scheduler]`、行尾空白全部原样，行尾仍是 CRLF
  - CWD: .

- [ ] L7: `--no-gate` 不碰窗口闸
  - CHECK: `export MCGATE_ROOT="$T/l7gate"; mkdir -p "$MCGATE_ROOT"`，`bin/mcadb.cmd launch --project "$TW/l7proj" --no-gate --timeout 30`，然后 `ls -A "$MCGATE_ROOT"`
  - EXPECT: 假根下没有任何槽目录（空）
  - CWD: .

- [ ] L8: stop 没记录时不动任何进程
  - CHECK: 空目录 `$T/l8empty`，跑 `bin/mcadb.cmd stop --project "$TW/l8empty"`，跑前后各数一次 java/javaw 进程
  - EXPECT: 退出码 1，stderr `no launch record for ...`，java/javaw 进程数前后相同
  - CWD: .

- [ ] L9: 真客户端起得来、停得掉、还得了槽（真机，要窗口槽 + 空闲内存 ≥3.5GB）
  - CHECK: 先 `mcgate status` 确认 `[visual-1] free` 且没别的客户端在跑；然后 `bin/mcadb.cmd launch --project . --port 25621`；`bin/mcadb.cmd -s <serial> status`；`bin/mcadb.cmd stop --port 25621`；再 `mcgate status`
  - EXPECT: launch 输出 `"ok": true`（`serial` 非空、`pid` 是客户端 java 进程）；`status` 查得到这台客户端（`screen.name` 有值）；stop 输出 `"ok": true` 与 `"stopped": <pid>`，之后 `mcgate status` 回到 `[visual-1] free`、`run/.mcadb-launch.json` 已删、`visual-1` 目录消失。注意：全新的 `run/` 目录第一次起客户端会停在辅助功能引导界面（`AccessibilityOnboardingScreen`），此时 `world` 为 `null` 是正常的，`mcadb -s <id> ui` + `mcadb -s <id> call client.tap '{"x":213,"y":224}'` 点掉 Continue 能到标题界面
  - CWD: .

- [ ] L10: 老命令不回退、文件编码不变
  - CHECK: `bin/mcadb.cmd --help`；`bin/mcadb.cmd devices`；`file bin/mcadb.cmd`；`head -c 3 bin/mcadb.cmd | xxd`
  - EXPECT: 帮助里原有 8 条子命令都在（外加 `launch` / `stop` 两条），退出码 0；`devices` 行为不变；`file` 报 `UTF-8 text, with CRLF line terminators`，`head -c 3` 不是 `ef bb bf`——**不能有 BOM**：带 BOM 时 cmd.exe 会把首行连 BOM 一起当命令名，报「不是内部或外部命令」
  - CWD: .

## 开发性能模组档（P1–P5）

开发环境的 `run*` 任务默认加载性能模组；`-PnoPerfMods` 一键关掉，回到纯净环境。
门禁照常在**装模组的环境**下跑，每条给出两档结果；任一条出现「带模组红 / 纯净绿」必须两个结果并列照抄，
不许改测试迁就。

- Sodium `0.8.13+mc1.21.1`（`maven.modrinth:sodium`，**仅客户端**）
- FerriteCore `7.0.3`（`maven.modrinth:ferrite-core`，双端）
- C2ME `0.4.0-alpha.0.124+1.21.1`（`maven.modrinth:c2me-neoforge`，双端）

三条只进开发运行时（Sodium → `clientAdditionalRuntimeClasspath`，FerriteCore/C2ME → `localRuntime`），
禁 `implementation`、禁 `jarJar`：发布 jar 必须与开关无关、字节级一致（本仓库零依赖，`META-INF/jarjar/` 必须仍是 0）。

| # | 命令 | 期望 | 结果 |
|---|---|---|---|
| P1 | `rm -rf src/generated/resources/.cache` 后 `./gradlew clean build` 与 `./gradlew clean build -PnoPerfMods` | 两档 jar 逐字节相同；`META-INF/jarjar/` 计数相同（**基线 0**）；jar 内无性能模组条目 | ✅ 两档均 185,425 B / sha256 `68134ec4…76402558f` / jarjar 0 / `unzip -l \| grep -icE 'sodium\|ferrite\|c2me'` = 0。与改动前基线三份 `cmp` 全 IDENTICAL |
| P2 | `./gradlew runClient --console=plain` → 再 `./gradlew runClient -PnoPerfMods --console=plain` | 默认档日志读到三个模组版本、`mc.mods` 能列出来；纯净档三个都 0 命中 | ✅ 默认档 Mod List 29 条，含 `Sodium 0.8.13+mc1.21.1` / `Ferrite Core 7.0.3` / `Concurrent Chunk Management Engine 0.4.0-alpha.0.124+1.21.1`（`grep -cE 'ferritecore\|c2me\|sodium'` = 1239）；纯净档 Mod List 3 条、同一条 grep = 0 |
| P3 | `./gradlew runData` / `runData -PnoPerfMods` / `runGameTestServer` / `runGameTestServer -PnoPerfMods` | 四条都 `BUILD SUCCESSFUL`，两档游戏内行为一致 | ✅ 15s / 13s / 16s / 14s，全 EXIT=0。默认档 runData 与 GameTest 各 24 条 Mod List（`grep -cE 'ferritecore\|c2me'` = 669 / 700），**无 Sodium**；纯净档均 3 条、grep = 0。`No test functions were given!`（本仓库没有 GameTest 用例）**两档各 1 条，基线既有** |
| P4 | 默认档 `runClient` 里经 HTTP 造世界 + 打字 + 开界面，用 `/api/screen/shot` 取证 | 画面正常、输入框能进字、界面能开；纯净档同场景同画面 | ✅ `docs/debug_shots/perf-client-01-world.png`（世界正常渲染，非黑非倒置）、`perf-client-02-typing.png`（聊天栏输入框里有 `SODIUMOK`，`client.text` 返回 `openedChat:true`）、`perf-client-03-inventory.png`（CreativeModeInventoryScreen，`<Dev> SODIUMOK` 已发出）、`perf-client-04-sodium-video.png`（视频设置被 Sodium 接成 `VideoSettingsScreen`，侧栏 Sodium 0.8.13）；对照 `pure-client-02-vanilla-video.png`（原版 `VideoSettingsScreen`，无 Sodium 条目） |
| P5 | 默认档客户端跑着，`curl -s --ssl-no-revoke -o shot.png http://127.0.0.1:25599/api/screen/shot` | 返回非全黑 PNG | ✅ HTTP 200，272,325 B，854×480，平均 RGB `[109.5, 117.9, 133.9]`，非黑像素 404,137/409,920 = 98.6%（`docs/debug_shots/perf-client-01-world.png`） |

P4/P5 的特别之处：本仓库**自己就带 HTTP 接口**，不需要像别的仓库那样往里塞工具 jar。

- 端口默认 25599（`ScaffoldConfig.java:43` `defineInRange("port", 25599, 1, 65535)`；优先级 `-Daiscaffold.port` > toml > 默认）。
  跑之前先 `curl -s http://127.0.0.1:25599/api/health` 确认 `"ok":true` 再往下做。
- 造世界 / 打字 / 开界面全走 `POST /api/call`，体形状是 `{"name":"client.createWorld","args":{…}}`；
  扁平传参会报 `no such function: <名字>`。
- 截图走 `/api/screen/shot`（`http/HttpApiServer.java:430`，故意不含接管按钮），二进制造世界后立刻抓第一张。

一个会咬人的坑（和 yumoai 一样）：`runData` 会生成空目录 `src/generated/resources/.cache`，
它会被打进 jar 成一条目录条目，让 jar 变大（yumoai 那边 +92 字节）。比 P1 之前先
`rm -rf src/generated/resources/.cache`。

复跑 P1–P3：

```bash
rm -rf src/generated/resources/.cache
./gradlew clean build --console=plain && cp build/libs/aiscaffold-1.0.0.jar /tmp/perf.jar
./gradlew clean build -PnoPerfMods --console=plain && cmp /tmp/perf.jar build/libs/aiscaffold-1.0.0.jar && echo IDENTICAL
./gradlew runData --console=plain
./gradlew runData -PnoPerfMods --console=plain
./gradlew runGameTestServer --console=plain
./gradlew runGameTestServer -PnoPerfMods --console=plain
```

复跑 P4/P5：

```bash
./gradlew runClient --console=plain            # 等 /api/health 出 "ok":true
printf '{"name":"client.createWorld","args":{"seed":"12345","gamemode":"creative"}}' > /tmp/w.json
curl -s --ssl-no-revoke -X POST -H "Content-Type: application/json" --data-binary @/tmp/w.json http://127.0.0.1:25599/api/call
curl -s --ssl-no-revoke -o shot.png http://127.0.0.1:25599/api/screen/shot
./gradlew runClient -PnoPerfMods --console=plain   # 同场景重跑一遍
```

## 三通道修复（Q1–Q7，Item #55）

这三条缺陷是实测采出来的，不是推的：见 `docs/reports/debug-map.md` §4.1/§4.2 与 `docs/debug_md/aiscaffold_debug.md`。

1. `client.createWorld` 的 `name` 参数永远拿不到 —— `JsonUtil#readCallRequest` 把整个 body 当 args，
   紧接着 `HttpApiServer#handleCall` 又无条件 `args.remove("name")`，于是写在 `"args":{"name":…}` 里的名字也被删掉。
2. `/api/clientcommand` 在 HTTP 线程上执行指令，`/openconfig …` 这类会开界面的指令把渲染系统拽到错线程，客户端崩。
3. 自绘界面（AUI 那类）收不到合成点击与合成文本 —— `InputInjector` 只调界面对象的方法，而它们的输入挂在 `ScreenEvent` 上。

修复后的注入分三条路（`InputInjector` 类注释有全图）：模组自定义回调 → 直接调界面对象 → **与真人同路**（界面事件层）。
第二条返回 `false` 时自动落第三条；原版界面照旧走第二条，不回退。

**Q1–Q7 全部按 Q7 的要求在默认档（带 FerriteCore + C2ME）和 `-PnoPerfMods` 档各跑一遍，两档结果并列。**

**实测结果（2026-12-04，两档并列）**

| # | 默认档（Sodium + FerriteCore + C2ME） | `-PnoPerfMods` 档 |
|---|---|---|
| Q1 | ✅ BUILD SUCCESSFUL；jar 197,044 B / sha256 `e994aad210f2287bda0ae4ea0ab0c961f42683e9407adf1d916366799e4ddffd`；`META-INF/jarjar/` = 0；`mods.toml` `modId="aiscaffold"` / `version="1.0.0"`；jar 内 sodium/ferrite/c2me 条目 = 0 | ✅ BUILD SUCCESSFUL；同尺寸同 sha256；两档 jar `cmp` = **IDENTICAL** |
| Q2 | ✅ `runData` BUILD SUCCESSFUL（17s） | ✅ `runData -PnoPerfMods` BUILD SUCCESSFUL（13s） |
| Q3 | ✅ 三个世界名 `我的世界` / `平铺测试` / `裸写法测试` 全部对上；`run/saves/<名字>` 均有 `level.dat` | ✅ 同左（同名重建） |
| Q4 | ✅ 无 `name` → `scaffold`，不报错 | ✅ 同左 |
| Q5 | ✅ 三次 `/aiscaffoldclient aui` 均 `{"ok":true,"executed":"client"}`，客户端不崩；`/aiscaffoldclient nope` → `{"ok":false,"error":"unknown_command"}`，客户端仍活 | ✅ 同左 |
| Q6 | ✅ 自绘替身：`client.text` → `mode:"screen-event"`、`dispatched:10`、`selfDrawn.typed:"aiscaffold"`；`client.tap` → `mode:"screen-event"`、`clicks=1`；原版 ChatScreen：`mode:"screen"`、`consumed:18` | ✅ 同左（截图 `docs/debug_shots/q6-selfdrawn.png`、`q6-vanilla-chat.png`） |
| Q7 | ✅ 本表两列即两档并列结果 | ✅ 同左 |

- [x] Q1: 构建绿 + 发布 jar 干净
  - CHECK: `rm -rf src/generated/resources/.cache && ./gradlew clean build --console=plain`，再 `./gradlew clean build -PnoPerfMods --console=plain`
  - EXPECT: 两档 `BUILD SUCCESSFUL`；`unzip -l build/libs/aiscaffold-1.0.0.jar | grep -c "META-INF/jarjar/"` = `0`；jar 内 `META-INF/neoforge.mods.toml` 仍是 `modId="aiscaffold"` / `version="1.0.0"`；`unzip -l … | grep -icE 'sodium|ferrite|c2me'` = `0`
  - CWD: .

- [x] Q2: 数据生成绿
  - CHECK: `./gradlew runData --console=plain`，再 `./gradlew runData -PnoPerfMods --console=plain`
  - EXPECT: 两档 `BUILD SUCCESSFUL`
  - CWD: .（起 JVM 前先拿 headless 机器闸）

- [x] Q3: 缺陷 1 —— 三种写法都能把世界名传进去
  - CHECK: 客户端（端口 **25606**）分别发三种 body 到 `POST /api/call`：
    ① `{"name":"client.createWorld","args":{"name":"我的世界"}}`
    ② `{"function":"client.createWorld","name":"平铺测试"}`
    ③ 裸写法 `name client.createWorld {"name":"裸写法测试"}`
    每次回来读 `GET /api/state` 的 `world.name`，再看 `run/saves/<名字>` 目录
  - EXPECT: 三次返回的 `world` 与 `/api/state` 的 `world.name` 逐个等于请求里的名字；`run/saves/我的世界`、`run/saves/平铺测试`、`run/saves/裸写法测试` 三个目录都在（是存档，不是空壳）
  - CWD: .

- [x] Q4: 缺陷 1 反向 —— 不给 name 仍落默认名
  - CHECK: `POST /api/call` body `{"name":"client.createWorld","args":{"gamemode":"creative"}}`（参数里没有 `name`）
  - EXPECT: 返回 `ok:true` 且 `world` = `scaffold`（默认名），不报错；`/api/state` 的 `world.name` 也是 `scaffold`
  - CWD: .

- [x] Q5: 缺陷 2 —— 经 `/api/clientcommand` 开界面不再崩
  - CHECK: 在世界里连发三次 `POST /api/clientcommand {"command":"/aiscaffoldclient aui"}`；每次之间 `POST /api/input/key {"key":"KEYCODE_ESCAPE"}` 关掉；
    再发一条不存在的 `{"command":"/aiscaffoldclient nope"}`
  - EXPECT: 三次都 `200`、`{"ok":true,"executed":"client"}`，客户端不崩（之后 `/api/state` 仍有 `player`）；`latest.log` 里三次「客户端指令执行成功」；
    不存在那条返回 `{"ok":false,"error":"unknown_command"}`，客户端仍活着
  - CWD: .

- [x] Q6: 缺陷 3 —— 自绘界面收到合成文本与合成点击
  - CHECK: 打开替身界面（`/api/clientcommand {"command":"/aiscaffoldclient aui"}`，见 `SelfDrawnTestScreen`），
    `POST /api/input/text {"text":"aiscaffold"}`，再 `POST /api/input/tap` 点替身按钮中心（坐标从 `/api/state` 的 `screen.width/height` 算），
    读 `GET /api/screen/state` 的 `selfDrawn`；`GET /api/screen/shot` 存 `docs/debug_shots/`
  - EXPECT: `client.text` 返回 `mode:"screen-event"` 且 `dispatched` = 字符数；`selfDrawn.typed` = `aiscaffold`；
    `client.tap` 返回 `mode:"screen-event"` 且 `selfDrawn.clicks` ≥ 1；截图里能看到「已输入：aiscaffold」与按钮点击次数
  - 原版对照：同一个 `client.text` / `client.tap` 打原版界面（`ChatScreen` 输入框、标题界面按钮），`mode` 仍是 `"screen"`，效果照旧
  - CWD: .

- [x] Q7: 两档各跑一遍，结果并列
  - CHECK: 上面 Q1–Q6 分别用默认档与 `./gradlew … -PnoPerfMods` 跑；红了先关开关复跑
  - EXPECT: 两档结果并列写进 `docs/reports/channel-fixes.md`；红了的条目两个结果都写，不许只写绿的那个
  - CWD: .

## 外部自绘界面接合成输入（R1，Item #57）

`InjectionHooks.Handler` 这层本来只留了接口、仓库内没有注册者，所以 `client.text` / `client.tap` 打到自绘界面时会一路落到
原版 `ScreenEvent` 层而失效。yumoai 侧新增 `client/ScaffoldInputBridge.java`（纯反射 + `Proxy`，`ModList.isLoaded("aiscaffold")`
为假时连 `Class.forName` 都不执行）注册了 Handler，把 `text` / `click` 直送 AUI 的 `Document`。**本仓库代码零改动**。

- [x] R1: 装 yumoai 后 `client.text` / `client.tap` 走 handler 桥
  - CHECK: 装 yumoai + ApricityUI，按 <kbd>V</kbd> 开对话面板，`POST /api/input/text {"text":"你好"}`，再 `POST /api/input/tap` 点发送按钮中心
  - EXPECT: 两次都返回 `mode:"hook"`（不是 `"screen"` / `"screen-event"` / `"world"`）；面板输入框出现文字、发出去后输入框清空并有回复；
    全屏扫点击（含顶部接管胶囊矩形）后 `AiControl` 的 `state` 恒为 `ai`，一次都不被夺权
  - 反向：不装 yumoai 时同一条命令返回非 `hook`，行为与以前一致
  - 证据：`D:/app/yumoai/docs/evidence-item57/`、`D:/app/yumoai/docs/reports/item57-aui-input.md`
  - CWD: .

## HTTP 活动时间戳（G-ACT-1 ~ G-ACT-6，Item #85）

全机只有一个视觉槽（`visual-1`），抢到槽的人可能卡住/掉线/去干别的，窗口空放别人就得等他的 hold 到期。
「到底有没有人在用」的唯一可靠信号是 aiscaffold 的 HTTP 接口最近有没有被调用 —— `mcadb`、`vapi.sh`、工人脚本都打这个接口。
本单只负责「记录最近一次请求时间」写进 `<gameDir>/aiscaffold-activity.txt`；回收槽的逻辑在 mcgate 侧。

- [x] G-ACT-1: 编译打包通过（走 CI，本地不跑）
  - CHECK: push `YuMo-233/activity-stamp` 后看 Actions 的 `./gradlew build`
  - EXPECT: 工作流绿，日志里 `BUILD SUCCESSFUL`
  - 证据：run 47543852556（PR）/ 47543844957（push），commit aa91782
  - CWD: .

- [x] G-ACT-2: 活动戳单测覆盖五件事
  - CHECK: `./gradlew test --tests 'com.yumo233.aiscaffold.http.ActivityStampTest' --console=plain`（CI 上跑）
  - 证据：run 47543852556 的 Unit tests 步骤，8 行 `PASSED`
  - EXPECT: 8 个用例全过，分别覆盖：首次调用写出文件且内容是可 parse 的 epoch 毫秒、5 秒内第二次调用不重写（注入假时钟）、窗口过后再写、读回时间与写入一致、文件不存在读出 `0`、内容坏掉读出 `0`、目录不可写时 `touch()` 不抛、文件被删后立刻补写
  - CWD: .

- [x] G-ACT-3: `/api/health` 多出两个键且类型正确
  - CHECK: `curl -s http://127.0.0.1:25566/api/health`（端口按 `config/aiscaffold-common.toml` 的 `httpPort`）
  - EXPECT: JSON 里有 `"lastRequestMs": <数字>`（读不到时为 `0`）与 `"activityFile": "<绝对路径>"`；其余字段（`ok/mod/version/port/side/world/client/instance/functions`）名字与结构一字不变。CI 侧由 `ActivityStampTest.healthFieldsHaveExpectedKeysAndTypes` 盯键名与类型（`Long` / `String` 绝对路径）
  - CWD: .

- [ ] G-ACT-4: 文件落在游戏目录，不是 `config/`（**本单未跑：需真机启动实例，本机只有一个视觉槽，由协调者分配**）
  - CHECK: 启动实例后 `ls run/aiscaffold-activity.txt`、`ls run/config/aiscaffold-activity.txt`；再看 `/api/health` 的 `activityFile`
  - EXPECT: 前者存在、后者不存在；`activityFile` 是 `<gameDir>/aiscaffold-activity.txt` 的绝对路径（目录来自 `FMLPaths.GAMEDIR`，客户端服务端都对）
  - CWD: .

- [x] G-ACT-5: 请求延迟不退化
  - CHECK: 读 `HttpApiServer.handle()` 开头与 `ActivityStamp.touch()`
  - EXPECT: 写文件在请求路径上但只做普通写（不 fsync、不 `FileChannel.force`），节流窗口 `ACTIVITY_WRITE_INTERVAL_MS = 5000` 内有注释说明「避免脚本轮询把磁盘写穿」；`touch()` 外层再兜一层 `catch (Throwable)`，任何异常都不影响响应，也不会重启服务
  - CWD: .

- [x] G-ACT-6: 不多带依赖、jar 不膨胀
  - CHECK: `./gradlew build` 后比对 `build/libs/aiscaffold-1.0.0.jar` 体积与 jarJar 条目
  - 证据：run 47543852556 的「报告 jar 体积」步骤：jar_bytes=200934、nested_jars=0、class_count=72；
    main（4cec687）同位置 197136 B / 71 class → 增幅 3798 B < 5 KB
  - EXPECT: jarJar 仍为 0 条（JUnit 只挂 `testImplementation` / `testRuntimeOnly`）；jar 体积比 `main` 上的同版本增幅 < 5KB
  - CWD: .

## 鼠标接管（G-M1 ~ G-M9，Item mouse-takeover）

AI 接管时的两处鼠标缺陷修复：光标不再跳屏幕中央；AI 态背包里悬停 tooltip / 槽位高亮被吞掉。
配套新增 `GET /api/input/cursor`、`POST /api/input/move`。实现：`client/MouseFocusRules.java`（纯策略）、
`mixin/MouseHandlerMixin.java`、`mixin/AbstractContainerScreenMixin.java`、`mixin/GuiGraphicsTooltipMixin.java`、
`client/MouseCursorTarget.java`、`client/CursorControl.java`。分支 `YuMo/mouse-takeover-fix`。
真机验证走端口 25622 的实例（`mcgate acquire --kind visual --hold 40`）。证据里的 `run/*.log` 与
`docs/debug_shots/mouse-fix/*.png` 都在 .gitignore 里（体积大、可重现），只留在验证机上，按各条的 CHECK 可原样重跑。

- [x] G-M1: 编译打包通过
  - CHECK: `./gradlew build --console=plain`
  - EXPECT: 输出包含 `BUILD SUCCESSFUL`
  - CWD: .

- [x] G-M2: mixin 配置随 jar 发布
  - CHECK: `unzip -p build/libs/aiscaffold-1.0.0.jar META-INF/neoforge.mods.toml` 与 `unzip -l build/libs/aiscaffold-1.0.0.jar | grep -c "aiscaffold.mixins.json"`
  - EXPECT: toml 含 `[[mixins]]` 与 `config="aiscaffold.mixins.json"`；grep 计数 `>= 1`
  - 证据：`aiscaffold.mixins.json`（267 B）与 `com/yumo233/aiscaffold/mixin/{MouseHandlerMixin,AbstractContainerScreenMixin,GuiGraphicsTooltipMixin}.class` 都在 jar 里；启动日志出现 3 条 `Mixing ... from aiscaffold.mixins.json`
  - CWD: .

- [x] G-M3: 光标保留策略 + AI 态判定纯逻辑单测
  - CHECK: `./gradlew test --tests 'com.yumo233.aiscaffold.client.MouseFocusRulesTest' --console=plain`
  - EXPECT: `BUILD SUCCESSFUL`，9 个用例全 PASSED：`shouldHideHover` 四种组合、`preserved` 的窗口内 / 无已存值 / 越界 / NaN / Infinity / 零尺寸窗口、`clampToWindow` 正常 / 负数 / 边界 width-1 / 窗口 0
  - 证据：`build/test-results/test/TEST-com.yumo233.aiscaffold.client.MouseFocusRulesTest.xml` 的 `tests="9" skipped="0" failures="0" errors="0"`
  - CWD: .

- [x] G-M4: AI 态光标位置保留，开关背包都不跳中央（真机 25622）
  - CHECK: 进世界 → `GET /api/input/cursor` → `POST /api/input/move {"x":300,"y":300}` → `POST /api/input/key {"key":"E"}` 开背包 → `POST /api/input/key {"key":"ESC"}` 关背包 → `GET /api/input/cursor`
  - EXPECT: 最后返回 `{"ok":true,"x":300,"y":300,"grabbed":false,"ai":true,"state":"ai"}`（**不是**屏幕中央 427/240）；日志出现 `grabMouse 跑完，光标留在 (300.0, 300.0)` 与 `releaseMouse 跑完，光标留在 (300.0, 300.0)`
  - 证据：`run/log-mouse-fix6.txt` 第 5–6、11–12 行（`run/` 与 `docs/debug_shots/` 都在 .gitignore 里，证据留在验证机本地，按上面 CHECK 可原样重跑）
  - CWD: .

- [x] G-M5: AI 态悬停 tooltip 与槽位高亮被吞，HUMAN 态照常（真机 25622）
  - CHECK: AI 态开创造背包，光标停在槽位 `slot.0`（Oak Log）中心 fb(268,158) 与空白点 fb(120,240) 各截图 → 切 HUMAN 态同两个位置再截图 → 逐像素比对
  - EXPECT: AI 态「槽位 vs 空白」像素差 `>60` 计数 = **0**（tooltip 与高亮都没了）；HUMAN 态同比较 `>60` 计数 **≈2870**、maxdiff 245、bbox 恰为提示框+高亮所在区域 `(252,126)-(377,170)`；两种态在空白位置完全一致。创造页签名走 `gm5e-*`：AI 0 px vs HUMAN 3052 px（bbox 274,42-435,71）
  - 证据：`docs/debug_shots/mouse-fix/gm5f-ai-slot.png`、`gm5f-ai-empty.png`、`gm5f-human-slot.png`、`gm5f-human-empty.png`、`gm5e-*.png`
  - CWD: .

- [x] G-M6: 接管按钮仍可由真鼠标点击夺回控制（真机 25622）
  - CHECK: AI 态 + 界面开着，`GET /api/control` 应显示 `"hover":true,"label":"AI 操作中 · 点击接管"`；`realinput2.ps1 activate` 后 `click 285 21 0`
  - EXPECT: `GET /api/control` 返回 `"state":"human","hover":false,"label":"未接管"`；`GET /api/input/cursor` 的 `ai` 变 `false`；日志出现 `控制权切换：AI -> HUMAN（人类点击接管按钮）`
  - 证据：`run/log-mouse-fix6.txt` 第 13–15 行；点击时 `grabbed=false` 且光标保留在按钮上（427,32），不是中央
  - CWD: .

- [x] G-M7: HUMAN 态视角 / 背包 tooltip / 关背包重抓指针都正常（真机 25622）
  - CHECK: HUMAN 态真键鼠连发 `hover` 看视角；`realinput2.ps1 key 69 18` 关背包
  - EXPECT: `/api/state` 的 yaw 随鼠标移动变化（实测 0.0 → 26.55）；关背包后 `screen=None` 且 `mouseGrabbed=True`（不卡背包）；`/api/input/cursor` 的 `grabbed=true`；HUMAN 态开背包 tooltip 正常（同 G-M5 的人态对照）
  - 证据：`run/options.txt` 里 `rawMouseInput:false`（本机备份 `options.txt.bak-rawinput`，GLFW 原始输入会吞掉合成鼠标事件）
  - CWD: .

- [x] G-M8: 原有门禁不回退
  - CHECK: 依次跑 G1–G5（机器判）；服务器侧 G6–G8；客户端侧 G12–G16
  - EXPECT: 全绿。G1 `BUILD SUCCESSFUL`；G2 `build/libs/aiscaffold-1.0.0.jar` 在；G3 `runData` 成功；G4 toml 含 `modId="aiscaffold"`；G5 jarjar 计数 `0`；G6 `/api/health` 有 `"ok":true`；G7 `/api/functions` 含 `mc.getBlock`/`mc.setBlock`；G8 `mc.setBlock` 返回 `"ok":true`；G12 `/api/screen/shot` 200 且 PNG 854×480；G13 标题界面有 Button、背包界面有 54 个 Slot；G14 `client.tap` 单人游戏按钮后进 `SelectWorldScreen`；G15 `KEYCODE_E` 开/关背包；G16 `client.text` + 回车后聊天出现消息
  - 备注：jar 比 `main` 多约 12 KB（三个 mixin 类 + 光标控制类 + 单测类），不是第三方依赖 —— sponge-mixin 只挂 `compileOnly`，`unzip -l | grep -c META-INF/jarjar/` 仍为 0
  - CWD: .

- [x] G-M9: 新接口写进门禁与 README
  - CHECK: 看 `GATES.md` 本段与 `README.md` 的「鼠标接管与光标」一节
  - EXPECT: 两个文件都写了 `GET /api/input/cursor`（返回 `ok/x/y/grabbed/ai/state`）与 `POST /api/input/move`（参数 `x`、`y`，只移光标不点击），并说明 HUMAN 态也可用（不做 `requireAi` 闸门，方便人态对照与接管按钮点击）
  - CWD: .

## 坑位 vendored（G-V1 ~ G-V7，Item #100）

把机器级窗口锁 `mcgate` 打进仓库：`bin/mcgate.ps1` + `bin/mcgate.cmd` 原样搬入（只改根目录默认、槽数可调、帮助文本三处），`bin/mcadb.cmd` 的 `Find-Mcgate` 最高优先找同目录，新增 `bin/mcgate-selftest.ps1` 六组断言与 `windows-latest` CI job。分支 `YuMo-233/mcgate-vendored`。

- [x] G-V1: 自检全过且不碰真实根
  - CHECK: `powershell -NoProfile -ExecutionPolicy Bypass -File bin/mcgate-selftest.ps1`（在仓库根）
  - EXPECT: 退出码 0，六条全过；日志里没有真实根目录路径（确认用临时假根）
  - CWD: .

- [x] G-V2: 模拟别人克隆的仓库
  - CHECK: 把 `bin/` 复制到临时目录，清掉 `MCGATE_CMD`，PATH 去掉仓库与本机 gate，cd 进副本调 `mcgate.cmd status`；再用副本 `mcadb.cmd` 检查它解析到的是**副本旁边**的 mcgate
  - EXPECT: 都能跑通，且解析到的是同目录那份（验证 `Find-Mcgate` 新优先级）
  - CWD: .

- [x] G-V3: 仓里只剩一处旧绝对路径
  - CHECK: `grep -n 'C:\Users\Administrator' bin/mcgate.ps1 bin/mcadb.cmd`
  - EXPECT: 只剩「旧根目录兼容检测」那一处，其余为空
  - CWD: .

- [x] G-V4: mcgate.ps1 带 UTF-8 BOM
  - CHECK: `bin/mcgate.ps1` 前三字节
  - EXPECT: `EF BB BF`（UTF-8 BOM 存在）
  - CWD: .

- [x] G-V5: mcadb 原有门禁回归
  - CHECK: mcadb 原有门禁回归：help、无启动记录时 `stop`、重复 `launch` 的 `already:true`、启动记录读写
  - EXPECT: 与改前一致（真机窗口类门禁由监工在真窗口补跑，不要求工人跑）
  - CWD: .

- [x] G-V6: 编译打包通过
  - CHECK: `./gradlew build`
  - EXPECT: `BUILD SUCCESSFUL`
  - CWD: .

- [x] G-V7: CI 的 windows job 通过
  - CHECK: `gh run list -R YuMo-233/mc-ai-scaffold --limit 3` / 看 PR 的 checks
  - EXPECT: 新增 windows job 通过
  - CWD: .

## 一次只留一个客户端（G-U1 ~ G-U8，2026-12-06）

背景：主人两次看到同一时刻有两个客户端（一个占着槽没人管，另一个又起了一个）。根因四条——回收槽不杀客户端、`--no-gate` 只警告不拦、槽里记的是 PowerShell 的 PID 而不是客户端 PID、`mc clients running` 把 GameTest 服务端也算成客户端。这一组把四道闸都堵上：`mcgate` 的槽记录真实客户端 PID、回收前先杀客户端、`release` 拒绝活客户端、`mcadb launch` 默认拒绝第二个客户端。分支 `YuMo/mcgate-no-multi-client`。

- [x] G-U1: 自检全过（含新增 N1~N9）
  - CHECK: `powershell -NoProfile -ExecutionPolicy Bypass -File bin/mcgate-selftest.ps1`（仓库根）
  - EXPECT: 退出码 0，最后一行 `mcgate selftest: OK 84/84 checks passed (15/15 test groups)`；全部用 `%TEMP%\mcgate-selftest-*` 假根，不碰真实门根
  - 证据：原 T1~T6 的 38 条断言一条没删，新增 N1~N9 共 46 条
  - CWD: .

- [x] G-U2: visual 槽必须带 `--run-dir`
  - CHECK: `mcgate acquire --holder my-test --kind visual --hold 5 --timeout 5`（假根）→ 再加 `--no-idle-check` 重跑
  - EXPECT: 第一次退出码 1，输出 `ERROR: visual slots require --run-dir <worktree>/run (idle reclaim would be impossible); pass --no-idle-check to override`，槽没建；第二次退出码 0，槽存在，`owner.txt` 里 `idlecheck=0`，并打印 `WARNING: slot created without idle reclaim`
  - 证据：selftest N1 / N2
  - CWD: .

- [x] G-U3: 槽里记真实客户端 PID
  - CHECK: `mcgate attach --holder my-test --client-pid <客户端 pid> --kind visual` 后 `mcgate status --kind visual`
  - EXPECT: 打印 `ATTACHED slot=visual-1 holder=my-test client=<pid>`；`status` 的槽行末尾出现 `client=<pid> (alive)`；`renew` 之后 `clientpid=` 与 `rundir=` 都还在；没记录过 PID 的槽显示 `client=not-recorded`，PID 已死的槽显示 `client=<pid> (dead)`
  - 证据：selftest N3
  - CWD: .

- [x] G-U4: `release` 拒绝活客户端
  - CHECK: 槽里挂着活客户端时 `mcgate release --holder my-test --kind visual`，再 `release --force`
  - EXPECT: 第一次退出码 1 且打印 `ERROR: holder my-test still has a live client pid <pid>; run 'mcadb stop' first, or pass --force`，槽还在；`--force` 退出码 0，打印 `WARNING: released slot ... while client <pid> is still running`，槽没了但进程还活着（`--force` 不杀进程）
  - 证据：selftest N5
  - CWD: .

- [x] G-U5: 回收槽之前先杀客户端
  - CHECK: 假客户端 + `Set-OwnerStartAgo 5`（idle 线 4 分钟）后 `mcgate status --kind visual`；同一场景改跑 `status --no-kill`；再把 deadline 改成过去跑 `status`
  - EXPECT: idle 与 deadline 两条路都打印 `KILLED slot=visual-1 holder=... client=<pid>`，槽目录消失、客户端进程确实退出；`--no-kill` 打印 `KEPT slot=... still alive; not reclaimed (--no-kill)`，槽和进程都留着；客户端杀不掉时打印 `ERROR slot=... client <pid> still alive; slot kept` 并保留槽
  - 证据：selftest N6 / N7 / N8（顺手修了 deadline 已过期被当成「无 deadline」直接删槽、不杀客户端的老毛病）
  - CWD: .

- [x] G-U6: `mcadb launch` 默认拒绝第二个客户端、`--no-gate` 必须先证明持槽
  - CHECK: 机器上真有客户端时跑 `mcadb launch --project <临时目录> --port 25777`；`mcadb launch --no-gate --project <临时目录>`；`mcadb launch --no-gate --gate-holder not-a-real-holder --project <临时目录>`
  - EXPECT: 第一条退出码 6，输出 `ERROR: another Minecraft client is already running (pid ..., gameDir ...)`，不拿槽不起客户端；第二条退出码 1，输出 `ERROR: --no-gate requires --gate-holder <holder> (the slot you already hold); or pass --force`；第三条退出码 6，输出 `ERROR: --no-gate refused: holder not-a-real-holder does not own the visual slot ...`，临时目录里不出现 `gradlew` / `mcadb-launch.log`
  - 证据：见 `docs/reports/mcgate-no-multi-client.md` 的 G-N3 手工记录（真机实测 34888 被拦下；`--force` 只走到「找不到 gradlew」就停，一个进程都没起）
  - CWD: .

- [x] G-U7: 客户端和测试 JVM 分开数
  - CHECK: `mcgate status --kind visual` 看最后两行；起一个命令行含 `fml.modFolders` 的假 java 进程、再起一个命令行含 `net.minecraft.client.main.Main` 的假 java 进程，各看一次
  - EXPECT: 两行都在：`mc clients running: N` 只数命令行含 `net.minecraft.client.main.Main` 的进程，`mc test JVMs running: M` 只数含 `fml.modFolders` 且不含 Main 的进程；假 GameTest 只让 M +1、N 不变，假客户端只让 N +1
  - 证据：selftest N9
  - CWD: .

- [x] G-U8: 仓库没被弄坏
  - CHECK: `sh ./gradlew build`；`git diff --stat`；`head -c 3 bin/mcgate.ps1 bin/mcgate-selftest.ps1 | od -An -tx1`；PR 的 CI
  - EXPECT: `BUILD SUCCESSFUL`；diff 只出现 `bin/mcgate.ps1`、`bin/mcadb.cmd`、`bin/mcgate-selftest.ps1`、`README.md`、`GATES.md`、`docs/reports/mcgate-no-multi-client.md`；两个 `.ps1` 前三字节 `ef bb bf`；CI 的 `build` 与 `windows-selftest` 两条全绿
  - CWD: .
---

## 文档归位门禁（G46 ~ G59，2026-12-06）

三仓（世界盒子、yumoai、mc-ai-scaffold）的报告统一搬进 `docs/reports/`、统一命名；本组门禁三仓各跑一遍，只按仓库前缀换编号。实测机位：win32 / Git Bash，三仓检出分别是 `C:/Users/Administrator/orca/workspaces/小游戏mod/porcupinefish`、`D:/app/yumoai-docs-tidy`、`D:/app/mc-ai-scaffold-docs-tidy`（后两个是 `git worktree add -b docs-tidy` 的临时检出，主检出没动）。

> 注：G52 ~ G56 的「实测」记的是世界盒子侧 —— 构建、调试提醒 hook、项目 CLAUDE.md、硬链接都只落在世界盒子，本仓不重复跑；其余条目三仓同步。

- [x] G46: 三仓都在 docs-tidy 分支、工作树干净、有提交
  CHECK: `for r in <三仓路径>; do git -C "$r" branch --show-current; git -C "$r" status --porcelain; git -C "$r" log -1 --oneline; done`
  EXPECT: 三行分支全是 `docs-tidy`；`status --porcelain` 全空；每仓最后一条提交就是本次文档归位
  CWD: .
  实测（2026-12-06）：worldbox → `docs-tidy` / 空 / `64418fc 接调试提醒`；yumoai → `docs-tidy` / 空 / `aa19172 文档归位`；scaffold → `docs-tidy` / 空 / `a7b2d57 文档归位`。

- [x] G47: 三仓根目录只剩允许的 md
  CHECK: `for r in <三仓路径>; do git -C "$r" ls-tree --name-only HEAD | grep -E '^[^/]+\.md$'; done`
  EXPECT: worldbox `CONTEXT.md GATES.md README.md CLAUDE.md`；yumoai `CONTEXT.md GATES.md README.md`；scaffold `GATES.md README.md`；三仓都不能再有 `REPORT*`
  CWD: .
  实测（2026-12-06）：worldbox `CLAUDE.md CONTEXT.md GATES.md README.md`；yumoai `CONTEXT.md GATES.md README.md`；scaffold `GATES.md README.md`。

- [x] G48: 报告都在新路径上、命名不再带 REPORT/worldbox- 前缀
  CHECK: 按各仓映射表逐条 `test -f <新路径>`；再 `ls docs/reports | grep -E '^(REPORT|worldbox-)'`；再 `find docs/reports -name '*report*'`
  EXPECT: 映射表每条都 OK；前缀检查无输出；`find` 无文件命中
  CWD: .
  实测（2026-12-06）：映射表逐条 `OK` —— worldbox 34 条、yumoai 15 条、scaffold 12 条（含原地不动的 `item64-ortho-camera.md` / `vision-mmproj.md` 等）。前缀检查三仓均「(无 REPORT/worldbox- 前缀)」。`find docs/reports -name '*report*'` 只回显目录自身 `docs/reports`（目录名里带 reports），没有任何文件命中。

- [x] G49: 全仓没有断链引用
  CHECK: 扫 `.md` / `.java` 里形如 `specs/*.md`、`docs/reports/*.md`、`docs/adr/*.md` 的相对路径与 `X:/…` 绝对路径，逐个 `test -e`
  EXPECT: 断链数不比改动前多；改动引入的 0 条
  CWD: .
  实测（2026-12-06）：worldbox `refs=75 broken=10`（master 基线 `refs=53 broken=10`，同样 10 条；多出的引用来自本单新增的 世界盒子那份 docs-tidy 报告 清单，指向的都是新路径、全部存在）；yumoai `refs=12 broken=2`（main 基线 `refs=5 broken=2`，同样 2 条）；scaffold `refs=8 broken=1`（唯一一条是 `GATES.md:533` 那条 yumoai 侧 item57 报告的绝对路径，yumoai 主检出还停在 main 旧布局，合入 docs-tidy 后即通）。既有 10 条 = 5 份从未入库的工单（`specs/` 下 `dev-perf-sentinel`、`specs/` 下 `worldbox-m3b-look`、`specs/` 下 `aiscaffold-client-v1`、`specs/` 下 `worldbox-nameplate-readability`、`specs/` 下 `worldbox-sim-api`，工单在 `C:/Users/Administrator/.orca/bots/bot/specs/`）+ 5 份只存在于其它分支的报告（`item64-sandbox-controls`、`item104-war-visuals`、`item110-residents-a1`、`item114-sandbox-controls-v2`、`item115-transition-fade`（都在 `docs/reports/` 下，只是主干没有））。yumoai 的 2 条同理：`specs/` 下 `yumoai-node-failover`、`yumoai-ci-e2e-llama` 两份，主干的 `specs/` 里本来就没有。

- [x] G50: ADR 编号不重号
  CHECK: `ls docs/adr | cut -c1-4 | sort | uniq -d`；再 `grep -rn "0008-population-capacity\|0011-war-ignition"` 三仓
  EXPECT: 前一条无输出；后一条 0 命中（GATES.md 里这条规则自身、以及 世界盒子那份 docs-tidy 报告 的改名清单会命中这两个串，那是记录不是旧引用，实测时用 `grep -vE 'GATES\.md:|docs/reports/docs-tidy\.md:'` 排掉）
  CWD: .
  实测（2026-12-06）：三仓重复项均空；排掉那两处记录后三仓 0 命中（两份 ADR 已顺延到 0019 / 0020，`docs/adr` 现为 0001–0020 连号）。

- [x] G51: 代码注释里的报告路径同步
  CHECK: `grep -rn "REPORT-" src`
  EXPECT: 三仓 0 命中
  CWD: .
  实测（2026-12-06）：三仓均 0 命中（worldbox 4 个 Java 注释、scaffold 1 个 Java 注释里的旧路径已改成 `docs/reports/…`）。

- [x] G52: 世界盒子仍能构建
  CHECK: `./gradlew build --console=plain`；`ls build/libs/*.jar`；`unzip -l build/libs/worldbox-1.0.0.jar | grep -c worldbox.mixins.json`
  EXPECT: `BUILD SUCCESSFUL`；jar 存在；计数 ≥1
  CWD: worldbox 检出根
  实测（2026-12-06）：`BUILD SUCCESSFUL in 55s`，7 tasks executed；`build/libs/worldbox-1.0.0.jar` 894925 字节；`worldbox.mixins.json` 计数 `1`。

- [x] G53: 调试提醒 hook 实测五条命令
  CHECK:
  ```bash
  SID=gt
  printf '{"session_id":"%s","tool_name":"Bash","tool_input":{"command":"mcadb devices"}}' "$SID" | bash .claude/hooks/debug-hint/remind.sh
  printf '{"session_id":"%s","tool_name":"Bash","tool_input":{"command":"mcgate.cmd status"}}' "$SID" | bash .claude/hooks/debug-hint/remind.sh
  printf '{"session_id":"%s","tool_name":"Bash","tool_input":{"command":"./gradlew build"}}' "$SID" | bash .claude/hooks/debug-hint/remind.sh
  printf '{"session_id":"%s"}' "$SID" | bash .claude/hooks/debug-hint/reset.sh
  printf '{"session_id":"%s","tool_name":"Bash","tool_input":{"command":"mcadb devices"}}' "$SID" | bash .claude/hooks/debug-hint/remind.sh
  ```
  EXPECT: 第 1 条输出含 `docs/debug_md/INDEX.md` 的完整提醒；第 2、3 条在 15 分钟内静默（无输出）；`reset.sh` 后第 5 条又是完整提醒
  CWD: worldbox 检出根
  实测（2026-12-06）：第 1 条 `{"hookSpecificOutput":{"hookEventName":"PreToolUse","additionalContext":"⚠ 这看起来是要操作 Minecraft 实例。动手前先读 \`docs/debug_md/INDEX.md\`（入口、受控边界、已知坑），再打开 \`common_debug.md\` / \`sandbox_debug.md\`；起客户端或 GameTest 前先取机器槽位（mcgate），完事释放。"}}`；第 2、3 条无输出；`reset.sh` 无输出；第 5 条与第 1 条逐字相同。

- [x] G54: hook 挂载与可执行位
  CHECK: `grep -c '"PreToolUse"\|"PostCompact"' .claude/settings.json`；`git ls-files -s .claude/hooks/debug-hint/remind.sh`
  EXPECT: 计数 `2`；索引模式 `100755`
  CWD: worldbox 检出根
  实测（2026-12-06）：计数 `2`；`100755 b80195c43313ad865090144819d5d2f47ddb0f35 0	.claude/hooks/debug-hint/remind.sh`（`reset.sh` 同为 100755）。

- [x] G55: 项目 CLAUDE.md 结构齐
  CHECK: `grep -c '^## ' CLAUDE.md`；`grep -c 'docs/debug_md/INDEX.md\|GATES.md\|docs/adr/\|docs/reports/\|docs/debug_shots/\|硬规则\|事实分级\|冲突' CLAUDE.md`；`wc -l < CLAUDE.md`
  EXPECT: 二级标题 ≥4；关键条目都在；行数 ≤110
  CWD: worldbox 检出根
  实测（2026-12-06）：二级标题 `4` 个（硬规则 / 知识入口 / 验证与调试入口 / 文档与记忆同步规则）；关键词命中 `docs/debug_md/INDEX.md=2 GATES.md=3 docs/adr/=3 docs/reports/=3 docs/debug_shots/=1 硬规则=1 事实分级=1 冲突=4`；`68` 行。

- [x] G56: 两仓 debug-map.md 是同一份（硬链接）
  CHECK: `stat -c '%i %n'` 分别作用于 yumoai 侧与 scaffold 侧的 debug-map.md；`diff -q` 比两边；`head -3` 看任一份
  EXPECT: inode 相同；diff 无输出；首 3 行带「硬链接」说明行与原标题
  CWD: .
  实测（2026-12-06）：`65302194596993898 D:/app/yumoai-docs-tidy/docs/reports/debug-map.md` 与 `65302194596993898 D:/app/mc-ai-scaffold-docs-tidy/docs/reports/debug-map.md`；`diff -q` 后打印 `SAME`；首行 `> 同一份报告，yumoai 与 mc-ai-scaffold 各存一份（硬链接）；改一边必须同步另一边，验收跑 diff 确认。`，第 3 行 `# 调试地图交付报告（yumoai / mc-ai-scaffold）`。注意：硬链接建在两个临时工作树之间，主检出的那份 debug-map.md（`D:/app/yumoai` 下）要等 `docs-tidy` 合入 `main` 后才出现，届时需在主检出里重建同一条硬链接（工单 §5 已写明）。

- [x] G57: README 只剩事实更正
  CHECK: `grep -n "光滑 3D 地形网格\|黑虚空\|开发中" README.md`；`grep -c '^- \[x\] M[456]' README.md`
  EXPECT: 前一条 0 命中；后一条 `3`
  CWD: .
  实测（2026-12-06）：worldbox 前一条 0 命中、后一条 `3`（M4 / M5 / M6 三行都已是 `[x]`）。远景句已改成体素地形 + 像素精灵、盘外改成回字形海；「神级干预（开发中）」去掉「（开发中）」。yumoai 只把 `yumoai-1.0.2.jar`、`com.yumo233:yumoai:1.0.2` 更正成 `1.1.1`（`gradle.properties` 的 `mod_version=1.1.1`），scaffold README 核对后无事实错误、未改。

- [x] G58: 改动只碰文档
  CHECK: `git diff --stat <主干>...docs-tidy`
  EXPECT: 只出现 `.md`、`.claude/`、`CLAUDE.md`，以及仅注释路径变化的 `src/**/*.java`；不动 `build.gradle`、CI workflow、`src` 代码逻辑
  CWD: 各仓
  实测（2026-12-06）：worldbox `48 files changed, 210 insertions(+), 60 deletions(-)`（搬移多数是改名零改动；4 个 Java 全是注释路径：`client/ui/TerritoryBeam.java`、`client/ui/TerritoryClaim.java`、`far/FarTerrainRasterizer.java`、`sim/AllianceBonuses.java`）；yumoai `18 files changed, 15 insertions(+), 13 deletions(-)`；scaffold `14 files changed, 16 insertions(+), 14 deletions(-)`（1 个 Java 注释 `builtin/DiscoveryFunctions.java`）。三仓都没有 `build.gradle`、`.github/` 变动。

- [x] G59: 三仓分支已推 origin
  CHECK: `git rev-parse docs-tidy origin/docs-tidy`
  EXPECT: 两个哈希相同
  CWD: 各仓
  实测（2026-12-06）：worldbox 两行 `64418fc4c1218fcbabcdd4c3ee6f9ca54e730521`；yumoai 两行 `aa191725d0309ce07b26c4bc7ca602c131d28084`；scaffold 两行 `a7b2d57e0b84ec7187a1954009b9f16d092cb4ab`。只推 `docs-tidy`，没合主干。记录时是本条门禁所在提交之前一次提交；门禁条文提交后哈希自然前进一条，命令重跑仍是两行相同。

## 槽记录加固（G-S1 ~ G-S8，2026-12-07）

背景：有人用 `mcgate acquire --holder X --kind visual --no-idle-check` 拿到一个没有 run 目录的 visual 槽（当时只打一条 WARNING），再用 `mcadb launch --no-gate --gate-holder X` 起客户端；槽里 `rundir=` 空、`clientpid=` 空，门既读不到活动戳也杀不到进程，idle 回收永远不触发，只能干等 deadline，deadline 到了也只删 `owner.txt` —— 窗口就成了没人管的幽灵。这一组把六个口子堵上：盲槽必须显式确认、`attach` 自己补 rundir、`mcadb` 的 attach 失败即停、`status` 暴露 UNATTACHED、`verify --strict`、`kind` 与槽目录名一致。分支 `YuMo/mcgate-slot-integrity`，工单原文见 `docs/mcgate-slot-integrity.md`。

- [x] G-S1: 自检全过（含新增 N10~N17）
  - CHECK: `powershell -NoProfile -ExecutionPolicy Bypass -File bin/mcgate-selftest.ps1`（仓库根）
  - EXPECT: 退出码 0，最后一行 `mcgate selftest: OK 181/181 checks passed (30/30 test groups)`；全部用 `%TEMP%\mcgate-selftest-*` 假根，不碰真实门根
  - 证据：旧 T1~T6b 与 N1~N9 一条没删（84 条），新增 N10~N17 共 45 条（129 条基线）；Item 116（下面 G-C 组）先加 C1~C5 共 36 条到 165，改成「全机一份 + 自动生成」后又加 C6/C7 共 14 条、C3 因新增自动生成改断言 +2，所以现在是 181 条，129 条一条没删
  - CWD: .

- [x] G-S2: 盲槽要显式确认，不能只警告
  - CHECK: 假根下依次跑 `mcgate acquire --holder t --kind visual --hold 5 --timeout 5`、再加 `--no-idle-check`、再加 `--no-idle-check --accept-blind-slot`
  - EXPECT: 第一条退出码 1，输出 `ERROR: visual slots require --run-dir <worktree>/run (idle reclaim would be impossible); pass --no-idle-check --accept-blind-slot to override`，槽没建；第二条仍退出码 1，输出 `ERROR: a visual slot without --run-dir is a blind slot: ...`，槽没建；第三条退出码 0，`ACQUIRED ... blind=1 (no rundir: idle reclaim off, free this slot by hand)`，`owner.txt` 里 `blind=1`、`idlecheck=0`
  - 证据：selftest N1 / N10 / N11
  - CWD: .

- [x] G-S3: `status` 把盲槽报成 UNATTACHED
  - CHECK: 盲槽存在时跑 `mcgate status --kind visual` 与 `mcgate status --kind visual --json`
  - EXPECT: 槽行多一行 `blind=1`，客户端那栏是 `client=UNATTACHED (rundir unknown; idle reclaim off)`；`--json` 里该槽 `"blind":true`、`"unattached":true`，并且顶层仍是 `{"ok":true,"root":...,"slots":[...]}` 结构
  - 证据：selftest N11
  - CWD: .

- [x] G-S4: `attach --run-dir` 把 rundir 落盘
  - CHECK: 盲槽上跑 `mcgate attach --holder t --kind visual --client-pid $PID --run-dir <临时 run 目录>`，再 `mcgate status --kind visual --json`
  - EXPECT: 打印 `ATTACHED slot=visual-1 holder=t client=<pid> rundir=<该目录> (from --run-dir)`，`owner.txt` 的 `rundir=` 变成该目录，`status` 里 `"rundir"` 同步，`blind` 由 true 变 false
  - 证据：selftest N12
  - CWD: .

- [x] G-S5: `attach` 不给 `--run-dir` 时从客户端命令行反查
  - CHECK: 盲槽上先起一个命令行含 `net.minecraft.client.main.Main --gameDir <目标目录>` 的假客户端，再跑 `mcgate attach --holder t --kind visual --client-pid <该进程>`
  - EXPECT: 打印 `rundir=... (probed from client command line)`，`owner.txt` 写入反查到的目录，`blind=0`；反查不到时打印 `rundir=unknown (probe failed)` 与 `WARN: slot holder=t has clientpid but no rundir; idle reclaim will stay off`
  - 证据：selftest N13
  - CWD: .

- [x] G-S6: `mcadb launch --no-gate` 的 attach 失败要停客户端
  - CHECK: 盲槽上跑 `mcadb launch --no-gate --gate-holder <该 holder> --project <临时目录> --port 25998`；再静态检查 `bin/mcadb.cmd` 里 attach 失败分支
  - EXPECT: 第一条非 0 退出（strict verify 先拦下来：`ERROR: --no-gate refused: ...`），临时目录里不出现 `gradlew`/`mcadb-launch.log`；`bin/mcadb.cmd` 的 attach 失败分支含 `stopping the client this launch just started` 与 `exit 7`
  - 证据：selftest N14
  - CWD: .

- [x] G-S7: `verify --strict` 与 `kind`/目录名一致性
  - CHECK: 盲槽上跑 `mcgate verify --holder t --kind visual --strict` 与不加 `--strict` 的版本；再手改 `owner.txt` 的 `kind=headless` 后跑 `status`、`verify --strict`、`attach`
  - EXPECT: strict 盲槽退出码 1 且输出含 `UNSAFE slot=visual-1` 与 `slot is blind`；非 strict 退出码 0 且输出 `OK slot=visual-1 ... (not strict: blind slot accepted)`；`kind` 不一致时 `status` 打 `KIND-MISMATCH(dir=visual recorded=headless)`、`verify --strict` 打 `UNSAFE`、`attach` 退出码 3 且输出含 `says kind=visual but owner.txt records kind=headless`
  - 证据：selftest N15 / N16
  - CWD: .

- [x] G-S8: 同槽多客户端要全列出来
  - CHECK: 两个命令行都含 `net.minecraft.client.main.Main`、`--gameDir` 指向同一目录的假客户端同时运行时跑 `mcgate status --kind visual` 与 `--json`
  - EXPECT: 客户端那栏是 `client=MULTI(<pid1>,<pid2>) (alive)`（两个 pid 都在），`--json` 里同样含 `MULTI`
  - 证据：selftest N17
  - CWD: .

## mcgate 默认参数文件（G-C1 ~ G-C8，2026-12-07）

背景：改个超时要去动 `bin/mcgate.ps1`，而脚本一 `git pull` / `ff` 就被上游覆盖，主人的改动白写。这一组把默认值挪到一份 conf 里：纯 `KEY = value`、`#` 是注释，命令行参数仍然最优先，conf 只提供默认值。conf 缺失、某行写坏、键名打错、数字写成字都只打一条 `WARN`，那一项退回内置默认值，门照常发槽。`idle-min` 本次从 4 改成 3（主人要求：太久没操作的自动退位别太激进）。

**第一版把 conf 放在脚本同目录 `bin\mcgate.conf`，被否掉了**：这台机器上有几十个 worktree，每个 worktree 都有自己的 `bin\mcgate.ps1`，于是每个都会长出自己的一份 conf —— 改一次超时得改几十份，比原来还糟；而且默认没人会去建它，于是每条命令前面都挂一条 `WARN conf not found`。现在改成**全机一份** `%LOCALAPPDATA%\mc-dev-gate\mcgate.conf`，**第一次跑自动生成**（UTF-8 带 BOM、每个键上面一行中文注释），生成时打一行 `NOTE   conf created: <路径>`，之后不再吭声。优先级：**命令行参数 > `MCGATE_CONF` 环境变量指定的文件 > 脚本同目录的 `bin\mcgate.conf`（独立配置用，永不自动创建，没有就静默跳过）> 全机那份 > 脚本内置默认值**。工单见 Item 116，改动面只有 `bin/mcgate.ps1` / `bin/mcgate-selftest.ps1` / `README.md` / `GATES.md` / `.gitignore`。

- [x] G-C0: 每个参数、每个键上面都有一行中文注释
  - CHECK: 仓库根**在 PowerShell 窗口里**粘下面两段（Git Bash 会把 `$p` 当变量吃掉，要么就走 PowerShell，要么存成 `.tmp-c0.ps1` 用 `-File` 跑；`-Encoding UTF8` 不能省，PS 5.1 不写会按 GBK 解码、中文变 `？` 还会吞行）。第一段扫 param 块，第二段扫脚本里的自动生成模板（`$script:GateConfTemplate` 那段 here-string）：
      `$p=@(Get-Content bin\mcgate.ps1 -Encoding UTF8); $n=0; $miss=@(); for($i=1;$i -lt $p.Count;$i++){ if($p[$i] -match '^\s+\[.+\]\$\w+'){ $n++; if($p[$i-1] -notmatch '^\s*#'){ $miss += ('{0}: {1}' -f ($i+1),$p[$i].Trim()) } } }; if($miss.Count -eq 0){ 'ok: all ' + $n + ' mcgate.ps1 params have a # comment right above them' } else { 'MISSING:'; $miss }`
      `$c=@(Get-Content bin\mcgate.ps1 -Encoding UTF8); $k=0; $miss=@(); for($i=1;$i -lt $c.Count;$i++){ if($c[$i] -match '^#?(visual-slots|headless-slots|hold|idle-min|boot-grace-min|timeout|gate-root)\s*='){ $k++; if(($c[$i-1] -notmatch '^\s*#') -or ($c[$i-1] -notmatch '[^\x00-\x7F]')){ $miss += ('{0}: {1}' -f ($i+1),$c[$i].Trim()) } } }; if($miss.Count -eq 0){ 'ok: all ' + $k + ' template keys have a Chinese # comment right above them' } else { 'MISSING:'; $miss }`
  - EXPECT: 第一条输出 `ok: all 17 mcgate.ps1 params have a # comment right above them`；第二条输出 `ok: all 7 template keys have a Chinese # comment right above them`（`gate-root` 在模板里是注释掉的例子，也算一条）
  - 证据：17 个 param（含 `[switch]$Force` / `[switch]$NoKill` / `[switch]$Strict` 与带 `[Alias("idle-min")]` 的 `$IdleMin`）逐条有注释；模板 7 个键逐条有中文注释
  - CWD: .

- [x] G-C1: 真机 conf 在 `%LOCALAPPDATA%`，仓库里没有、也不许有
  - CHECK: `git ls-files bin/mcgate.conf`、`git check-ignore -v bin/mcgate.conf`，再看 `[Environment]::GetFolderPath("LocalApplicationData")`
  - EXPECT: 第一条**无输出**（仓库里没有 conf）；第二条输出含 `bin/mcgate.conf`（`.gitignore` 里那条忽略还在，防止有人手建一份 `bin/mcgate.conf` 提上去）；第三条是 `C:\Users\<用户>\AppData\Local`，拼出来就是 `C:\Users\<用户>\AppData\Local\mc-dev-gate\mcgate.conf`
  - 证据：脚本里 `$script:GateConfMachinePath = Join-Path (Join-Path $lad "mc-dev-gate") "mcgate.conf"`，`$lad` 来自 `[Environment]::GetFolderPath("LocalApplicationData")`，没有硬编码用户名
  - CWD: .

- [x] G-C2: 第一次跑自动生成全机 conf，status 打印的是它
  - CHECK: 仓库根、`MCGATE_CONF` 清空、门根指到临时目录（别碰真根里的活槽）：
    `MCGATE_ROOT="$TEMP/mcgate-gate-c2" bin/mcgate.cmd status`（Git Bash；cmd 里是 `set MCGATE_ROOT=%TEMP%\mcgate-gate-c2 && bin\mcgate.cmd status`）。**跑完把它删掉**（这台机器本来没有，别留东西）：`rm "$LOCALAPPDATA/mc-dev-gate/mcgate.conf"`
  - EXPECT: 退出码 `0`；第一行是 `NOTE   conf created: C:\Users\<用户>\AppData\Local\mc-dev-gate\mcgate.conf (编辑它就能改默认值，存盘即生效)`；`kind      :` 下面一行是 `config    : C:\Users\<用户>\AppData\Local\mc-dev-gate\mcgate.conf  idle-min=3 (reclaim at 180s)  boot-grace-min=10  hold=30  timeout=1800  visual-slots=1  headless-slots=2  (keys absent from the conf use the built-in defaults)`；生成的文件头三字节是 `ef bb bf`（UTF-8 BOM），`Get-Content … -Encoding UTF8` 读出来中文注释不乱码
  - 证据：selftest C3（自动生成 + 内置默认值生效）与 C6（生成目录、BOM、每个键的中文注释、键值等于内置默认）
  - CWD: .

- [x] G-C3: 命令行参数压过 conf
  - CHECK: 同上临时根，跑 `bin/mcgate.cmd status --idle-min 5 --hold 7 --visual-slots 3`
  - EXPECT: 退出码 `0`；config 行动态变成 `idle-min=5 (reclaim at 300s) ... hold=7 ...  visual-slots=3`，不含 `idle-min=3`；acquire 不带 `--hold` 时 `hold=7min`
  - 证据：selftest C2（--idle-min 9 → 540s、--headless-slots 3、acquire --hold 4 各一条）
  - CWD: .

- [x] G-C4: conf 写坏只 WARN，不罢工
  - CHECK: 先 `cp "$LOCALAPPDATA/mc-dev-gate/mcgate.conf" /tmp/conf.bak`，往全机 conf 末尾追加一行 `这一行没有等号`，再跑 `MCGATE_ROOT="$TEMP/mcgate-gate-c4" bin/mcgate.cmd status`；跑完 `cp /tmp/conf.bak "$LOCALAPPDATA/mc-dev-gate/mcgate.conf"` 还原（这台机器本来没有就 `rm` 掉）
  - EXPECT: 退出码 `0`；第一行是 `WARN   conf line 30: expected 'KEY = value', got '...' -- ignoring this line`（行号指向坏行），后面 config 行仍是 `idle-min=3 (reclaim at 180s) ... hold=30 ...`；坏行不影响其他键
  - 证据：selftest C4（四种坏法：缺等号 / 键名打错 / 数字写成字 / 负数，各一条 WARN，好行照样生效；`--json` 时 stdout 仍是合法 JSON，WARN 走 `confWarns` 字段）
  - CWD: .

- [x] G-C5: 生成之后不再吭声（第二次跑没有 NOTE、没有 WARN）
  - CHECK: 接着 G-C2 生成的那份 conf 再跑一次 `MCGATE_ROOT="$TEMP/mcgate-gate-c5" bin/mcgate.cmd status`
  - EXPECT: 退出码 `0`；输出里**既没有** `NOTE   conf created:` **也没有** `WARN`；config 行跟第一次逐字相同
  - 证据：selftest C6（第二次跑 `no NOTE and no WARN`，且 config 行与第一次相等）
  - CWD: .

- [x] G-C6: 门根优先级 `MCGATE_ROOT` > conf 的 `gate-root` > 老目录 > `%LOCALAPPDATA%`
  - CHECK: 用 selftest 的假部署（`$TEMP\mcgate-selftest-*\conf-*\bin\mcgate.cmd`）或临时改 conf 的 `gate-root`：不设 `MCGATE_ROOT` 跑 `status`；再设 `MCGATE_ROOT` 跑一次；再把 `gate-root` 写成 `Q:\nope\gate` 跑一次
  - EXPECT: 第一次 `gate root : <conf 里的目录>`（不存在会被建出来，无 WARN）；第二次 `gate root : <MCGATE_ROOT>`；第三次打出 `WARN   conf ... gate-root ... not usable` 一格且退出码仍是 `0`（回退到环境变量/内置默认，不崩）
  - 证据：selftest C5（带引号的 `gate-root = "D:\..."` 也认）
  - CWD: .

- [x] G-C7: `MCGATE_CONF` 压过脚本同目录的 `bin\mcgate.conf`
  - CHECK: 假部署里放一份 `mcgate.conf`（`idle-min = 5`、`hold = 21`），再把 `MCGATE_CONF` 指到另一份（`idle-min = 8`），跑 `status`
  - EXPECT: 退出码 `0`；config 行 `idle-min=8 (reclaim at 480s)`，**没有** `idle-min=5`；`hold=30`（同目录那份被整体忽略，不是逐键合并）；config 行里的路径是 `MCGATE_CONF` 那份
  - 证据：selftest C7
  - CWD: .

- [x] G-C8: 自检全程不碰真机 conf 和真根
  - CHECK: 跑自检前后各看一次 `Test-Path "$env:LOCALAPPDATA\mc-dev-gate\mcgate.conf"`；`git status --short`
  - EXPECT: 两次都是 `False`（自检用 `MCGATE_CONF` 指到 `%TEMP%\mcgate-selftest-*\*`，全机那份一次都没被创建/改写）；`git status --short` 无输出
  - 证据：selftest 顶部把 `MCGATE_CONF` 钉在 `$script:Base\hermetic.conf`，`finally` 里还原；C 组每一条都显式 `Set-ConfEnv` 到临时路径或 `""`（走同目录那份）
  - CWD: .

## 鼠标所有权（MO1 ~ MO10，2026-12-07）

背景：逐症状补丁会不断漏掉新的抓放路径和界面。本轮改为所有权模型：AI 态逻辑光标是
游戏内唯一权威，系统光标零触碰，真人鼠标在回调入口整体断流，接管按钮改用真人位置旁路。
模型与备选方案见 `docs/adr/0001-mouse-ownership.md`，术语见 `CONTEXT.md`。

- [ ] MO1: 完整构建产物与 mixin 同步
  - CHECK: `./gradlew build`（本地出 jar 可加 `-x test`，单测走 CI），再 `unzip -l build/libs/aiscaffold-1.0.0.jar | grep -E 'MouseHandlerMixin|InputConstantsMixin|aiscaffold.mixins.json'`，并打印 jar 里的 `aiscaffold.mixins.json`
  - EXPECT: `BUILD SUCCESSFUL`；jar 含 `MouseHandlerMixin.class`、`InputConstantsMixin.class`；json 的 `client` 数组同时包含两项
  - CWD: .

- [ ] MO2: PR 云检查全绿
  - CHECK: 推分支开 PR 后 `gh pr checks <PR>`（等 `build` 与 `windows-selftest` 跑完）
  - EXPECT: `build`、`windows-selftest` 均为 pass，无 pending/fail
  - CWD: .

- [ ] MO3: 所有权判定无头单测
  - CHECK: CI 的 `./gradlew test --no-build-cache` 跑 `MouseFocusRulesTest`
  - EXPECT: 15 条全绿；覆盖 ai/injecting 四种断流组合、逻辑光标同步与夹取、系统光标拦截、旁路坐标换算与接管按钮矩形
  - CWD: .

- [ ] MO4: 真机人类断流（OS 级乱动/乱点/滚轮 20 秒）
  - CHECK: AI 态第一人称世界内，用 PowerShell `Cursor.Position` 与 user32 输入乱动、乱点、滚轮 20 秒；前后读 `/api/input/cursor`、`/api/state`，截界面与背包
  - EXPECT: 逻辑 x/y 不随人类变；世界 yaw/pitch 不变；截图无按钮发白、槽位高亮、tooltip；OS 点顶部接管胶囊仍能切 human
  - CWD: .

- [ ] MO5: 真机指令连打不跳中心
  - CHECK: AI 连续执行 10 条 `/api/clientcommand`（含开关聊天屏、开关背包），每条后读 `/api/input/cursor`，同时用 PowerShell 采样 `Cursor.Position`
  - EXPECT: 10 条读数逻辑光标均不跳窗口中心；OS 系统光标位置全程不变
  - CWD: .

- [ ] MO6: 真机最小化期间零触碰
  - CHECK: 最小化窗口，AI 连打指令并开关界面；最小化与恢复后分别采样 `Cursor.Position` 和 `/api/state`
  - EXPECT: OS 光标位置不变；恢复后玩家位置、视角、界面状态正常，无崩溃
  - CWD: .

- [ ] MO7: 真机 AI 悬停生效
  - CHECK: AI 注入 move 到界面按钮和背包槽位，读 `/api/screen/ui` 的 `hover` 或存截图
  - EXPECT: 对应控件/槽位 hover=true（或截图可见高亮），AI 空闲时残留悬停消失
  - CWD: .

- [ ] MO8: 真机接管还原
  - CHECK: OS 级点击接管胶囊；随后用 OS 移动、点击、悬停，世界内转视角，敲键盘
  - EXPECT: `/api/control` 变 human；移动/点击/tooltip 正常；第一人称鼠标能转视角；键盘恢复；AI 注入返回 `human_control`
  - CWD: .

- [ ] MO9: 术语、ADR 与文档
  - CHECK: 查 `CONTEXT.md`、`docs/adr/0001-mouse-ownership.md`、本段 GATES、README 鼠标段与报告
  - EXPECT: `CONTEXT.md` 只有术语；ADR 说明为何放弃逐症状补丁及备选代价；README 与实现语义一致；报告逐条有命令和读数
  - CWD: .

- [ ] MO10: 收工清场
  - CHECK: `mcadb stop --project <工作区>`；`bin/mcgate.ps1 status`；`mc clients running: 0`；`git status --short`
  - EXPECT: 槽 free、客户端 0、无第二客户端；工作区干净（报告/证据除外）
  - CWD: .

- [ ] MO-FP: 第一人称 AI 态 OS 鼠标不得转视角、不得拽系统光标
  - CHECK: 第一人称世界内保持 AI 态，记录 `/api/state` 的 yaw/pitch 与 `Cursor.Position`；OS 级把鼠标从窗口中心移到四角再移回，连续 5 秒
  - EXPECT: yaw/pitch 数值完全不变；OS 光标停在人为摆放的位置，不被拉回窗口中心；`/api/input/cursor` 的 `physicalX/physicalY` 跟随人类位置而逻辑 x/y 不动
  - CWD: .



