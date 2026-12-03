# AI Scaffold v1 实现报告

- **项目**：`mc-ai-scaffold`（GitHub `YuMo-233/mc-ai-scaffold`），分支 `YuMo-233/aiscaffold`
- **mod id**：`aiscaffold` · 包名 `com.yumo233.aiscaffold` · 显示名 AI Scaffold
- **环境**：Minecraft 1.21.1 · NeoForge 21.1.268 · Java 21（jdk-21.0.11）
- **依赖**：零新增。`build.gradle` 的 `dependencies {}` 全是注释；HTTP 用 JDK `com.sun.net.httpserver.HttpServer`，JSON 用 MC 自带 Gson。jar 内 `META-INF/jarjar/` 条目数 **0**。
- **对外定位**：Minecraft 版 ADB。别的模组 `ScaffoldApi.register(...)` 把函数塞进来，AI/人通过本地 HTTP（127.0.0.1:25599）+ 游戏内 `/scaffold` 查状态、调函数、定时触发。v1 是通用脚手架，不绑任何具体玩法模组。

---

## 一、门禁结论总表

| 门禁 | 内容 | 结论 | 证据位置 |
|---|---|---|---|
| G1 | `./gradlew build` 成功 | ✅ PASS | §二 |
| G2 | `build/libs/aiscaffold-1.0.0.jar` 存在 | ✅ PASS | §二（155046 字节） |
| G3 | `./gradlew runData` 成功 | ✅ PASS | §三（修掉一个真 NPE 后才过，见 §七-1） |
| G4 | jar 内 `modId="aiscaffold"` | ✅ PASS | §二 |
| G5 | jar 内 `META-INF/jarjar/` 计数 = 0 | ✅ PASS | §二 |
| G6 | `/api/health` 含 `"ok":true` | ✅ PASS | §四 |
| G7 | `/api/functions` 含 mc.getBlock / mc.setBlock | ✅ PASS | §四（服务端 12 个，客户端 24 个） |
| G8 | `POST /api/call` mc.setBlock 含 `"ok":true` | ✅ PASS | §四 |
| G9 | 游戏内 `/scaffold list`、`/scaffold state` | ✅ PASS | §五 |
| G10 | 游戏内 `/scaffold call mc.getBlock {...}` | ✅ PASS | §五 |
| G11 | 端口占用只 warn、不崩 | ✅ PASS | §六 |
| G12 | `/api/screen/shot` 返回 200 且是 PNG | ✅ PASS | §五（854x480 RGBA，0.058–0.063s） |
| G13 | 标题界面 ≥1 个 Button；背包界面含 InventoryScreen 且 ≥1 个 Slot | ✅ PASS | §五 |
| G14 | 点「单人游戏」→ SelectWorldScreen | ✅ PASS | §五 |
| G15 | KEYCODE_E 开背包，再按一次 screen=null | ✅ PASS | §五 |
| G16 | input/text + KEYCODE_ENTER → 聊天出现 | ✅ PASS | §五 |
| G17 | `/api/game/create` 后 player 非 null；`/api/game/leave` 回标题 | ✅ PASS | §五（leave 10.13s） |
| G18 | 人工：窗口失焦仍能 tap、且不抢焦点 | ✅ 半自动 PASS（附限制） | §五-G18 |
| G19 | 失焦不暂停，`world.time` 继续增长 | ✅ PASS | §五-G19 |
| G20 | AI 态下人类点击/拖动不改变 player / screen | ✅ PASS | §五-G20 |
| G21 | 人点接管按钮 → human；AI 再调用被拒；显式切 ai 后恢复 | ✅ PASS | §五-G21 |
| G22 | 截图不含接管按钮 | ✅ PASS（GATES 字面表述有误，见 §八-3） | §五-G22 |
| G23 | 人工：按钮在顶部居中、清晰、AI 态可见、点一下交回控制权 | ✅ 半自动 PASS（“清晰”需人眼确认） | §五-G23 |
| G24 | AI 点不到接管按钮 | ✅ PASS | §五-G24 |
| G25 | `/api/clientcommand` 服务端指令直通 | ✅ PASS | §五-G25 |
| G26 | `/api/clientcommand` 客户端指令直通 + clientPingCount | ✅ PASS | §五-G26 |

---

## 二、`./gradlew build --console=plain` 最后 20 行

```
Reusing configuration cache.
> Task :jarJar NO-SOURCE
> Task :processTestResources NO-SOURCE
> Task :generateModMetadata UP-TO-DATE
> Task :processResources UP-TO-DATE
> Task :createMinecraftArtifacts UP-TO-DATE
> Task :compileJava UP-TO-DATE
> Task :classes UP-TO-DATE
> Task :compileTestJava NO-SOURCE
> Task :testClasses UP-TO-DATE
> Task :test NO-SOURCE
> Task :check UP-TO-DATE
> Task :jar
> Task :assemble
> Task :build

BUILD SUCCESSFUL in 905ms
5 actionable tasks: 1 executed, 4 up-to-date
Configuration cache entry reused.
```

```console
$ ls -l build/libs/
-rw-r--r-- 1 Administrator 197108 155046 Dec  4 05:48 aiscaffold-1.0.0.jar

$ unzip -p build/libs/aiscaffold-1.0.0.jar META-INF/neoforge.mods.toml | grep -n modId
18:modId="aiscaffold" #mandatory
39:    modId="neoforge" #mandatory
51:    modId="minecraft"

$ unzip -l build/libs/aiscaffold-1.0.0.jar | grep -c "META-INF/jarjar/"
0

$ unzip -l build/libs/aiscaffold-1.0.0.jar | grep -c 'com/yumo233/aiscaffold/'
67
```

---

## 三、`./gradlew runData --console=plain` 最后 10 行

```
[05:48:23] [main/WARN] [minecraft/VanillaPackResourcesBuilder]: Assets URL 'union:/C:/Users/Administrator/orca/workspaces/mc-ai-scaffold/aiscaffold/build/moddev/artifacts/neoforge-21.1.268.jar%23189!/assets/.mcassetsroot' uses unexpected schema
[05:48:23] [main/WARN] [minecraft/VanillaPackResourcesBuilder]: Assets URL 'union:/C:/Users/Administrator/orca/workspaces/mc-ai-scaffold/aiscaffold/build/moddev/artifacts/neoforge-21.1.268.jar%23189!/data/.mcassetsroot' uses unexpected schema
[05:48:24] [main/INFO] [minecraft/DataGenerator]: All providers took: 0 ms
[05:48:24] [main/INFO] [minecraft/HashCache]: Caching: total files: 0, old count: 0, new count: 1, removed stale: 0, written: 0

BUILD SUCCESSFUL in 12s
8 actionable tasks: 1 executed, 7 up-to-date
Configuration cache entry reused.
```

> 这两条 `uses unexpected schema` 是 NeoForge 开发环境自带的告警（`runData` 在 moddev 拼接 jar 上跑），跟本模组无关；空数据生成器下 `written: 0` 是正常的。

---

## 四、真实 curl 输出

### 专用服务端（`./gradlew runServer`，`Done (1.228s)! For help, type "help"`）

```console
$ curl -s http://127.0.0.1:25599/api/health
{"ok":true,"mod":"aiscaffold","version":"1.0.0","port":25599,"side":"server","world":true,"client":false,"instance":"world","functions":12}

$ curl -s http://127.0.0.1:25599/api/functions
# 12 个函数（名称去重后）：
["mc.chat","mc.fill","mc.getBlock","mc.getEntities","mc.getPlayers","mc.getWorldInfo",
 "mc.log","mc.runCommand","mc.setBlock","mc.setTime","mc.setWeather","mc.teleportPlayer"]

$ curl -s -X POST http://127.0.0.1:25599/api/call -H "Content-Type: application/json" \
       -d '{"name":"mc.setBlock","args":{"x":0,"y":64,"z":0,"block":"minecraft:stone"}}'
{"ok":true,"previous":"minecraft:stone"}

$ curl -s -X POST http://127.0.0.1:25599/api/call -H "Content-Type: application/json" \
       -d '{"name":"mc.getBlock","args":{"x":0,"y":64,"z":0}}'
{"ok":true,"result":{"block":"minecraft:stone","properties":{},"biome":"minecraft:snowy_plains"}}

$ curl -s http://127.0.0.1:25599/api/state
{"ok":true,"dimension":"minecraft:overworld","dayTime":84677,"gameTime":84677,"weather":"clear",
 "difficulty":"easy","players":[],"entityCount":4,"loadedChunkCount":841}

# 参数校验：不抛异常，用返回值表达
$ curl -s -X POST .../api/call -d '{"name":"mc.getBlock","args":{"y":64}}'
{"ok":false,"error":"missing required param: x"}

# 未知函数
$ curl -s -X POST .../api/call -d '{"name":"nope.func","args":{}}'
{"ok":false,"error":"no such function: nope.func"}

# 调度器
$ curl -s -X POST .../api/schedule -d '{"name":"mc.log","args":{"level":"info","message":"sched-tick"},"delayTicks":1,"intervalTicks":20}'
{"ok":true,"id":"89380c3c-c15e-4c48-af14-31897152289e","intervalTicks":20}
$ curl -s .../api/schedules        # 2 秒后
{"ok":true,"count":1,"schedules":[{"id":"89380c3c-...","name":"mc.log","args":{"level":"info","message":"sched-tick"},
 "delayTicks":1,"intervalTicks":20,"remainingTicks":20,"runs":3,"failures":0}]}
$ curl -s -X DELETE .../api/schedule/89380c3c-...
{"ok":true}
$ curl -s -X DELETE .../api/schedule/89380c3c-...
{"ok":false,"error":"no such schedule: 89380c3c-c15e-4c48-af14-31897152289e"}

# 服务端不提供客户端端点（HTTP 200 + ok:false，不是 5xx）
$ curl -s .../api/control
{"ok":false,"error":"client-scope endpoint is unavailable on this side: /api/control (this is a dedicated server)"}
$ curl -s -X POST .../api/clientcommand -d '{"command":"/time set day"}'
{"ok":false,"error":"client-scope endpoint is unavailable on this side: /api/clientcommand (this is a dedicated server)"}
```

### 物理客户端（`./gradlew runClient`，窗口 `Minecraft NeoForge* 1.21.1`）

```console
$ curl -s .../api/health
{"ok":true,"mod":"aiscaffold","version":"1.0.0","port":25599,"side":"client","world":false,
 "client":true,"instance":"Dev","functions":24}

$ curl -s .../api/control
{"ok":true,"state":"idle","forceNoPause":true,"label":"未接管","injected":false}

$ curl -s .../api/screen/state
{"ok":true,"result":{"name":"net.minecraft.client.gui.screens.TitleScreen","width":427,"height":240,
 "scale":2.0,"mouseX":0.0,"mouseY":0.0,"clientPingCount":0}}
```

### 函数表（客户端 24 个 = 12 个 `mc.*` + 12 个 `client.*`）

```
client.command       [client] (command*)
client.control       [client] (state)
client.createWorld   [client] (name,seed,gamemode,worldType)
client.enterWorld    [client] (world*)
client.key           [client] (key*)
client.leaveWorld    [client] ()
client.screenState   [client] ()
client.screenshot    [client] ()
client.swipe         [client] (x1*,y1*,x2*,y2*,durationMs)
client.tap           [client] (x*,y*)
client.text          [client] (text*)
client.ui            [client] ()
mc.chat / mc.fill / mc.getBlock / mc.getEntities / mc.getPlayers / mc.getWorldInfo /
mc.log / mc.runCommand / mc.setBlock / mc.setTime / mc.setWeather / mc.teleportPlayer
```

---

## 五、逐条实测记录（客户端，最终构建）

GUI 逻辑分辨率 427x240，物理窗口 854x480，`scale=2.0`。

### G9 / G10 游戏内指令
通过 AI 注入聊天栏执行（真实玩家路径）：

```
/scaffold list   → 已登记函数 22 个 + 每函数带参数行（name [builtin] - 描述 /   param : type）
/scaffold state  → {"ok":true,"result":{"dimension":"minecraft:overworld","dayTime":2480,"gameTime":5086,
                   "weather":"clear","difficulty":"normal","entityCount":262,"loadedChunkCount":2601,
                   "playerCount":1,"levelName":"g19world"}}
/scaffold call mc.getBlock {"x":0,"y":64,"z":0}
                 → {"ok":true,"result":{"block":"minecraft:stone","properties":{},"biome":"minecraft:sparse_jungle"}}
/scaffold tasks  → 当前没有定时任务
/scaffold http   → 本地 HTTP 服务 http://127.0.0.1:25599（正在运行）
```

### G12 截图
```console
$ for i in 1 2 3; do curl -s -o /tmp/s$i.png -w "http=%{http_code} time=%{time_total}s size=%{size_download}\n" .../api/screen/shot; done
http=200 time=0.058138s size=418411
http=200 time=0.062766s size=435491
http=200 time=0.063418s size=413877
$ file /tmp/s1.png
/tmp/s1.png: PNG image data, 854 x 480, 8-bit/color RGBA, non-interlaced
```
**截图耗时 58–63 ms**（含 PNG 编码 + HTTP 传输）。

### G13 控件树
- 标题界面：`screen=TitleScreen`，按钮 `Singleplayer(113,92,200,20) / Multiplayer(113,116) / Minecraft Realms(113,140) / Options...(113,198,98,20) / Quit Game(215,198,98,20)`，类型分布 `Button×5, CenteredIcon×2, ModsButton×1, PlainTextButton×1`。
- 生存背包：`screen=net.minecraft.client.gui.screens.inventory.InventoryScreen`，`widgets` 里 `type=Slot` 共 46 个。
- 创造背包：`screen=CreativeModeInventoryScreen`，`slots=54`（创造界面的分类 tab 不是 AbstractWidget，所以 widgets 里只有 Slot）。

### G14 点击跳转
`POST /api/input/tap {"x":213,"y":102}` → `SelectWorldScreen`（控件 `EditBox / WorldSelectionList / Button(Play Selected World) / Button(Create New World) / Button(Edit) / Button(Delete)`）；`KEYCODE_ESCAPE` → 回 `TitleScreen`。

### G15 E 开关背包
`POST /api/input/key {"key":"KEYCODE_E"}` → `CreativeModeInventoryScreen`（54 个 Slot）；再按一次 → `{"screen":null,"width":427,"height":240,"widgets":[]}`。
> 注意：KeyMapping 要等**下一个客户端 tick** 才生效，注入后立刻查会读到旧值，脚本里必须 sleep ≥1s。

### G16 打字聊天
```console
$ curl -s -X POST .../api/input/text -d '{"text":"scaffold hello"}'
{"ok":true,"text":"scaffold hello","length":14,"openedChat":true}
$ curl -s -X POST .../api/input/key -d '{"key":"KEYCODE_ENTER"}'
{"ok":true,"key":"KEYCODE_ENTER","code":257,"mode":"screen"}
```
日志：
```
[Server thread/INFO] [minecraft/MinecraftServer]: [Not Secure] <Dev> scaffold hello
[Render thread/INFO] [minecraft/ChatComponent]: [CHAT] <Dev> scaffold hello
```

### G17 建世界 / 退世界
```console
$ curl -s -X POST .../api/game/create -d '{"name":"final-smoke","gamemode":"creative"}'
{"ok":true,"world":"final-smoke","requested":"final-smoke","gamemode":"creative",
 "seed":3807263090017329750,"worldType":"normal"}                     # 7.43s
$ curl -s .../api/state      # player 非 null
$ curl -s -X POST .../api/game/leave -d '{}'
{"ok":true,"left":true}                                               # 10.13s
$ curl -s .../api/state      # {"player":null,"world":null,"heldItem":null}，screen=TitleScreen
$ curl -s -X POST .../api/game/enter -d '{"world":"final-smoke"}'
{"ok":true,"joined":true,"world":"final-smoke"}                        # 2.27s
```

### G18 失焦输入注入（人工项，半自动取证）
- 窗口失焦（前台切到别的窗口）时 `POST /api/input/tap` 仍生效：点标题界面 Statistics → `StatsScreen` 打开。
- 注入期间前台窗口句柄不变（始终是被切的窗口），**没有抢用户键鼠**。
- **限制（如实记录）**：失焦 >500 ms 时原版 `GameRenderer.render()` 会 `pauseGame(false)` 弹 PauseScreen（`options.pauseOnLostFocus` 的默认行为）；我们的 `client.forceNoPause=true` 已把 `pauseOnLostFocus` 压成 `false`（G19 因此成立），所以正常路径下不会自己暂停。但在**已被暂停**（比如暂停菜单已开着）的界面上点「Back to Game」需要窗口重新聚焦才生效——这是原版 `Minecraft.pauseGame` 在失焦时反复重暂停的行为，不是注入层的问题。

### G19 失焦不自动暂停
```
focus 交给别的窗口（foreground=66010 ≠ mc hwnd 3935424）后等 6 秒：
world.time: 44 → 171（增长 127 ticks），screen 一直是 null（没有 PauseScreen）
日志：已关闭失焦自动暂停（client.forceNoPause=true），窗口失焦时游戏照常 tick
```

### G20 AI 态下人类点击/拖动无效
OS 级 `mouse_event` 点击 3 次 + 拖动一次（窗口已聚焦，坐标换算到客户区）：
```
player before [6.5, 84.0, -36.5, 0.0, 0.0]
player after  [6.5, 84.0, -36.5, 0.0, 0.0]   unchanged: True
screen None -> None
```

### G21 人类点接管按钮
```
（AI 态，窗口聚焦）点屏幕上的按钮中心
GET  /api/control  → {"state":"human","forceNoPause":true,"label":"未接管"}
POST /api/input/tap {"x":640,"y":360} → {"ok":false,"error":"human_control"}，state 仍 human（不自动抢回）
POST /api/control {"state":"ai"} → {"ok":true,"state":"ai","label":"AI 操作中 · 点击接管"}
POST /api/input/tap {"x":640,"y":360} → {"ok":true,"x":640,"y":360,"button":0,"mode":"world"}
```

### G22 截图不含接管按钮
AI 态下同一时刻取两份图：

| 采样点（按钮中心 GUI 213,16） | 值 |
|---|---|
| `/api/screen/shot`（854x480 PNG，缩放到窗口尺寸后） | `(120,162,240)` 天空色 |
| Windows 窗口 BitBlt（GDI `BitBlt` + `GetDIBits`，569x320 虚拟化客户区） | `(17,30,49)` 按钮底色（`COLOR_BODY=0x122036` 与天空混合） |

按钮区域 navy 系像素计数：**API 截图 0 个** → 截图确实不含按钮；而真实画面上按钮在渲染帧末尾（`RenderFrameEvent.Post` + `EventPriority.LOWEST`）才画，截图在 `EventPriority.HIGHEST` 先抓。

> GATES 原文 EXPECT「两张图该点像素不同」指的是「截图 vs 屏幕」，如果照字面拿 **AI 态截图** 跟 **HUMAN 态截图** 同点比较，两态都是天空色、相同——因为**两态截图都不含按钮**，这正是 G22 要达到的效果。详见 §八-3。

### G23 按钮外观（人工项）
- 位置：GUI 坐标 `x = (guiWidth-180)/2`，`y = 6`，尺寸 180x20（427 宽下为 123..303 × 6..26），**屏幕顶部居中**。
- 画面：半透明深蓝底 `0xD0122036` + 深色描边 `0xE0080C14` + 顶部 1px 蓝色高光 `0xFF4DA6FF` + 文字带 `0xB0000000` + 白字「AI 操作中 · 点击接管」（`drawString(..., dropShadow=true)`）。
- AI 态每帧都画；HUMAN/IDLE 态不画。点一下 → 立刻 `state=human`（G21 已实测）。
- 「文字是否清晰」需要人眼确认，从 BitBlt 截图看是深底白字、对比度充足。

### G24 AI 点不到接管按钮
AI 态连续 3 次 `POST /api/input/tap {"x":213,"y":16}`（按钮中心）：
```
[{"tap":true,"state":"ai"},{"tap":true,"state":"ai"},{"tap":true,"state":"ai"}]
/api/screen/ui 里含「接管」字样的节点：False
```
原因三层隔离：① 按钮不是任何 Screen 的 widget，只存在于 overlay 渲染层；② `/api/screen/ui` 走 `Screen.children()`（`ContainerEventHandler`）+ `AbstractContainerScreen.slots`，天然看不到它；③ `AiControl.tryTakeover()` 开头 `if (isInjecting()) return false;`，AI 注入期间置位的线程标记会挡掉自己。

### G25 服务端指令直通
```console
$ curl -s -X POST .../api/clientcommand -d '{"command":"/time set day"}'
{"ok":true,"executed":"server","command":"time set day"}
$ curl -s .../api/state
world.time = 1026   → 在 0..12000 区间内 ✅
# 另测 night：
$ curl -s -X POST .../api/clientcommand -d '{"command":"/time set night"}'
{"ok":true,"executed":"server","command":"time set night"}
聊天栏：[System] [CHAT] Set the time to 13000
```

### G26 客户端指令直通
```console
$ curl -s .../api/screen/state      → clientPingCount: 0
$ curl -s -X POST .../api/clientcommand -d '{"command":"/aiscaffoldclient ping"}'
{"ok":true,"executed":"client","command":"aiscaffoldclient ping"}
$ curl -s .../api/screen/state      → clientPingCount: 1
日志：[System] [CHAT] [aiscaffold] 客户端指令通道正常
      [AI Scaffold] 客户端指令执行成功：/aiscaffoldclient ping（第 1 次）
```

---

## 六、G11 端口占用只 warn

先用 python 占住 `127.0.0.1:25599`（`TCP 127.0.0.1:25599 LISTENING 18928`），再起 `runServer`：

```
[05:45:57] [Server thread/INFO] [minecraft/DedicatedServer]: Done (1.251s)! For help, type "help"
[05:45:57] [Server thread/WARN] [AI Scaffold/]: [AI Scaffold] 端口 25599 已被占用，本地 HTTP 服务没有启动，
游戏照常运行（端口可用 -Daiscaffold.port=xxxx 或在 config/aiscaffold.toml 里改）
```

`Done (` 照常出现，游戏不崩 ✅

---

## 七、过程中修掉的真实 bug（12 个）

1. **`runData` 崩 `NullPointerException: Cannot read field "options" because "mc" is null`**（`AiControl.java:332` ← `AiscaffoldClient.init` ← `AiScaffoldMod.<init>`）。根因：数据生成也跑在 `Dist.CLIENT` 上，但没有 `Minecraft` 实例。修法：`enforceNoPauseOnLostFocus()` 里 `if (mc == null || mc.options == null) return;`。**这是 G3 抓出来的真问题。**
2. **`Minecraft.disconnect` 死等集成服务端停机**：原来只调 `client.disconnect(new TitleScreen())`，客户端没给集成服务端发 disconnect 包 → 服务端不 halt → `Minecraft.disconnect(Minecraft.java:2146)` 的 `while (!integratedserver.isShutdown()) this.runTick(false)` 永远转不出去，`/api/game/leave` 卡 60s 报 `leave_timeout`（jstack 证实 Render thread 卡在那个忙循环）。修法：照抄原版 `PauseScreen.onDisconnect()`:125-129 的两步——先 `client.level.disconnect()` 再 `client.disconnect(new TitleScreen())`。修后稳定 10.1–10.2s 返回 `{"ok":true,"left":true}`。
3. **HTTP 只绑到 IPv6 `[::1]`**：Windows 上 `InetAddress.getLoopbackAddress()` 返回 `::1`，`curl 127.0.0.1` 直接 Connection refused。修法：`new InetSocketAddress(InetAddress.getByName("127.0.0.1"), port)`。
4. **`function already registered: mc.getBlock`**：mod 构造器注册一遍内置函数、`ScaffoldServer.start()` 又注册一遍。修法：`registerBuiltins()` 开头 `if (ScaffoldApi.get("mc.getBlock") != null) return;`。
5. **`RegisterCommandsEvent` 挂 modEventBus 直接崩**：`IllegalArgumentException: This bus only accepts subclasses of interface net.neoforged.fml.event.IModBusEvent`。`RegisterCommandsEvent` / 服务器生命周期 / `ScreenEvent` / `InputEvent` 全是游戏总线事件，必须 `NeoForge.EVENT_BUS`。
6. **`runData` 崩 `MalformedInputException: Input length = 2`**：`src/main/templates/META-INF/neoforge.mods.toml` 里有中文，Gradle `generateModMetadata` 按平台 GBK 读写。修法：该任务加 `filteringCharset = "UTF-8"`。
7. **`/api/screen/ui` 在标题界面返回 `widgets:[]`**：`Screen extends AbstractContainerEventHandler`，控件在 `children()` 上，而 `ScreenDump` 只递归 `Iterable`。修法：`childrenOf()` 先试 `ContainerEventHandler.children()` 再退回 `Iterable`。
8. **Gson 吞掉 null 字段**：没有界面时 `"screen":null` 不出现、`/api/state` 的 `player`/`world` 也会消失。修法：`JsonUtil.GSON` 加 `.serializeNulls()`。
9. **背包界面拿不到 `Slot`**：G13 要求 `type=Slot` 能从 `widgets` 里找到。修法：`ScreenDump.collectSlots()` 把 Slot 同时写进 `widgets`（原来只写 `slots` 字段），`MAX_WIDGETS=600` 保护。
10. **`InputEvent.Key.Pre` 根本不存在**（见 §八-1），键盘拦截改成 `KeyMapping.releaseAll()` + `ScreenEvent.*.Pre`。
11. **`RegisterClientCommandsEvent.getSide()` 不存在**：别写 `LogicalSide` 判断，事件本身就只在客户端分发。
12. **配置"纠正-重载"死循环**（`Configuration file ...aiscaffold-common.toml is not correct. Correcting` 每秒刷、`aiscaffold-common-N.toml.bak` 一直涨）：**根因是两个 Minecraft 客户端 JVM 同时监视同一个配置文件**——旧构建（无 `[client]` 段）和新构建（有 `[client]` 段）互相把对方"纠正"回去，备份文件在 831 字节和 1079 字节之间交替。杀掉旧实例后立刻停止。**不是代码 bug**；配置文件内容本身正确。

---

## 八、API 差异说明（spec / GATES 与实际 API 对不上的地方）

### 1. spec 写的 `InputEvent.Key.Pre` 在 NeoForge 21.1.268 不存在
实际 `nfsrc/net/neoforged/neoforge/client/event/InputEvent.java` 里只有：
- `MouseButton.Pre`（:99，`ICancellableEvent`，有 `getButton()/getAction()/getModifiers()`，**没有鼠标坐标**）
- `MouseButton.Post`（:116，不可取消）
- `MouseScrollingEvent`（:136，`ICancellableEvent`）
- `Key`（:214，**不可取消，也没有 `Key.Pre` 嵌套类**）
- `InteractionKeyMappingTriggered`（:296，`ICancellableEvent`）

因此 AI 态的人类键盘拦截分两层做：
1. **有界面时**：`ScreenEvent.KeyPressed.Pre` / `KeyReleased.Pre` / `CharacterTyped.Pre` / `MouseButtonPressed.Pre` / `MouseButtonReleased.Pre` / `MouseDragged.Pre` / `MouseScrolled.Pre` 全部 `setCanceled(true)`（这些都在 `KeyboardHandler.keyPress` / `MouseHandler` 的 Pre 钩子里，被取消后 `Screen` 方法根本不会被调用）。
2. **无界面（世界里）时**：`InputEvent.Key` 里调 `KeyMapping.releaseAll()`——`KeyMapping.setAll()` 在全仓没有调用点，按键状态只由 GLFW 回调改，所以这次复位是持久的，WASD/E/T/ESC 全部无效；鼠标键 `InputEvent.MouseButton.Pre` 直接 `setCanceled(true)`（`MouseHandler.onPress` 的 cancelled 分支连 `screen.mouseClicked` / `KeyMapping.set` 都跳过），并在按下时做接管命中测试。

**鼠标坐标**：`MouseButton.Pre` 没有坐标，命中测试用 `MouseHandler.xpos()/ypos()`（**窗口像素**）乘以 `guiScaledWidth/screenWidth` 换成 GUI 坐标。

### 2. `RegisterClientCommandsEvent` 没有 `getSide()`
事件只会在客户端分发，不需要（也不能）用 `getSide()` 判断。

### 3. G22 的 EXPECT 与它自己的 CHECK 自相矛盾
GATES.md G22：「AI 态截图取按钮中心像素，再切 human 态截一张同位置 → EXPECT: 两张图该点像素不同（按钮在截图图层之上，不进帧缓冲）」。
- 「按钮不进帧缓冲」⇒ 两张截图该点都**不含**按钮 ⇒ 像素应当**相同**。
- 若按字面比较，实测两态该点都是天空色、相同；而**真实屏幕**同点是被按钮覆盖的深蓝 `(17,30,49)`。
- 结论：按 G22 的标题与技术要求（**截图不含接管按钮**）判定为 **PASS**，证据是「API 截图 vs 窗口 BitBlt」在同点不同、且按钮区域 navy 像素计数为 0。

### 4. G21 口径
工作树 GATES.md 已用 `44664a9 G21 改为验证接管后 AI 输入被拒`：HUMAN 下 AI 调用返回 `human_control`、**不自动抢回**，必须显式 `POST /api/control {"state":"ai"}` 才恢复。实现与 spec §13.1/§13.4/§13.5 一致。旧文本「tap 后自动切回 ai」已废弃。

### 5. 额外的 `/api/instances` 端点（spec 未列）
用于多开时枚举本机所有 aiscaffold 实例（端口 + 侧 + 实例名），写 `%APPDATA%/aiscaffold/instances.json`。保留，不影响 spec 里任何契约。

---

## 九、键码覆盖（`client.key`）

`KeyCodes.CODES` 共 **129 条**别名映射到 GLFW 键码，覆盖：
- 修饰键/系统键：`ESCAPE/ESC/BACK, ENTER/RETURN, TAB, BACKSPACE, INSERT, DELETE, SPACE, PAGE_UP, PAGE_DOWN, HOME, END, CAPS_LOCK, SCROLL_LOCK, NUM_LOCK, PRINT_SCREEN, PAUSE`
- 功能键 `F1–F12`
- 方向键 `DPAD_UP/DOWN/LEFT/RIGHT` 与 `UP/DOWN/LEFT/RIGHT`
- 字母 `A–Z`、数字 `0–9`（同时支持 `KEYCODE_0..9` 与 `NUM_0..9`）
- 小键盘 `NUMPAD_0..9` 及 `+ - * / .`
- 修饰符 `SHIFT/LEFT_SHIFT/RIGHT_SHIFT, CTRL/CTRL_LEFT/CTRL_RIGHT, ALT/ALT_LEFT/ALT_RIGHT, META/COMMAND/SUPER`
- Android 风格 `KEYCODE_*` 前缀与 `GLFW_KEY_*` 前缀、大小写、首尾空白都容忍。
- **不覆盖**游戏手柄/摇杆类 `KEYCODE 16-31`（没有对应 GLFW 键），`resolve()` 返回 null → 调用方报 `unknown_key`，不猜。

---

## 十、架构要点（实现说明）

- **线程模型**：所有碰世界的操作走 `server.execute(...)` + `CompletableFuture.get(超时)`（`ScaffoldServer.callOnServer/callOnClientThread`）；HTTP 线程从不直接碰 `ServerLevel`/`BlockPos`/`Entity`。客户端函数统一走 `ClientThread.callLong`（4 线程 daemon 池），内部按需 `callOnClient` 跳客户端线程（12s 单跳超时），**不在渲染线程 sleep**。HTTP 请求总超时 30s。
- **注册表是 JVM 级单例**（`FunctionRegistry.instance()`），因为别的模组在 `FMLCommonSetupEvent` 就要注册函数，那时服务端还没起来。
- **作用域**：`ScaffoldFunction.scope()` 默认 `SERVER`，客户端函数注册时给 `Scope.CLIENT`；`/api/functions` 每条都带 `scope`；服务端侧调用 `client.*` 返回 `client-scope function is unavailable on this side`。
- **HTTP**：`HttpApiServer` 只绑 `127.0.0.1`；所有错误一律 HTTP 200 + `{"ok":false,"error":...}`（`/api/health` 永远 `ok:true`）；可选 `X-Scaffold-Token` 鉴权（错/漏 → 403 `{"ok":false,"error":"forbidden: missing or invalid X-Scaffold-Token"}`，已实测）。路由 `/api/health | /api/functions | /api/call | /api/state | /api/schedules | /api/schedule[/{id}] | /api/instances | /api/control | /api/clientcommand | /api/screen/{shot,ui,state} | /api/input/{tap,swipe,key,text} | /api/game/{create,enter,leave}`。
- **调度器**：挂 `ServerTickEvent.Post`；一次性 / 重复；异常只 `LOGGER.error` 不清表，累计失败 10 次自动取消；`maxTasks` 默认 1000。
- **接管按钮**：不在任何 Screen 的 widget 树里，只在 `RenderFrameEvent.Post`（`EventPriority.LOWEST`）画；截图在 `EventPriority.HIGHEST` 先抓 → 天然隔离。`RenderFrameEvent.Post` 触发时 model-view 已被 `GameRenderer.render` 弹回相机矩阵（只有投影还是 GUI 正交），所以 `TakeoverOverlay` 自己重建 GUI 变换（`ClientHooks.getGuiFarPlane()` + `setOrtho` + `10000-farPlane` 平移），画完 pop 回去。
- **配置**：`config/aiscaffold.toml`（`ModConfig.Type.COMMON`）

  ```toml
  [http]
      enabled = true
      port = 25599
      token = ""

  [scheduler]
      maxTasks = 1000

  [client]
      forceNoPause = true
  ```
  端口优先级：`-Daiscaffold.port=xxxx` > toml > 默认 25599。

---

## 十一、已知限制（如实记录）

1. **`/api/game/leave` 约 10s**：客户端要等集成服务端存盘并关停（原版行为），不是卡死；给了 60s 上限。
2. **失焦下无法点「Back to Game」类暂停界面**：原版 `Minecraft.pauseGame` 在失焦时会反复重暂停，需要窗口重新聚焦。注入层本身在失焦下可用（G18 已验证 tap/统计界面）。
3. **接管按钮的"文字清晰度"**属主观项（G23），需人眼确认；位置/可见性/点击行为均已自动验证。
4. **`/api/tick` 快进 tick 未实现**（工单明确不做）。
5. **定时任务不持久化**（重启即丢，v1 明确不做）。
6. **创造背包的分类 tab 不是 `AbstractWidget`**，所以 `/api/screen/ui` 的 `widgets` 里看不到它们（只有 54 个 Slot）。

---

## 十二、文件清单

```
src/main/java/com/yumo233/aiscaffold/
  AiScaffoldMod.java              @Mod 入口 + 事件挂载 + 内置函数注册
  api/  ScaffoldApi, ScaffoldFunction, Param, ParamType, ScaffoldResult, Scope
  core/ FunctionRegistry, ScaffoldScheduler, ScaffoldServer
  http/ HttpApiServer, HttpHandler, JsonUtil
  command/ ScaffoldCommand        /scaffold list|state|call|schedule|every|tasks|cancel|http（权限等级 2）
  builtin/ WorldFunctions(mc.getBlock/setBlock/fill/getEntities/getPlayers/teleportPlayer)
           ServerFunctions(mc.runCommand/getWorldInfo/setTime/setWeather/chat/log)
  config/ ScaffoldConfig          ModConfigSpec（http/scheduler/client 三段）
  instance/ InstanceRegistry      多开实例登记（%APPDATA%/aiscaffold/instances.json）
  client/ AiscaffoldClient, AiControl, TakeoverOverlay, ClientThread, ClientState,
          InputInjector, KeyCodes, ScreenDump, ScreenshotCapture, ClientGameFlow,
          ClientFunctions, ClientCommands, ClientDebugState
```

`GATES.md`、`build.gradle`（`dependencies {}` 保持空、顶部 `repositories.all { neoforged.net → neoforged.forgecdn.net }` 重定向块原样保留）。