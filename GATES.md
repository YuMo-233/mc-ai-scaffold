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

这三条缺陷是实测采出来的，不是推的：见 `REPORT-debugmap.md` §4.1/§4.2 与 `docs/debug_md/aiscaffold_debug.md`。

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
  - EXPECT: 两档结果并列写进 `REPORT-channel-fixes.md`；红了的条目两个结果都写，不许只写绿的那个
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
  - 证据：`D:/app/yumoai/docs/evidence-item57/`、`D:/app/yumoai/REPORT-item57.md`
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
