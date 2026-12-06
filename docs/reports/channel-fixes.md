# 三通道缺陷修复报告（Item #55）

针对实测采出来的三条通道缺陷（`docs/reports/debug-map.md` §4.1/§4.2、`docs/debug_md/aiscaffold_debug.md`）：

| # | 缺陷 | 现象 |
|---|---|---|
| 1 | `client.createWorld` 的 `name` 永远拿不到 | 世界名只能落默认 `scaffold` 系列，`"args":{"name":…}` 被吞 |
| 2 | `/api/clientcommand` 在非渲染线程执行 | 开界面的客户端指令 → 渲染系统被错误线程调用 → 界面初始化半途 → 下一帧渲染回调拿空对象 → 客户端崩 |
| 3 | 自绘界面（AUI 那类）收不到合成点击与合成文本 | 文本打不进输入框（一直显示占位文本），点击没反应；按键（Esc / V）却正常 |

代码分支 `YuMo-233/AIScaffold-通道修复`，测试端口 **25606**。全部门禁见 `GATES.md` 的
「三通道修复（Q1–Q7，Item #55）」一节；本报告只记录「为什么这么改」和实测读数。

---

## 1. 缺陷 1：`name` 参数被误删

### 根因（已复核，与实测报告一致）

`src/main/java/com/yumo233/aiscaffold/http/JsonUtil.java` 的 `readCallRequest`：请求体没有 `args` 键时，
`asArgs` 直接把**整个 body** 当参数返回；紧接着 `src/main/java/com/yumo233/aiscaffold/http/HttpApiServer.java`
的 `handleCall` 无条件执行

```java
args.remove("name");
args.remove("function");
args.remove("args");
```

于是 `"args":{"name":"我的世界"}` 里的 `name` 也被当成「调用语法键」删掉，
`ClientGameFlow.createWorldInternal` 收到的 `name` 永远是 `null`，只能落 `scaffold`。

### 改法

- `JsonUtil` 新增三组键集合与 `public static boolean isCallSyntaxKey(String)`：
  - `FUNCTION_NAME_KEYS = {"function","fn","name"}`（函数名候选键，按这个优先级取）
  - `ARGUMENT_KEYS = {"args","arguments"}`（参数容器键）
  - `BARE_STRUCTURAL_KEYS = {"function","fn","args","arguments"}`（裸写法 tail 里要剔掉的键，**不含 `name`**）
  - `CALL_SYNTAX_KEYS = {"name","function","fn","args","arguments"}`（只用于 query 合并过滤 / `isCallSyntaxKey`）
- `readCallRequest` 重写：
  - 裸写法 `name client.createWorld {"name":"我的世界"}` → 用 `split("\\s+", 3)` 切三段：首词是 `name`/`function`/`fn` 时，
    **第二词才是函数名**，tail 是第三段；首词不是键时，首词即函数名、其余是 tail。head 不进参数；
    tail 顶层只排除 `BARE_STRUCTURAL_KEYS`，所以 `name` 原样留作参数。
  - 对象写法 `{"name":…,"args":{…}}` → 先按优先级找函数名键（`usedFunctionNameKey`），显式 `args`/`arguments`
    子对象优先、**一个键都不删**，顶层平铺的其余键再 `putAll` 进去；平铺时只排除「真正充当函数名的那个键」
    和容器键，`name` 不当函数名键时保留。
  - 注意 `objectArgs` 里排除条件写的是 `key.equals(nameKey) || BARE_STRUCTURAL_KEYS.contains(key)`；
    最初写成 `isCallSyntaxKey(key)`，会把平铺写法的 `name` 一起排掉（`{"function":"client.createWorld","name":"平铺测试"}`
    解析成空 args），已修正。
- `HttpApiServer.handleCall` 删掉那三行 `args.remove(...)`，只在合并 query 参数时过滤
  （`?name=…` 是调用语法，不当作参数；body 里显式 `args` 子对象中的同名键保留）。
- `JsonUtil` 里「参数平铺在顶层」的注释改成与实现一致，并把三种写法 + 两条提取规则写进 `readCallRequest` 的 javadoc。

### 验证：离线探针（不碰游戏）

离线探针直接调 `JsonUtil.readCallRequest`，输入 / 输出原文：

```
BODY   {"name":"client.createWorld","args":{"name":"我的世界"}}
  name -> client.createWorld
  args -> {name=我的世界}
BODY   {"function":"client.createWorld","name":"平铺测试"}
  name -> client.createWorld
  args -> {name=平铺测试}
BODY   name client.createWorld {"name":"裸写法测试"}
  name -> client.createWorld
  args -> {name=裸写法测试}
BODY   {"name":"client.createWorld","args":{"gamemode":"creative"}}
  name -> client.createWorld
  args -> {gamemode=creative}
BODY   {"name":"mc.getBlock","args":{"x":0,"y":64,"z":0}}
  name -> mc.getBlock
  args -> {x=0, y=64, z=0}
BODY   {"name":"mc.getBlock","x":0,"y":64,"z":0}
  name -> mc.getBlock
  args -> {x=0, y=64, z=0}
BODY   {"name":"client.text","args":{"text":"hello"}}
  name -> client.text
  args -> {text=hello}
BODY   client.text {"text":"hi"}
  name -> client.text
  args -> {text=hi}
BODY   {"fn":"client.tap","arguments":{"x":10,"y":20}}
  name -> client.tap
  args -> {x=10, y=20}
BODY   {"args":{"name":"只有args"}}
  name -> null
  args -> {name=只有args}
EMPTY  -> IllegalArgumentException: request body is empty
```

游戏内实测（Q3/Q4）见 §4 与 `GATES.md`。

---

## 2. 缺陷 2：客户端指令派回渲染线程

### 根因（已复核）

`ClientCommands.run(String)` 直接在调用线程（HTTP 流线程）上执行 `ClientCommandHandler.runCommand(command)`。
开界面的指令（比如 yumoai 的设置页）会创建并打开 `Screen`，界面初始化碰渲染系统 / OpenGL 就被拽到错线程，
日志抛「渲染系统被错误的线程调用」，界面只初始化了一半，下一帧渲染回调拿到空对象 → 客户端崩。
人手敲同一条没事，是因为键盘事件本来就在渲染线程派发。

### 改法

`src/main/java/com/yumo233/aiscaffold/client/ClientCommands.java`：

- `run()` 先把整条指令派回渲染线程（`Minecraft#execute` + `CompletableFuture`），拿到结果再回给 HTTP 调用方；
  已经在渲染线程上时直接执行（`ClientThread.isClientThread()`），避免自己等自己。
- 等待上限 `CLIENT_THREAD_TIMEOUT_MILLIS = 5000`；超时回 `{"ok":false,"error":"timeout"}` 并打一条 warn，不无限阻塞。
- 渲染线程执行体 `runOnClientThread`：
  - `ClientCommandHandler.runCommand` 抛异常不再变 500，记 debug 后降级交服务端；
  - 客户端没接住、且服务端也不认识（`serverCommandExists`）→ `{"ok":false,"error":"unknown_command"}`；
  - 其余交服务端 `getConnection().sendCommand(command)`，记 `executed="server"`。
- `serverCommandExists` 先查 `ClientCommandHandler.getDispatcher()` 再查 `getConnection().getCommands()`。
  原因：NeoForge 把客户端指令并进了 `getCommands()`（补全用），只看它会把 `/aiscaffoldclient nope`
  当「服务端也认识」而错发出去，返回 `executed:"server"`；先查客户端自己的 dispatcher 就能判出是客户端指令写错。
  服务端指令表还没同步下来（`dispatcher == null` 或根节点为空）时不做判断，照旧发出去。
- 服务端指令路径没动（仍然是 `sendCommand`）。
- 顺带加了一条只读的客户端指令 `/aiscaffoldclient aui`，用来打开 Q6 的自绘界面替身（见 §3）。

---

## 3. 缺陷 3：自绘界面的合成输入

### 根因（已复核）

`InputInjector` 原来只有一条路：直接调界面对象（`Screen#mouseClicked`/`#mouseReleased`/`#charTyped`），
而且 `textInternal` 还忽略 `charTyped` 的返回值。AUI 那类自绘界面的页面元素不挂在这条路上——
它们的输入监听在界面事件层（`ScreenEvent.CharacterTyped` / `ScreenEvent.MouseButtonPressed`），
所以文本打不进、点击没反应；按键（Esc / V）能到是因为 `keyInternal` 走的 `keyPressed` 它们认。

### 改法（两条都做了）

1. **与真人同路**（新文件 `src/main/java/com/yumo233/aiscaffold/client/HumanPathInjector.java`）：
   复刻真人输入的派发链，起点从 GLFW 回调换成本类方法——
   - 字符：`ClientHooks.onScreenCharTypedPre` → `Screen#charTyped` → `.Post`
   - 点击：`InputEvent.MouseButton.Pre` → `ClientHooks.onScreenMouseClickedPre` → `Screen#mouseClicked`
     → `.Post`，抬起同理（`MouseButtonReleased` 那一路）
   原版 `KeyboardHandler#charTyped` / `MouseHandler#onPress` 都是 private，调不到，只能照抄派发顺序；
   坐标用 GUI 缩放后的界面坐标（`/api/input/*` 一直就是这个约定）。
2. **自动回落**：`InputInjector#tapInternal` / `#textInternal` 先走直接调对象那条路，
   点击返回 `false` / 文本一个字符都没吃时，自动落到这条路。返回体里的 `mode` 写清走的哪条
   （`hook` / `screen` / `screen-event` / `world`），`consumed`、`dispatched` 是读数。
   `ScreenEvent.CharacterTyped.Post` 没有「有没有被吃掉」的返回值（javap 确认），所以事件层只报派发数，
   真正进没进输入框看界面自己的读数（替身走 `/api/state` 的 `selfDrawn.typed`）。
3. **自定义注入回调注册口**（新文件 `src/main/java/com/yumo233/aiscaffold/client/InjectionHooks.java`）：
   `InjectionHooks.register(Handler)`，`Handler` 有 `text(String)` / `click(double,double,int)` 两个默认方法
   （返回 `false` = 不接管，脚手架继续走默认路径）。脚手架**优先**问它；本仓库不依赖任何自绘界面模组，只留接口。
   给 yumoai 那类模组用：注册后，`client.text` / `client.tap` 一进来就问它，能直接把文本塞进它自己的输入框。
4. 原版界面不受影响：直接调对象那条路返回 `true` 时根本不进事件层，`mode` 仍是 `screen`
   （Q6 的 ChatScreen 对照：`mode:"screen"`、`consumed:18`、`dispatched:0`）。

### Q6 的“自绘界面替身”是什么

`src/main/java/com/yumo233/aiscaffold/client/SelfDrawnTestScreen.java`：一个 `extends Screen` 的测试页，
**故意不重写** `charTyped` / `mouseClicked`——`Screen` 从 `ContainerEventHandler` 继承的默认实现对无子控件页面
返回 `false`，所以老的注入路径对它完全无效（等价于 AUI 面板：输入只在事件层）。它的输入只从
`ScreenEvent.CharacterTyped.Post` / `ScreenEvent.MouseButtonPressed.Post` 收，收到就记数并写日志。
`/api/state` 的 `screen.selfDrawn` 暴露 `{open,typed,clicks}` 三个读数，供门禁比对；
`/aiscaffoldclient aui` 打开它。它不是 AUI 本身，只是「输入只走事件层」这一特性的替身。

---

## 4. 门禁结果（两档并列）

Q1–Q7 全部按 Q7 要求在**默认档**（Sodium + FerriteCore + C2ME）和 **`-PnoPerfMods` 档**各跑一遍。
两档都是在最终代码上重跑的（Q1/Q2 在 `rm -rf src/generated/resources/.cache` 之后 clean build）。

| # | 默认档 | `-PnoPerfMods` 档 |
|---|---|---|
| Q1 构建 + jar 干净 | ✅ `BUILD SUCCESSFUL in 11s`；`build/libs/aiscaffold-1.0.0.jar` = **197,044 B**，sha256 `e994aad210f2287bda0ae4ea0ab0c961f42683e9407adf1d916366799e4ddffd`；`META-INF/jarjar/` 计数 **0**；`mods.toml` 仍是 `modId="aiscaffold"` / `version="1.0.0"`；jar 内 sodium/ferrite/c2me 条目 **0** | ✅ `BUILD SUCCESSFUL in 2s`；同尺寸同 sha256；两档 jar `cmp` 结果 **IDENTICAL**；jarjar 计数 **0**；性能模组条目 **0** |
| Q2 `runData` | ✅ `BUILD SUCCESSFUL in 17s`（headless 闸内） | ✅ `BUILD SUCCESSFUL in 13s` |
| Q3 三种写法传 name | ✅ 三个世界逐个建成，名对、存档目录对（见下表） | ✅ 同左 |
| Q4 无 name 落默认 | ✅ `{"ok":true,"world":"scaffold",…}`，不报错 | ✅ 同左 |
| Q5 连续开界面不崩 | ✅ 3/3 `executed:"client"`；不存在指令 → `unknown_command`；客户端全程存活 | ✅ 同左 |
| Q6 自绘界面输入 + 原版不回退 | ✅ 文本 `mode:"screen-event"`、`dispatched:10`、`selfDrawn.typed="aiscaffold"`；点击 `mode:"screen-event"`、`clicks=1`；ChatScreen 对照 `mode:"screen"`、`consumed:18` | ✅ 同左 |
| Q7 两档并列 | ✅ 本表两列即两档结果 | ✅ |

### Q3 / Q4 三个世界名（原文）

| 写法 | 请求体（原文） | 返回（原文，默认档 / `-PnoPerfMods` 档） |
|---|---|---|
| ① 显式 args | `{"name":"client.createWorld","args":{"name":"我的世界"}}` | `{"ok":true,"world":"我的世界","requested":"我的世界","gamemode":"creative","seed":-7013739403564608062,"worldType":"normal"}` / `…"seed":-947419472646773945…` |
| ② 平铺 | `{"function":"client.createWorld","name":"平铺测试"}` | `{"ok":true,"world":"平铺测试","requested":"平铺测试","gamemode":"creative","seed":-4951866779581380716,"worldType":"normal"}` / `…"seed":-1899650562149741872…` |
| ③ 裸写法 | `name client.createWorld {"name":"裸写法测试"}` | `{"ok":true,"world":"裸写法测试","requested":"裸写法测试","gamemode":"creative","seed":6032177636658493399,"worldType":"normal"}` / `…"seed":-1399743204104829307…` |
| Q4 反向 | `{"name":"client.createWorld","args":{"gamemode":"creative"}}` | `{"ok":true,"world":"scaffold","requested":"scaffold","gamemode":"creative","seed":-8510607833187287734,"worldType":"normal"}` / `…"seed":5773246685918023610…` |

`/api/state` 的 `world.name` 逐个对上；存档目录两档各自生成后都核对过：
`run/saves/我的世界`、`run/saves/平铺测试`、`run/saves/裸写法测试`、`run/saves/scaffold` 四个目录都在，
每个目录里都有 `level.dat`。三个世界名原文即：**我的世界**、**平铺测试**、**裸写法测试**。
（世界名的种子每次新建都不同，属正常。）

### Q5：`/api/clientcommand` 连开 3 次客户端界面

默认档：

```json
{"ok":true,"executed":"client","command":"aiscaffoldclient aui"}   57 ms
{"ok":true,"executed":"client","command":"aiscaffoldclient aui"}    3 ms
{"ok":true,"executed":"client","command":"aiscaffoldclient aui"}    6 ms
{"ok":false,"error":"unknown_command"}                             23 ms
```

`-PnoPerfMods` 档：

```json
{"ok":true,"executed":"client","command":"aiscaffoldclient aui"}   45 ms
{"ok":true,"executed":"client","command":"aiscaffoldclient aui"}   12 ms
{"ok":true,"executed":"client","command":"aiscaffoldclient aui"}   14 ms
{"ok":false,"error":"unknown_command"}                             10 ms
```

每次之后 `/api/state` 都是 `screen = com.yumo233.aiscaffold.client.SelfDrawnTestScreen`、`player = true`，
客户端没崩。`run/logs/latest.log` 里对应的三行（默认档）：

```
[0412月2026 11:36:38.972] [Render thread/INFO] [AI Scaffold/]: [AI Scaffold] 客户端指令执行成功：/aiscaffoldclient aui（自绘界面替身已打开）
[0412月2026 11:36:39.631] [Render thread/INFO] [AI Scaffold/]: [AI Scaffold] 客户端指令执行成功：/aiscaffoldclient aui（自绘界面替身已打开）
[0412月2026 11:36:40.282] [Render thread/INFO] [AI Scaffold/]: [AI Scaffold] 客户端指令执行成功：/aiscaffoldclient aui（自绘界面替身已打开）
```

`-PnoPerfMods` 档对应的三行：

```
[0412月2026 11:45:30.039] [Render thread/INFO] [AI Scaffold/]: [AI Scaffold] 客户端指令执行成功：/aiscaffoldclient aui（自绘界面替身已打开）
[0412月2026 11:45:30.696] [Render thread/INFO] [AI Scaffold/]: [AI Scaffold] 客户端指令执行成功：/aiscaffoldclient aui（自绘界面替身已打开）
[0412月2026 11:45:31.336] [Render thread/INFO] [AI Scaffold/]: [AI Scaffold] 客户端指令执行成功：/aiscaffoldclient aui（自绘界面替身已打开）
```

注意这三行都是 `[Render thread/INFO]`——指令确实在渲染线程上跑。改之前这条日志是流线程名，
并且 `latest.log` 里会出现「渲染系统被错误的线程调用」；两档复跑都没再出现该行。
打一条不存在的指令（`/aiscaffoldclient nope`）返回 `{"ok":false,"error":"unknown_command"}`，客户端仍活（随后还能正常截图、开界面）。

### Q6：自绘界面替身 + 原版对照

自绘界面替身（`screen = SelfDrawnTestScreen`，427×240，按钮矩形 x∈[113,313]、y∈[90,114]，中心 (213,102)）：

默认档：

```
POST /api/input/text {"text":"aiscaffold"}
 -> {"ok":true,"text":"aiscaffold","length":10,"openedChat":false,"mode":"screen-event","consumed":0,"dispatched":10}
 -> /api/state.screen.selfDrawn = {"open":true,"typed":"aiscaffold","clicks":0}
POST /api/input/tap {"x":213,"y":102}
 -> {"ok":true,"x":213,"y":102,"button":0,"mode":"screen-event","eventPress":false,"eventRelease":false}
 -> /api/state.screen.selfDrawn = {"open":true,"typed":"aiscaffold","clicks":1}
```

`-PnoPerfMods` 档：同样两段读数，`dispatched:10`、`typed:"aiscaffold"`、`clicks:1`、`mode:"screen-event"`。

`latest.log` 对应行（两档都有，各 10 条字符 + 1 条点击），样例：

```
[0412月2026 11:37:03.800] [Render thread/INFO] [AI Scaffold/]: [AI Scaffold] 自绘界面替身收到合成字符 'a'（事件层），当前文本：a
…
[0412月2026 11:37:04.274] [Render thread/INFO] [AI Scaffold/]: [AI Scaffold] 自绘界面替身收到合成点击 (213, 102)（事件层），按钮累计 1 次
```

截图：`docs/debug_shots/q6-selfdrawn.png`（界面标题「aiscaffold 自绘界面替身」，可见「已输入：aiscaffold」与「按钮点击次数：1」）。
这张是 `-PnoPerfMods` 档复跑时截的（两档只保留最后一次运行的那份）。

原版界面不回退（同一套参数、两档结果相同）：

```
POST /api/input/text {"text":"aiscaffold vanilla"}
 -> {"ok":true,"text":"aiscaffold vanilla","length":18,"openedChat":true,"mode":"screen","consumed":18,"dispatched":0}
 -> /api/state.screen = net.minecraft.client.gui.screens.ChatScreen
```

即：没有界面的场合仍按 T 打开聊天栏、18 个字符全部由直接调 `ChatScreen`（子控件的默认 `charTyped`）吃掉，
**没有**落到事件层；随后 ENTER 发聊天，`latest.log` 出现 `[CHAT] <Dev> aiscaffold vanilla`。截图 `docs/debug_shots/q6-vanilla-chat.png`。

### 回归（默认档 + `-PnoPerfMods` 档都跑了，结果一致）

| 项 | 读数 |
|---|---|
| G9 `/scaffold list` | `{"ok":true,"executed":"server","command":"scaffold list"}` |
| G10 `mc.getBlock {0,64,0}` | 默认档 `{"block":"minecraft:air","properties":{},"biome":"minecraft:ocean"}`；非性能档 `{"block":"minecraft:dirt","properties":{},"biome":"minecraft:plains"}`（世界不同，属正常） |
| G14 标题界面 tap | `client.tap {"x":213,"y":102}` → `mode:"screen"`，界面从 TitleScreen 变 `SelectWorldScreen` |
| G15 背包键 | `client.key KEYCODE_E` → `CreativeModeInventoryScreen`，再按 E 关闭 |
| G16 打字发聊天 | `client.text {"text":"aiscaffold vanilla"}` → `mode:"screen"`、`consumed:18`；ENTER 后 `[CHAT] <Dev> aiscaffold vanilla` |
| G25 服务端指令 | `/time set day` → `executed:"server"`，日志 `[CHAT] Set the time to 1000` |
| G26 客户端指令 | `/aiscaffoldclient ping` → `executed:"client"`，`/api/screen/state` 的 `clientPingCount` +1 |
| Q3 世界进出 | `/api/game/leave` → `{"ok":true,"left":true}` 回 TitleScreen；`/api/game/enter {"world":"scaffold"}` → `{"ok":true,"joined":true,"world":"scaffold"}` |

`latest.log` 里没有 ERROR / Exception，只有 6 条可选的 mixin `ClassNotFoundException` WARN（探测未安装的模组，属正常）。

---

## 5. 改了什么文件

| 文件 | 改动 |
|---|---|
| `src/main/java/com/yumo233/aiscaffold/http/JsonUtil.java` | +163/-… 新增键集合与 `isCallSyntaxKey`，重写 `readCallRequest`（裸写法 head/tail、显式子对象保留、`name` 不当函数名键时保留），注释与实现对齐 |
| `src/main/java/com/yumo233/aiscaffold/http/HttpApiServer.java` | +11/-… `handleCall` 删掉三行 `args.remove(...)`，query 合并时用 `isCallSyntaxKey` 过滤 |
| `src/main/java/com/yumo233/aiscaffold/client/ClientCommands.java` | +144/-… `run` 派回渲染线程 + 5 秒超时；`runOnClientThread` 分工 client/server/unknown；`serverCommandExists` 双表判定；新增只读客户端指令 `/aiscaffoldclient aui` |
| `src/main/java/com/yumo233/aiscaffold/client/InputInjector.java` | +116/-… `tapInternal` / `textInternal` 改成三条路：hook → 直接调对象 → 界面事件层，返回体加 `mode`/`consumed`/`dispatched`/`eventPress`/`eventRelease` |
| `src/main/java/com/yumo233/aiscaffold/client/ClientState.java` | +3 在 `screen` 里加 `selfDrawn` 读数（替身用） |
| `src/main/java/com/yumo233/aiscaffold/client/HumanPathInjector.java` | **新增** 「与真人同路」注入器（`press`/`release`/`character`/`typeText`，复刻原版 `MouseHandler`/`KeyboardHandler` 派发顺序） |
| `src/main/java/com/yumo233/aiscaffold/client/InjectionHooks.java` | **新增** 自定义注入回调注册口（`Handler.text/click`，`register/unregister/handler`） |
| `src/main/java/com/yumo233/aiscaffold/client/SelfDrawnTestScreen.java` | **新增** Q6 自绘界面替身（输入只走 `ScreenEvent`，`/api/state` 暴露读数） |
| `GATES.md` | 末尾追加「三通道修复（Q1–Q7，Item #55）」整节（缺陷来龙去脉 + 每条门禁 + 两档实测结果表） |
| `docs/reports/channel-fixes.md` | 本报告 |

没有改 `/api/` 路由集合（路径保持兼容）、没有改 `docs/adr/`、没有新增第三方依赖、没有往 jar 里塞 `META-INF/jarjar/`。
`run/config/aiscaffold-common.toml` 的端口临时改成 25606 用于测试，属 `run/`（已被 gitignore），不进提交。

---

## 6. 已知还没修的

1. **yumoai / AUI 的真实联调没做**。本仓库只提供接口（`InjectionHooks`）和「事件层回落」这条路；
   实际让 AUI 那类页面吃上合成输入，需要 yumoai 侧在客户端初始化时注册自己的 `Handler`（或在它的元素上挂
   `ScreenEvent` 监听）。Q6 验的是替身（`SelfDrawnTestScreen`），不是真 AUI 面板。
2. **超时路径只做了代码实现，没构造真实超时场景**。`CLIENT_THREAD_TIMEOUT_MILLIS = 5000` 的分支没有一条
   能稳定卡住渲染线程 5 秒的指令来实测；目前只能保证超时不会无限阻塞（`future.get(5000, MILLISECONDS)`）。
3. **`client.swipe` 没有走事件层回落**。Q6 只要求文本和点击，本次也只改了 `tap` / `text`；
   AUI 若需要拖拽/滑动，`swipeInternal` 仍然只直接调 `mouseClicked/mouseDragged/mouseReleased`，
   对只认事件层的界面可能仍然无效。
4. **`InjectionHooks` 只有一个槽位**。后注册的覆盖先注册的，两个模组同时想接管会互相顶掉；
   目前够用（脚手架只服务一个自绘界面模组），但不是多播。
5. **G9/G10 是通过 HTTP 的 `/api/clientcommand` 走的服务端指令路径**（`executed:"server"`），
   没有在人手敲 `/scaffold ...` 的聊天栏 UI 里逐字敲一遍；结果等价（都进服务端指令派发），但形式不同。
6. **按键（Esc / V）到 AUI 的路径没改也没测**。原来就能到，本次没碰 `keyInternal`，也没有拿替身验证按键事件层。
7. **性能档差异**：两档 jar 二进制一致，但默认档多加载 Sodium/FerriteCore/C2ME，客户端启动更慢、
   日志多几条可选 mixin 探测 WARN；不影响任何门禁读数。