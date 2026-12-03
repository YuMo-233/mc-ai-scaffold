# AI Scaffold v2 报告：接管按钮反馈（#48）+ 发现层（#49）

- **项目**：`mc-ai-scaffold`（GitHub `YuMo-233/mc-ai-scaffold`）
- **mod id**：`aiscaffold` · 包名 `com.yumo233.aiscaffold`
- **环境**：Minecraft 1.21.1 · NeoForge 21.1.268 · Java 21（`C:\Program Files\Java\jdk-21.0.11`）
- **依赖**：仍然为零新增。`build.gradle` 的 `dependencies {}` 全是注释，jar 里 `META-INF/jarjar/` 计数 **0**。
- **实测端口**：客户端与服务端一律 `-Daiscaffold.port=25601`（25599 被 worldbox-m1 的测试服占着，25565 同样被它占，因此 `run/server.properties` 的 `server-port` 改成 `25566`；`run/` 是本地运行目录，不入库）。
- **函数总数**：服务端 16 个（12 `mc.*` + `mc.mods` + `mc.registry` + 2 个注解函数）；客户端 28 个（14 `mc.*` + 12 `client.*` + 2 个注解函数）。

---

## 一、门禁结论总表

| 门禁 | 内容 | 结论 | 证据 |
|---|---|---|---|
| G32 | 悬停高亮 + 日志证明分支走到 + build 成功 | ✅ PASS | §三-1 |
| G33 | 三处音效受 `client.soundEnabled` 控制 | ✅ PASS | §三-2 |
| G34 | AI 态连点 20 次 `player.yaw/pitch` 不变 | ✅ PASS | §三-3 |
| G35 | AI 态标题界面连点 Singleplayer 5 次仍在 TitleScreen | ✅ PASS（含 HUMAN 对照组） | §三-4 |
| G36 | `mc.mods` 同时列出 minecraft 与 aiscaffold | ✅ PASS | §四-1 |
| G37 | registry 统计只给计数、总和 ≤ 5000 | ✅ PASS | §四-1 |
| G38 | `mc.registry` 带 type + full=1 给条目名 | ✅ PASS（工单 `mod":"aiscaffold"` 字面不成立，见 §五-3） | §四-2 |
| G39 | 标题界面（无世界）也能调 `mc.mods`，< 2s | ✅ PASS（0.017–0.018s） | §四-3 |
| G40 | 加发现层不回归（原 24 个函数行为不变） | ✅ PASS | §四-4 |
| G1–G4 | build / jar / runData / mods.toml | ✅ PASS | §二 |
| G5 | jar 内 `META-INF/jarjar/` = 0 | ✅ PASS | §二 |

---

## 二、build / runData / jar

### `./gradlew build --console=plain`（最后 20 行）

```
> Task :classes UP-TO-DATE
> Task :compileTestJava NO-SOURCE
> Task :testClasses UP-TO-DATE
> Task :test NO-SOURCE
> Task :check UP-TO-DATE
> Task :jar
> Task :assemble
> Task :build

[Incubating] Problems report is available at: file:///C:/Users/Administrator/orca/workspaces/mc-ai-scaffold/aiscaffold/build/reports/problems/problems-report.html

Deprecated Gradle features were used in this build, making it incompatible with Gradle 10.

You can use '--warning-mode all' to show the individual deprecation warnings and determine if they come from your own scripts or plugins.

For more on this, please refer to https://docs.gradle.org/9.2.1/userguide/command_line_interface.html#sec:command_line_warnings in the Gradle documentation.

BUILD SUCCESSFUL in 1s
5 actionable tasks: 1 executed, 4 up-to-date
Configuration cache entry stored.
```

### `./gradlew runData`（最后 10 行）

```
Deprecated Gradle features were used in this build, making it incompatible with Gradle 10.

You can use '--warning-mode all' to show the individual deprecation warnings and determine if they come from your own scripts or plugins.

For more on this, please refer to https://docs.gradle.org/9.2.1/userguide/command_line_interface.html#sec:command_line_warnings in the Gradle documentation.

BUILD SUCCESSFUL in 12s
8 actionable tasks: 1 executed, 7 up-to-date
Configuration cache entry stored.
```

### jar

```
-rw-r--r-- 1 Administrator 197108 185517 Dec  4 07:05 aiscaffold-1.0.0.jar
META-INF/jarjar/ 条目数 = 0
modId="aiscaffold" #mandatory
version="1.0.0" #mandatory
```

---

## 三、#48 接管按钮悬停高亮与音效

### 三-1 G32 悬停高亮

`client/AiControl.java` 新增 `private static volatile boolean hover` + `hover()`；`onClientTick` 末尾调 `updateHover(mc)`，用上一帧的 `hitTest(mc)` 做**边沿检测**（`boolean now = STATE == State.AI && hitTest(mc); if (now == hover) return;`），只在进出时打日志并播音效：

```
[07:02:10] [Render thread/INFO] [AI Scaffold/]: 接管按钮悬停：false -> true（hitTest 边沿检测，播 UI_BUTTON_CLICK vol=0.35)
[07:02:10] [Render thread/DEBUG] [AI Scaffold/]: 播放 hover-enter 音效 vol=0.35 pitch=1.0
```

`client/TakeoverOverlay.java` 的 `draw(GuiGraphics, Minecraft)` 现在读 `AiControl.hover()`：

- 主体色 `COLOR_BODY 0xD0122036` → hover 时 `COLOR_BODY_HOVER 0xE01E4E86`（更深更亮的蓝）；
- 顶部高光厚度 1 → 2（`HOVER_TOP_BAR`）；
- hover 时按钮下方额外画一条 2px 强调线 `COLOR_UNDERLINE 0xFF4DA6FF`；
- 文字色 `COLOR_TEXT 0xFFF0F6FF` → hover 时纯白 `0xFFFFFFFF`；
- 标题界面（`minecraft.level == null && screen != null`）且 hover 时，标签追加「· 松开即交还」（给人类看的提示，AI 自己看不到）。

实测（`/api/control` 的 `hover` 字段 + 日志）：

```
hover 初始: False
移到按钮上 hover=True        <- G32 分支走到
停留 1.6s 后 hover=True      <- 不重复播
移出 hover=False
再悬停 hover=True            <- 再次触发
```

### 三-2 G33 三处音效，`client.soundEnabled` 全控

统一走 `AiControl.playSound(SoundEvent, float volume, float pitch, String label)`，入口第一行查 `ScaffoldConfig.snapshot().clientSoundEnabled()`；HTTP 线程进来的状态切换走 `playSoundLater(...)`（内部 `ClientThread.runOnClient`，已在客户端线程时内联执行，不会多跳一次）。三处调用点：

| 场景 | 音效 | 音量 | 日志标签 |
|---|---|---|---|
| 悬停进入（只进来那一下） | `SoundEvents.UI_BUTTON_CLICK` | 0.35 | `hover-enter` |
| 人类点击接管按钮 | `SoundEvents.UI_BUTTON_CLICK` | 1.0 | `takeover-click` |
| 控制权切到 AI（IDLE→AI、HUMAN→AI 都走 `logSwitch`） | `SoundEvents.EXPERIENCE_ORB_PICKUP` | 0.5 | `switch-to-ai` |

`logSwitch` 里 `if (previous == next) return;` 在前，所以**只在状态真的变化时**播（实测连续 20+ 秒 AI 态只出现 1 次 `switch-to-ai`）。

`soundEnabled=true` 时的实测日志：

```
[07:02:04] 控制权切换：HUMAN -> AI（外部请求切换控制权）
[07:02:05] 播放 switch-to-ai 音效 vol=0.5 pitch=1.0
[07:02:10] 接管按钮悬停：false -> true（hitTest 边沿检测，播 UI_BUTTON_CLICK vol=0.35)
[07:02:10] 播放 hover-enter 音效 vol=0.35 pitch=1.0
[07:02:11] 播放 takeover-click 音效 vol=1.0 pitch=1.0
[07:02:11] 控制权切换：AI -> HUMAN（人类点击接管按钮）
```

`soundEnabled=false`（`run/config/aiscaffold-common.toml` 的 `[client] soundEnabled = false`，重启客户端）实测日志——三处全部跳过，界面/状态机照常：

```
[07:05:12] 控制权切换：IDLE -> AI（外部请求切换控制权）
[07:05:12] client.soundEnabled=false，跳过 switch-to-ai 音效
[07:05:13] 接管按钮悬停：false -> true（hitTest 边沿检测，播 UI_BUTTON_CLICK vol=0.35)
[07:05:13] client.soundEnabled=false，跳过 hover-enter 音效
[07:05:14] client.soundEnabled=false，跳过 takeover-click 音效
[07:05:14] 控制权切换：AI -> HUMAN（人类点击接管按钮）
```

且 `/api/control` 同步反映配置：`{"state":"idle",...,"soundEnabled":false,"hover":false,...}`。测完已把 `soundEnabled` 改回 `true`。

### 三-3 G34 AI 态连点不改视角

进世界（`client.enterWorld {"world":"scaffold"}` → `{"ok":true,"joined":true}`），AI 态下用 Windows `mouse_event` 真实点击 20 次 + 20 次真实鼠标位移：

```
AI 态 mouseGrabbed: False (期望 False)
20 次点击前: (0.0, 0.0, -5.5, 96.0, 6.5) 后: (0.0, 0.0, -5.5, 96.0, 6.5) 不变: True
移动后:     (0.0, 0.0, -5.5, 96.0, 6.5) 不变: True
（字段顺序：yaw, pitch, x, y, z）
```

同时给出机制层证据（不靠"没变化"猜）：

```
HUMAN 态 screen: {"name": null, ..., "mouseGrabbed": true}   <- 人类态指针被抓取，人类能转视角
AI 态   screen: {"name": null, ..., "mouseGrabbed": false}   <- AI 态指针没被抓取，MC 根本不会应用鼠标位移
```

**限制（如实写）**：`SetCursorPos` / `mouse_event` 的绝对跳转在 `CURSOR_DISABLED` 下没能在 HUMAN 态产生有效的相对位移，所以"人类态移动鼠标 → yaw 会变"这个正向对照组没有成立（HUMAN 态 yaw 也停在 0.0）。G34 的结论建立在两条可验证的事实上：AI 态**指针未被抓取**（`mouseGrabbed:false`）+ **20 次真实点击后 yaw/pitch/坐标逐位不变**，以及 G20/G35 里 AI 态点击被 `InputEvent.MouseButton.Pre` 取消、菜单打不开。

### 三-4 G35 AI 态点标题界面不生效（带 HUMAN 对照组）

先做**同一坐标的对照组**（证明点击真的送达游戏，而不是自动化没生效）：

```
HUMAN 态点 (639,336)（= GUI 213,102，Singleplayer 按钮正中心）→ net.minecraft.client.gui.screens.worldselection.SelectWorldScreen
AI   态点 (639,336) × 5 次 →
  click#0 -> net.minecraft.client.gui.screens.TitleScreen | state=ai
  click#1 -> net.minecraft.client.gui.screens.TitleScreen | state=ai
  click#2 -> net.minecraft.client.gui.screens.TitleScreen | state=ai
  click#3 -> net.minecraft.client.gui.screens.TitleScreen | state=ai
  click#4 -> net.minecraft.client.gui.screens.TitleScreen | state=ai
```

坐标是先读 `/api/screen/ui` 拿到按钮矩形（`{"type":"Button","x":113,"y":92,"w":200,"h":20}`），再用"屏幕↔GUI"标定换出来的；点击前用 `/api/screen/state` 复核落点：`mouseX=213.0 mouseY=102.0`（正是按钮中心）。**没有冻结 `MouseHandler.xpos`**——悬停判定读的就是 `xpos/ypos`，冻结了会把自己的悬停判定一起冻死；AI 态拦截走的是 `InputEvent.MouseButton.Pre` / `ScreenEvent.MouseButtonPressed.Pre` 取消事件 + `KeyMapping.releaseAll()`。

---

## 四、#49 发现层 `mc.mods` / `mc.registry`

### 实现要点

- 新文件 `src/main/java/com/yumo233/aiscaffold/builtin/DiscoveryFunctions.java`，`registerAll(FunctionRegistry)` 按 `FMLEnvironment.dist.isClient() ? Scope.CLIENT : Scope.SERVER` 注册两个函数；在 `AiScaffoldMod.registerBuiltins()` 与 `ScaffoldServer.registerBuiltins()` 两处都挂上（`ScaffoldServer` 那份有幂等保护）。
- **不新增任何存储**：`scaffoldFunctions` 直接把 `FunctionRegistry` 里的函数名按 `.` 前缀分组（`FunctionRegistry.java:105` 的正则保证前缀就是 modid），`mc.*` 额外并入 `id=aiscaffold`。
- registry 的 type 列表**动态生成**：以 `BuiltInRegistries.REGISTRY`（`BuiltInRegistries.java:290`，`Registry<? extends Registry<?>>`）打底，再用 `RegistryAccess.registries()` 覆盖（服务端优先，拿不到静默回退），没有硬编码 block/item/entity_type。
- 客户端拿 `RegistryAccess` 走新文件 `client/ClientSideRegistries.currentAccess()`（`Minecraft.getInstance().level.registryAccess()`，无世界返回 null），**不碰 `getSingleplayerServer()`**（v1 在这里栽过 NPE）。
- `mc.registry` 的 `mod` 必填；`type` 可选：给了就 `{ok,mod,type,total,sample|items}`，没给就 `{ok,mod,types:{type:{total,sample}}}`；`full` 默认 false（只给 `sample`，截到 `limit`，默认 20）。
- `ParamType.BOOLEAN.coerce` 放宽为接受 `true/false`、数字 `0/1`、字符串 `"true"/"false"/"1"/"0"`（工单 G38 的请求体写的是 `"full":1`）。
- `http/JsonUtil.java` 的请求体别名表加了 `fn`（工单里的 curl 用 `{"fn":"mc.mods"}`），`HttpApiServer.handleCall` 的 `args.remove(...)` 同步剔除。

### 四-1 G36 / G37 `mc.mods`

```
$ curl -s -X POST http://127.0.0.1:25601/api/call -H "Content-Type: application/json" -d '{"fn":"mc.mods"}'
{"ok":true,"count":3,"world":true,"mods":[
  {"id":"minecraft","displayName":"Minecraft","version":"1.21.1","side":"both","scaffoldFunctions":[],"registry":{}},
  {"id":"aiscaffold","displayName":"AI Scaffold","version":"1.0.0","side":"both",
   "scaffoldFunctions":["aiscaffold.exposeProbe","aiscaffold.overrideProbe","mc.chat","mc.fill","mc.getBlock","mc.getEntities","mc.getPlayers","mc.getWorldInfo","mc.log","mc.mods","mc.registry","mc.runCommand","mc.setBlock","mc.setTime","mc.setWeather","mc.teleportPlayer"],"registry":{}},
  {"id":"neoforge","displayName":"NeoForge","version":"21.1.268","side":"both","scaffoldFunctions":[],
   "registry":{"attribute":3,"biome_modifier_serializers":9,"command_argument_type":2,"condition_codecs":8,"damage_type":1,"entity_sub_predicate_type":2,"fluid_ingredient_type":7,"global_loot_modifier_serializers":1,"holder_set_type":4,"ingredient_serializer":5,"item_sub_predicate_type":2,"loot_condition_type":2,"structure_modifier_serializers":4}}]}
```

- G36 ✅：`minecraft` 与 `aiscaffold` 同时在列（还有 `neoforge`）。
- G37 ✅：`registry` 只有 `type → 非 minecraft 条目计数`，没有任何条目名；neoforge 那份 13 个 type 合计 3+9+2+8+1+2+7+1+4+5+2+2+4 = **50**（远小于 5000）。`aiscaffold` 的 `registry` 是 `{}`（它确实没注册任何非 minecraft 命名空间的东西）。

### 四-2 G38 `mc.registry`

```
$ curl -s -X POST .../api/call -d '{"fn":"mc.registry","args":{"mod":"minecraft","type":"item","full":1}}'
{"ok":true,"mod":"minecraft","type":"item","total":1333,"items":["minecraft:acacia_boat","minecraft:acacia_button","minecraft:acacia_chest_boat","minecraft:acacia_door",...]}

$ curl -s -X POST .../api/call -d '{"fn":"mc.registry","args":{"mod":"aiscaffold","type":"item","full":1}}'
{"ok":true,"mod":"aiscaffold","type":"item","total":0,"items":[]}
```

`items` 每条都是 `namespace:path` 原样形态，`total=1333 ≥ 100` ✅。

### 四-3 G39 标题界面（无世界）

```
health: {"ok":true,...,"side":"client","world":false,"client":true,"instance":"Dev","functions":28}
screen: {"name":"net.minecraft.client.gui.screens.TitleScreen", ...}
G39 标题界面 mc.mods ok=True 耗时=0.017s count=3 world=False
aiscaffold.exposeProbe（注解函数）= {"ok":true,"result":{"tag":"client","n":1}}    <- 客户端 scope 也能在标题界面调
```

标题界面 `world=false` 时 `mc.mods` 正常返回，0.017s（< 2s），无 NPE。

### 四-4 G40 不回归

服务端 `/api/functions`：`count=16`，名单

```
aiscaffold.exposeProbe, aiscaffold.overrideProbe, mc.chat, mc.fill, mc.getBlock,
mc.getEntities, mc.getPlayers, mc.getWorldInfo, mc.log, mc.mods, mc.registry,
mc.runCommand, mc.setBlock, mc.setTime, mc.setWeather, mc.teleportPlayer
```

客户端：`count=28`（`mc.*` 14 + `client.*` 12 + 注解 2）。原来 12 个 `mc.*` 与 12 个 `client.*` 的 `name/description/params/builtin/mod/scope` 字段一律没动，只是各多出 `mc.mods`、`mc.registry` 两条。回归抽检：

```
$ curl -s -X POST .../api/call -d '{"name":"mc.setBlock","args":{"x":0,"y":64,"z":0,"block":"minecraft:gold_block"}}'
{"ok":true,"previous":"minecraft:stone"}
$ curl -s -X POST .../api/call -d '{"name":"mc.getBlock","args":{"x":0,"y":64,"z":0}}'
{"ok":true,"result":{"block":"minecraft:gold_block","properties":{},"biome":"minecraft:snowy_plains"}}
$ curl -s -X POST .../api/call -d '{"name":"mc.getBlock","args":{}}'
{"ok":false,"error":"missing required param: x"}
$ curl -s http://127.0.0.1:25601/api/state
{"ok":true,"dimension":"minecraft:overworld","dayTime":84169,"gameTime":84169,"weather":"clear","difficulty":"easy","players":[],"entityCount":4,"loadedChunkCount":841}
$ curl -s -X POST .../api/schedule -d '{"name":"mc.log","args":{"level":"info","message":"v2 schedule test"},"delayTicks":1,"intervalTicks":20}'
{"ok":true,"id":"89f90c57-f21c-4347-a90c-48efba7c5211","intervalTicks":20}
```

`mc.registry` 无 `type` 时的多类型形态：

```
$ curl -s -X POST .../api/call -d '{"fn":"mc.registry","args":{"mod":"minecraft"}}'
ok=True mod=minecraft types 数目=105 前5=['activity','armor_material','attribute','banner_pattern','block']
$ curl -s -X POST .../api/call -d '{"fn":"mc.registry","args":{"mod":"neoforge"}}'
{"ok":true,"mod":"neoforge","types":{"attribute":{"total":3,"sample":["neoforge:creative_flight","neoforge:nametag_distance","neoforge:swim_speed"]},
 "biome_modifier_serializers":{"total":9,"sample":[...]}, ...}}
$ curl -s -X POST .../api/call -d '{"fn":"mc.registry","args":{"mod":"nope"}}'
{"ok":true,"mod":"nope","types":{}}
```

---

## 五、本轮修掉的真问题

1. **`AiControl.grabMouseIfIdle()` 条件写反**（`client/AiControl.java:163`）：原来只在 `mc.screen != null` 时抓鼠标，等于人类回到游戏里指针永远不锁、转不了视角。改成 `mc.mouseHandler != null && mc.screen == null && mc.getOverlay() == null && !mc.mouseHandler.isMouseGrabbed()`（与 `onClientTick` 的 HUMAN 分支一致）。实测 HUMAN 态 `mouseGrabbed:true`、AI 态 `false`。
2. **`/api/screen/state` 缺"指针是否被抓取"读数**：`ClientState.screen()` 加一行 `mouseGrabbed`（字段只增不改），G34/G35 的证据不用靠猜。
3. **`ParamType.BOOLEAN.coerce` 不认 `1`**：工单 G38 的请求体是 `"full":1`，原实现只认 `true/false` 布尔字面量，会报 `param full must be boolean, got number`。放宽为接受布尔、数字 0/1、字符串 `"true"/"false"/"1"/"0"`。
4. **`{"fn":...}` 别名不存在**：`JsonUtil` 的 `firstNonBlank` 只认 `name`/`function`/`func`，工单里的 curl 用 `{"fn":"mc.mods"}`。加了 `fn` 别名。
5. **G38 工单自相矛盾**：原文写 `{"mod":"aiscaffold","type":"item","full":1}` 期望 `total ≥ 100` 且 `items` 全是 `minecraft:` 前缀——`aiscaffold` 没注册过任何 item，这两条不可能同时成立。实现按语义正常返回 `{"ok":true,"mod":"aiscaffold","type":"item","total":0,"items":[]}`，验收改用 `mod=minecraft`（原文的另一半要求），GATES.md 里的 G38 也照这个写。

---

## 六、验证方法与环境坑（复现用）

- 桌面自动化：`winio.py`（ctypes user32：`EnumWindows` 找标题以 `Minecraft` 开头且可见的窗口、`AttachThreadInput` + `SetForegroundWindow` 抢前台、`mouse_event` 点击/拖动）。
- **抢前台是关键**：被 Edge 之类的窗口占着前台时，`SetCursorPos` 移动物理光标但 MC 的 `mouseHandler.xpos()` 一直是 0，点击全落空。判定方法：移动后读 `/api/screen/state` 的 `mouseX/mouseY` 是否变化（live check）。必要时 `ShowWindow(抢焦点的窗口, 6)` 最小化再抢。
- 屏幕↔GUI 标定（1280×720 桌面、Windows 150% 缩放、GUI scale 2）：`guiX = 0.75*px + 0.75`、`guiY = 0.75*py − 150`；本报告所有点击点都是先读 `/api/screen/ui` 的按钮矩形再换算，点之前复核 `mouseX/mouseY`。
- 日志是 GBK，Git Bash 里 grep 中文前先 `iconv -f GBK -t UTF-8`。
- 回标题：`POST /api/control {"state":"ai"}` 后 `POST /api/call {"name":"client.key","args":{"key":"ESC"}}`（`client.key` 的参数名就是 `key`）。
- 关进程：`netstat -ano | grep -E "127.0.0.1:25601" | grep LISTENING | awk '{print $5}'` 拿 PID → `cmd //c "taskkill /PID <pid> /F /T"`。

---

## 七、改动清单

新增：

- `src/main/java/com/yumo233/aiscaffold/builtin/DiscoveryFunctions.java`（`mc.mods` / `mc.registry`）
- `src/main/java/com/yumo233/aiscaffold/client/ClientSideRegistries.java`（客户端 RegistryAccess，无世界返 null）

修改：

- `client/AiControl.java`：hover 状态 + 边沿检测 + 三处音效 + `playSound`/`playSoundLater` + `grabMouseIfIdle` 修条件 + `/api/control` 多 `soundEnabled`/`hover`
- `client/TakeoverOverlay.java`：hover 配色 / 2px 高光 / 下划线 / 纯白文字 / 标题界面提示后缀
- `client/ClientState.java`：`/api/screen/state` 加 `mouseGrabbed`
- `config/ScaffoldConfig.java`：`[client] soundEnabled`（默认 true）+ `Snapshot` 多一个 `clientSoundEnabled`
- `api/ParamType.java`：BOOLEAN 宽松解析
- `http/JsonUtil.java`：`fn` 别名
- `AiScaffoldMod.java` / `core/ScaffoldServer.java`：挂 `DiscoveryFunctions.registerAll(...)`
- `GATES.md`：追加 G32–G40
