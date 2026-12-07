# 鼠标所有权与第一人称回归：门禁报告

- 分支：`YuMo/mouse-ownership`
- 工作区：`C:/Users/Administrator/orca/workspaces/mc-ai-scaffold/catfish`
- 日期：2026-12-07
- 客户端端口：`25703`
- 实现提交：`254c9da 鼠标所有权模型`
- MO-OSCUR 修复提交：`c9165bd 修正AI光标模式`
- MO-FOCUS 修复提交：`d276395 焦点归还光标`
- MO-FOCUS 启动实测补强：`abde1e6 后台焦点实测判据`
- P0 启动崩溃修复：`1b086ba 修启动崩溃`（删除假 `@Shadow window`，加反射护栏）

## 结论

核心实现、完整云构建、无头单测、云自检和文档已完成。首轮 CI 只有一处测试期望写错，已在
`f6fe92d` 修正；第二轮 CI `build` 与 `windows-selftest` 全绿，59 条单测全过。协调者新增
MO-OSCUR 后，代码审查确认旧实现有一个真缺陷：AI 态在世界内仍把 vanilla 的
`GLFW_CURSOR_DISABLED` 原样下发，这个模式会隐藏并捕获系统光标；仅跳过
`glfwSetCursorPos` 不足以保证系统光标自由。修复提交 `c9165bd` 把 AI 态 cursor mode
一律压成 `GLFW_CURSOR_NORMAL`（HUMAN 原样透传），并新增单测
`MouseFocusRulesTest.aiNeverCapturesSystemCursor`。

协调者随后补报 MO-FOCUS：主人后台启动客户端时系统鼠标被持续抓取，要切一次前台→后台
才解除。根因在 vanilla 链路：`Window.onFocus` 只调
`Minecraft.setWindowActive(boolean)`，而这个方法只写一个 boolean，既不释放已抓取的
指针，也不改 cursor mode；后台窗口可以一直持有 `GLFW_CURSOR_DISABLED`。修复提交
`d276395` 把光标模式判据改成「窗口聚焦 + HUMAN + 在世界里 + 无 Screen」唯一放行捕获，
其余全部 NORMAL，并在 `Minecraft.setWindowActive` TAIL 接上焦点同步：失焦立刻释放
指针并强制 NORMAL（不摆系统光标），重新聚焦时按当前状态重新决定。

随后复核启动链路又补了一刀（`abde1e6`）：vanilla 的 `Minecraft` 构造函数一开始
无条件 `setWindowActive(true)`，后台首次启动时内部标志可能还没来得及收到 GLFW 的
失焦回调，所以不能拿 `Minecraft.isWindowActive()` 当判据。`InputConstantsMixin`
现在直接 `GLFW.glfwGetWindowAttrib(window, GLFW_FOCUSED)` 问操作系统；同时兜住
`MouseHandler.grabMouse()` 先写 `mouseGrabbed=true`、后台 DISABLED 又被拦成 NORMAL
的陈旧字段，第一次点回窗口时会先复位再按 vanilla 抓回。

随后又修了一处 P0 启动崩溃（`1b086ba`）：`MouseHandlerMixin` 里多了
`@Shadow @Final private Window window`，而目标类 `net.minecraft.client.MouseHandler`
根本没有 `window` 字段（上一版 `356946d` 是用 `Minecraft.getWindow()` 拿的），
编译期不报错，客户端初始化 mixin 时直接 `InvalidMixinException` 崩。修复删掉假影子
字段，所有窗口句柄改走 `this.minecraft.getWindow()`；新增 `MixinShadowIntegrityTest`
用反射把每个 `@Shadow` 字段/方法与目标类真实成员对一遍，以后影子不存在的成员本地就红。

主人又给出一条现场观察：主世界第一人称正常，进 worldbox 3D 视角就被强控。只读排查
`D:/app/小游戏mod` 后确认 worldbox 没有绕过 vanilla 单点的直接 GLFW 写（见 MO-GRAB-1
节的调用点清单），它全部走 `MouseHandler.grabMouse()/releaseMouse()` →
`InputConstants.grabOrReleaseMouse`，这条已被 `InputConstantsMixin` 拦住。但任何第三方
mod 都可以绕开 vanilla 直调 LWJGL，所以按「在写入系统的唯一出口再校一次」补了
`GlfwCursorBoundaryMixin`（提交 `37578fe`）：`org.lwjgl.glfw.GLFW` 的
`glfwSetInputMode(window, GLFW_CURSOR, value)` 与 `glfwSetCursorPos` 两个静态方法是
光标真正落到操作系统的最后出口，AI 态下捕获请求一律改写成 NORMAL 下发（不是 cancel，
否则已捕获的错误模式放不掉）、位置写入直接 cancel；人类聚焦时原样透传，正常游玩零变化。

真机门禁 MO4 ~ MO8、MO-FP、MO-OSCUR、MO-FOCUS-1、MO-FOCUS-2、MO-GRAB-1 本轮 **未跑**：
上一窗口可用内存只有 2.35GB，低于协调者定的 2.6GB 启动门槛；MO-FOCUS/MO-GRAB-1 窗口
尚未派发。下面逐条写清已跑命令、实际读数和未跑原因，没有把未跑项写成通过。

## 环境与准备

```text
free RAM before baseline launch: 3.77 GB（先 ./gradlew --stop 释放守护进程）
mcgate: visual-1 holder=mouse-ownership, hold=40min
基线 jar: D:/app/mc-ai-scaffold/build/libs/aiscaffold-1.0.0.jar
         236282 bytes, 2026-12-07 12:17（主检出 356946d，鼠标相关文件等同 origin/main 旧版）
修复 jar: build/libs/aiscaffold-1.0.0.jar
         239573 bytes
运行目录: run/config/aiscaffold-common.toml -> port = 25703
         run/mods/aiscaffold-1.0.0.jar
启动命令: "D:/app/mc-ai-scaffold/bin/mcadb.cmd" launch \
          --project "C:/Users/Administrator/orca/workspaces/mc-ai-scaffold/catfish" \
          --port 25703 --hold 40 --timeout 1800
```

人工输入全部用 OS 级接口：PowerShell `System.Windows.Forms.Cursor.Position` 与
`user32.ShowWindow/SetForegroundWindow`；没有用 `/api/input/*` 冒充人类。

## 旧 jar 基线探针（修复前）

目的：在改代码前确认「AI 第一人称下真人鼠标仍进入游戏」和「最小化恢复」两条路径。

建世界：

```text
POST /api/call {"name":"client.createWorld","args":{"gamemode":"creative"}}
-> {"ok":true,"world":"scaffold","gamemode":"creative","seed":3418560849148441290}
```

进 AI 后初始读数：

```text
GET /api/control
-> {"ok":true,"state":"ai","forceNoPause":true,"injected":false,...}
GET /api/state
-> screen.mouseGrabbed=false, screen.mouseX=213.5, screen.mouseY=120.0
   player.yaw=0.0, player.pitch=0.0
OS Cursor.Position = 768,432
窗口矩形 = 419,210,1117,632，中心 768,421
```

OS 移动鼠标后的读数：

```text
Cursor.Position 700,300 -> 900,250
屏幕字段（screen.mouseX,mouseY）: 296.0,6.5 -> 171.0,37.5
player.yaw=0.0, player.pitch=0.0 不变
screen.mouseGrabbed=false
```

结论：旧实现在 AI 非注入期确实让真人移动改写了 `MouseHandler` 的游戏内坐标字段
（296,6.5 -> 171,37.5），与主人报的「很多操作没拦截住」一致。该次探针中
`mouseGrabbed=false`，所以视角没有跟着转。

最小化/恢复：

```text
beforeMin  cursor=900,250 yaw=0.0 pitch=0.0 grabbed=false mouse=296.0,6.5
minimized  cursor=900,250 yaw=0.0 pitch=0.0 grabbed=false mouse=296.0,6.5
restored   cursor=900,250 yaw=0.0 pitch=0.0 grabbed=false mouse=296.0,6.5
```

结论：这一次 `ShowWindow(6 -> 9)` 探针没有复现「恢复后真人能转视角」；系统光标也没有
被拉中心。不能据此否认主人报的症状，只能说明该复现脚本与主人实际触发路径不完全一致。
代码侧根因仍明确存在：旧 `AiControl.onClientTick` 每 tick 对 grabbed 状态执行
`releaseMouse()`，旧 `MouseHandlerMixin` 在抓放后主动摆系统光标，且 `onMove` 没有 AI
入口断流。修复版将用 MO-FP 在真机上直接验证用户路径。

## 门禁

以下完整保留原 `GATES.md` 的 MO 段；main 已把 `GATES.md` 改为本机文件并移出 git，
因此 MO1 ~ MO10 与 MO-FP 的定义和判定标准保存在本报告，不把该文件加回仓库。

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
  - CHECK: 查 `CONTEXT.md`、`docs/adr/0001-mouse-ownership.md`、本报告「门禁」一节、README 鼠标段与实际读数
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

- [ ] MO-OSCUR: AI 态点进世界窗口，系统光标不得被捕获、视角不得转
  - CHECK: AI 态且游戏内没有打开任何 Screen 时，真人用 OS 级点击把鼠标点进游戏窗口；随后用 `Cursor.Position` 在窗口内移动并采样 `/api/state` 的 yaw/pitch、`/api/input/cursor`、`/api/control`，再用 OS 级点击顶部接管胶囊
  - EXPECT: 系统光标保持自由可见，不被游戏捕获或锁定在窗口内；移动鼠标时 yaw/pitch 完全不变；顶部接管按钮仍可点并切到 human；`GLFW_CURSOR_DISABLED` 不得出现在 AI 态任何路径
  - CWD: .

- [ ] MO-FOCUS-1: 后台启动客户端不抢系统鼠标
  - CHECK: 在另一个应用持有焦点的状态下启动 MC 客户端并让世界加载完成；全程主人在别的窗口里用 OS 级移动/点击，记录每步 `Cursor.Position`、`/api/health` 时间线与截屏（只落盘）
  - EXPECT: 系统光标全程不消失、不被锁进 MC 窗口、不被拽到 MC 窗口中心；别的应用里移动/点击不受影响；游戏后台不动（无 AI 指令时）
  - CWD: .

- [ ] MO-FOCUS-2: 失焦立刻释放，聚焦按状态重判
  - CHECK: 前台世界内先让 vanilla 抓到光标（HUMAN 无界面），确认 `Cursor.Position` 被锁；用键盘 Alt+Tab 切走（不点别的窗口按钮），立刻采样 `Cursor.Position` 与 GLFW cursor mode；再 Alt+Tab 切回，观察 HUMAN 是否按 vanilla 重新抓取、AI 态是否保持 NORMAL
  - EXPECT: 切走瞬间系统光标恢复自由、可见；窗口后台期间 mode 保持 NORMAL；切回 HUMAN 世界无界面时才允许重新抓取，AI 态/界面中永远 NORMAL
  - CWD: .

## 门禁实际读数

### MO1 构建与产物：**PASS**

本地命令（按「单测只上 CI」的规矩加 `-x test`）：

```text
./gradlew build -x test --console=plain
-> BUILD SUCCESSFUL in 6s（c9165bd 修正 AI 光标模式后）
本地 jar: build/libs/aiscaffold-1.0.0.jar = 239727 bytes

unzip -l build/libs/aiscaffold-1.0.0.jar \
  | grep -E 'MouseHandlerMixin|InputConstantsMixin|MouseFocusRules|aiscaffold.mixins.json'
-> com/yumo233/aiscaffold/client/MouseFocusRules.class       2907 bytes
-> com/yumo233/aiscaffold/mixin/InputConstantsMixin.class    1518 bytes
-> com/yumo233/aiscaffold/mixin/MouseHandlerMixin.class      3739 bytes
-> aiscaffold.mixins.json                                     464 bytes
```

CI 完整构建（含测试）的实际读数：

```text
run 47782041716（254c9da 鼠标模型初版）
Unit tests -> BUILD SUCCESSFUL in 23s
Datagen    -> BUILD SUCCESSFUL in 11s
Build jar  -> BUILD SUCCESSFUL in 962ms
jar_bytes  = 239661
class_count = 91

run 47826040132（c9165bd 光标模式修复）
Unit tests / Datagen / Build jar -> 三步 conclusion 均为 success
下载 aiscaffold-jar 产物实测：
jar_bytes   = 239815
class_count = 91

run 47837229932（d276395 焦点修复）
Unit tests / Datagen / Build jar -> 三步 conclusion 均为 success
（build 51s、windows-selftest 103s）

run 47838280690（8323ac5 焦点门禁记录）
Unit tests / Datagen / Build jar -> 三步 conclusion 均为 success
（build 56s、windows-selftest 101s）
下载 aiscaffold-jar 产物实测：
jar_bytes   = 243126
class_count = 93（新增 WindowFocusSync、MinecraftFocusMixin 两个类）

run 47842227135（abde1e6 后台焦点实测补强，当时代码）
Unit tests / Datagen / Build jar -> 三步 conclusion 均为 success
（build 45s、windows-selftest 88s）
下载 aiscaffold-jar 产物实测：
jar_bytes   = 243364
class_count = 93
CI 日志 `> .* PASSED` 计数 = 63

run 47850609130（1b086ba P0 启动崩溃修复，当前代码）
Unit tests / Datagen / Build jar -> 三步 conclusion 均为 success
（build 48s、windows-selftest 97s）
下载 aiscaffold-jar 产物实测：
jar_bytes   = 243392
class_count = 93
CI 日志 `> .* PASSED` 计数 = 66（新增 MixinShadowIntegrityTest 3 条）
```

jar 内 `aiscaffold.mixins.json` 的 `client` 数组（`8323ac5` CI 产物实测）：

```json
["MouseHandlerMixin","InputConstantsMixin","MinecraftFocusMixin","AbstractContainerScreenMixin",
 "GuiGraphicsTooltipMixin","BackupConfirmScreenMixin",
 "ConfirmExperimentalFeaturesScreenMixin","AccessibilityOnboardingScreenMixin"]
```

### MO2 PR 云检查：**PASS**

```text
gh pr checks 12 --watch --interval 20
run 47782041716（代码与首轮修复后）
build             pass 56s
windows-selftest  pass 1m35s

run 47782957493（报告更新提交 90f3e57 后）
build             pass 51s
windows-selftest  pass 1m35s

run 47826040132（c9165bd 光标模式修复后）
build             pass 59s
windows-selftest  pass 1m47s

run 47826051468（9dda95f 报告记录后）
build             pass 51s
windows-selftest  pass 1m35s

run 47837229932（d276395 焦点修复后）
build             pass 51s
windows-selftest  pass 1m43s

run 47838280690（8323ac5 焦点门禁记录后）
build             pass 56s
windows-selftest  pass 1m41s

run 47842227135（abde1e6 后台焦点实测补强后，当时代码）
build             pass 45s
windows-selftest  pass 1m28s

run 47850609130（1b086ba P0 启动崩溃修复后，当前代码）
build             pass 48s
windows-selftest  pass 1m37s
```

### MO3 无头单测：**PASS（CI）**

- 首轮 run `47781573884`：59 条完成、1 条失败，失败用例
  `MouseFocusRulesTest.handlesNonFiniteAndZeroSizedWindow`，断言错误为
  `array contents differ at index [1], expected: <0.0> but was: <240.0>`。
  这是测试期望写错：窗口宽为 0 时 x 归零，但高度仍有效，y 应保留 240；
  产品逻辑无需改。修复提交 `f6fe92d 修正零尺寸断言`。
- 第二轮 run `47782041716`：CI 日志里 `> .* PASSED` 共 **59** 条，全部通过；
  其中 `MouseFocusRulesTest` 15 条全过。
- 光标模式修复 run `47826040132`：`Unit tests` 步骤 `conclusion=success`；新增
  `MouseFocusRulesTest.aiNeverCapturesSystemCursor` 在该步骤编译并执行，覆盖 AI 的
  `GLFW_CURSOR_DISABLED`/`GLFW_CURSOR_NORMAL` 请求都压成 NORMAL、HUMAN 原样透传。
- 焦点修复 run `47838280690`：CI 日志 `> .* PASSED` 计数 **63** 条全过；
  `MouseFocusRulesTest` 19 条（新增 `onlyFocusedHumanInWorldWithoutScreenMayCapture`、
  `cursorModeFollowsFocusAndOwnership`、`regrabOnlyHumanInWorldWithoutScreen`，
  覆盖「唯一放行捕获组合」、按焦点/所有权重判模式、聚焦重抓仅限 HUMAN 世界无界面）。
- 后台实测补强 run `47842227135`（当前代码 `abde1e6`）：CI 日志 `> .* PASSED`
  计数同为 **63** 条全过；`regrabOnlyHumanInWorldWithoutScreen` 增补后台陈旧字段
  （`mouseGrabbed=true` 但系统 NORMAL 必须重抓、字段与系统都已 DISABLED 不重复抓）。
- P0 启动崩溃修复 run `47850609130`（当前代码 `1b086ba`）：CI 日志
  `> .* PASSED` 计数 **66** 条全过；新增 `MixinShadowIntegrityTest` 3 条：
  - `everyShadowMemberExistsInTargetClass`：反射比对每个 `@Shadow` 字段/方法与
    目标类 `getDeclaredField/getDeclaredMethod`，`@Shadow @Final` 还核对目标 final；
    临时把假 `window` 影子加回去实测该用例红，报
    `AssertionFailedError: MouseHandlerMixin 的 @Shadow 字段 window 在 net.minecraft.client.MouseHandler 里不存在（真机会 InvalidMixinException 崩）`；
  - `uniqueMembersAreNotShadowed`：`@Unique` 成员不能同时标 `@Shadow`；
  - `mixinClassesMatchRegistry`：mixin 类名单与 `aiscaffold.mixins.json` 双向零差集。

测试覆盖：

- `shouldCutHumanMouse` 的 ai/injecting 四种组合；
- `shouldSyncLogicalCursor` 与 `syncedPosition` 的覆盖、回退、越界、NaN/Infinity、单边/双边零尺寸窗口；
- `shouldBlockSystemCursorMove` 的 AI/HUMAN 两态；
- `nativeToGui`、`takeoverHitTest`、按钮矩形与 `TakeoverOverlay` 常量一致性；
- 整数 `clampToWindow`。

### MO4 真机人类断流：**未跑（等槽）**

计划命令：AI 态第一人称世界内，用 PowerShell 移动/点击/滚轮 20 秒；每 2 秒读
`GET /api/input/cursor`、`GET /api/state`，并在界面和背包内截图到 `docs/screenshots/`。
期望读数：逻辑 x/y 不随人类变，yaw/pitch 不变，截图无 hover/tooltip，OS 点接管胶囊可切 human。

### MO5 指令连打：**未跑（等槽）**

计划：连续 10 条 `/api/clientcommand`（含开关聊天屏、背包），每条后读
`/api/input/cursor` 并用 PowerShell 采样 `Cursor.Position`。期望逻辑坐标不跳中心、
OS 位置 10 条全程不变。

### MO6 最小化：**未跑（等槽）**

计划：`ShowWindow(hwnd,6)` 最小化，期间 AI 打指令、开关界面，`ShowWindow(hwnd,9)` 恢复；
前后采样 OS 光标与 `/api/state`。期望 OS 位置不变，恢复后状态正常。

### MO7 AI 悬停：**未跑（等槽）**

计划：AI 注入 move 到按钮和背包槽位，读 `/api/screen/ui` 新增的 `hover` 字段并截图。
期望目标控件/槽位 `hover=true`。

### MO8 接管还原：**未跑（等槽）**

计划：OS 点击顶部胶囊，随后 OS 移动、点击、悬停、世界内转视角、敲键盘。期望
`/api/control` 变 `human`，全部人类交互恢复，AI 注入返回 `human_control`。

### MO9 文档：**PASS**

- 新建 `CONTEXT.md`：含 AI 态、HUMAN 态、逻辑光标、人类断流、系统光标零触碰、接管按钮、
  前台/后台、失焦释放八个术语。
- 新建 `docs/adr/0001-mouse-ownership.md`：记录旧方案失败原因、所有权决策、四个备选方案与代价。
- 原 `GATES.md` 的 MO1 ~ MO10 与 MO-FP 段已完整迁入本报告「门禁」一节；按 main 的规则不再把 `GATES.md` 纳入 git。
- `README.md` 鼠标段改为所有权语义，并修正 `/api/input/move` 的坐标说明为窗口屏幕像素。
- 本报告：`docs/REPORT-mouse-ownership.md`。

### MO10 收工清场：**本任务客户端已清；当前全局槽由后续任务占用**

协调者更新槽位调度后立即执行：

```text
"D:/app/mc-ai-scaffold/bin/mcadb.cmd" stop \
  --project "C:/Users/Administrator/orca/workspaces/mc-ai-scaffold/catfish"
-> {"ok":true,"stopped":35632}

powershell -NoProfile -File "D:/app/mc-ai-scaffold/bin/mcgate.ps1" status
-> [visual-1] free
-> mc clients running: 0
-> mc test JVMs running: 0
```

这证明本任务没有留下第二个客户端。16:45 最终复查时，后续队列已经启动别的客户端：

```text
[visual-1] BUSY holder=visual-spike-nodp pid=1904 remaining=6719s idle=19s client=not-recorded
mc clients running: 1
ram free=1.1GB
```

该 holder 不属于本任务；按协调者新规矩没有停止、回收或触碰它。因此「本任务清场」成立，
但此刻全局 `visual-1 free / clients 0` 不成立，原因是后续任务正常占用。Git 工作区在
报告提交前仅有本报告改动，临时探针与日志摘录已删除。

### MO-FP 第一人称 AI 态：**未跑（可用内存低于门槛，窗口不足）**

CHECK：第一人称世界内保持 AI 态，记录 `/api/state` 的 yaw/pitch 与 `Cursor.Position`；
OS 级把鼠标从窗口中心移到四角再移回，持续 5 秒。

EXPECT：yaw/pitch 完全不变，OS 光标停在人为摆放的位置不被拉中心，逻辑 x/y 不动而
`physicalX/physicalY` 跟随人类。

实际读数：无。20:48 可用内存 2.35GB，低于协调者定的 2.6GB 启动门槛；窗口到 20:58
只剩约 8 分钟，不够启动加测试。按要求没有 acquire、没有起客户端。

### MO-OSCUR AI 态点进窗口：**未跑（可用内存低于门槛，窗口不足）；代码缺陷已修**

CHECK：AI 态且游戏内没有打开任何 Screen 时，真人用 OS 级点击把鼠标点进游戏窗口；
随后用 `Cursor.Position` 在窗口内移动并采样 `/api/state` 的 yaw/pitch、
`/api/input/cursor`、`/api/control`，再用 OS 级点击顶部接管胶囊。

EXPECT：系统光标保持自由可见，不被游戏捕获或锁定在窗口内；移动鼠标时 yaw/pitch
完全不变；顶部接管按钮仍可点并切到 human；`GLFW_CURSOR_DISABLED` 不得出现在 AI 态
任何路径。

实际读数：**未跑**，没有真机结论。但代码审查发现并修复了一个会直接违反 EXPECT 的真缺陷：

- 缺陷：`InputConstantsMixin` 原来在 AI 态仍执行
  `GLFW.glfwSetInputMode(window, GLFW_CURSOR, cursorValue)`。vanilla 世界内
  `MouseHandler.grabMouse()` 传入的 `cursorValue` 是 `212995`（`GLFW_CURSOR_DISABLED`，
  0x34003）。这个模式本身就会隐藏并捕获系统光标，所以「跳过 `glfwSetCursorPos`」
  只能防住拽中心，防不住鼠标被游戏锁进窗口。
- 修法：新增 `MouseFocusRules.cursorModeForAi(boolean ai, int requestedMode)`，
  AI 态无论 vanilla 请求 NORMAL 还是 DISABLED 都返回
  `GLFW_CURSOR_NORMAL`（0x34001），HUMAN 态原样透传。
  `InputConstantsMixin` 改为下发该模式，系统光标位置仍然零触碰。
- 提交：`c9165bd 修正AI光标模式`。
- 单测：`MouseFocusRulesTest.aiNeverCapturesSystemCursor`，断言 AI 请求
  `0x34003`/`0x34001` 都得到 `0x34001`，HUMAN 请求保持原值。
- 本地构建：`./gradlew build -x test` -> `BUILD SUCCESSFUL in 6s`；
  jar 更新为 239727 bytes，已同步 `run/mods/aiscaffold-1.0.0.jar`。
- 云单测与云构建：见下文 MO2/MO3 的 `d276395`/`8323ac5` 轮结果。

### MO-FOCUS-1 后台启动不抢鼠标：**未跑（窗口未派发）；代码缺陷已修**

CHECK：在另一个应用持有焦点的状态下启动 MC 客户端并让世界加载完成；全程主人在别的
窗口里用 OS 级移动/点击，记录每步 `Cursor.Position`、`/api/health` 时间线与截屏。

EXPECT：系统光标全程不消失、不被锁进 MC 窗口、不被拽到 MC 窗口中心；别的应用里
移动/点击不受影响。

实际读数：**未跑**，没有真机结论。主人报的症状对应旧版本链路，代码审查确认根因：

- vanilla 证据（`~/.gradle/caches/neoformruntime/` 源码 jar 抽取）：
  - `com/mojang/blaze3d/platform/Window.java:271` 的 `onFocus(long, boolean)` 只调
    `this.eventHandler.setWindowActive(hasFocus)`；
  - `net/minecraft/client/Minecraft.java:2713` 的 `setWindowActive(boolean)` 只写
    `this.windowActive = focused`，不释放指针、不改 cursor mode；
  - `net/minecraft/client/MouseHandler.java:387` 的 `releaseMouse()` 没有焦点判断，
    `grabMouse()`（`:369`）只有在 `isWindowActive()` 为 true 时才动作——所以后台
    拿着 `GLFW_CURSOR_DISABLED` 的状态没有任何 vanilla 路径会主动清掉。
- 修法（提交 `d276395`）：
  - `MouseFocusRules` 新增 `mayCaptureSystemCursor(ai, focused, inWorld, noScreen)`、
    `cursorModeForState(...)`、`shouldRegrabOnFocusGained(...)`：唯一放行捕获的组合是
    「窗口聚焦 + HUMAN + 在世界里 + 无 Screen」，其余一律 `GLFW_CURSOR_NORMAL`；
  - `InputConstantsMixin` 改按 `cursorModeForState` 重决定模式：AI 或失焦路径零触碰
    系统光标并压成 NORMAL；只有聚焦人类的正常流转保留 vanilla 摆位；
  - 新增 `MinecraftFocusMixin`（mixins json 已注册）在
    `Minecraft.setWindowActive(Z)V` TAIL 接 `WindowFocusSync`；
  - 新增 `WindowFocusSync`：失焦时若指针被抓立刻 `releaseMouse()` 并强制 NORMAL
    （release 内部的 `grabOrReleaseMouse` 因失焦被拦，不会把系统光标拽回中心）；
    重新聚焦只有 HUMAN 世界无界面才按 vanilla `grabMouse()` 抓回。
- 启动实测补强（提交 `abde1e6`）：
  - 新证据：`net/minecraft/client/Minecraft.java:474` 构造函数无条件
    `this.setWindowActive(true)`，所以内部标志在后台首次启动时可能是陈旧 true；
  - `InputConstantsMixin` 的焦点判据改成
    `GLFW.glfwGetWindowAttrib(window, GLFW.GLFW_FOCUSED) == GLFW.GLFW_TRUE`，
    不再依赖 `Minecraft.isWindowActive()`；
  - `shouldRegrabOnFocusGained` 增加 `mouseGrabbed`/`actualMode` 两参，
    `WindowFocusSync` 聚焦时用 `GLFW.glfwGetInputMode` 读真实模式：字段说抓着、
    系统其实 NORMAL 时先 `releaseMouse()` 复位，再按 vanilla `grabMouse()` 抓回。

### MO-FOCUS-2 失焦即放：**未跑（窗口未派发）；行为由焦点同步实现**

CHECK：前台世界内先让 vanilla 抓到光标（HUMAN 无界面），确认 `Cursor.Position` 被锁；
用键盘 Alt+Tab 切走，立刻采样 `Cursor.Position`；再切回观察 HUMAN 是否按 vanilla
重新抓取、AI 态是否保持 NORMAL。

EXPECT：切走瞬间系统光标恢复自由、可见；窗口后台期间 mode 保持 NORMAL；切回 HUMAN
世界无界面时才允许重新抓取，AI 态/界面中永远 NORMAL。

实际读数：**未跑**。行为入口就是上面 `MinecraftFocusMixin`/`WindowFocusSync` 的
失焦/聚焦同步。

### MO-GRAB-1 AI 态 3D 视角强控：**未跑（窗口未派发）；worldbox 排查完成，GLFW 出口兜底已实现**

背景（主人现场观察原话大意）：主世界第一人称鼠标正常，进了世界盒子的 3D 视角
就容易被强控。

CHECK：AI 态进 worldbox 沙盘（俯瞰段与近景段都试），系统光标必须可见、自由、
不被锁进窗口；OS 级移动鼠标时画面/视角不得被拽；退出沙盘回主世界同样正常。

EXPECT：无论 worldbox 每帧调 `grabMouse()`（近景段 `grabMouseForNear`）还是
`releaseMouse()`（俯瞰段），AI 态下系统光标 mode 恒为 `GLFW_CURSOR_NORMAL`；
`glfwSetCursorPos` 在 AI 态全路径为 no-op。

**worldbox 侧调用点排查（只读 `D:/app/小游戏mod`，未改动它）**：

| 调用点 | 代码 | 走哪条路 | 是否被我们拦住 |
| --- | --- | --- | --- |
| 俯瞰段放开鼠标 | `SandboxCameraController.releaseMouseForOverview`（:318-324）→ `MouseHandler.releaseMouse()` | `MouseHandler.releaseMouse` → `InputConstants.grabOrReleaseMouse`（RELEASE） | 是，`InputConstantsMixin` |
| 近景段抓回鼠标 | `SandboxCameraController.grabMouseForNear`（:327-338）→ `MouseHandler.grabMouse()`，每帧（`RenderFrameEvent.Pre`，:74-94） | `MouseHandler.grabMouse` → `InputConstants.grabOrReleaseMouse`（GRAB=DISABLED） | 是，`InputConstantsMixin` 压成 NORMAL |
| 离开沙盘抓回 | `SandboxCameraController.leaveSandbox`（:341-367）→ `MouseHandler.grabMouse()` | 同上 | 是 |
| 俯瞰段不抓原版请求 | `worldbox` 自己的 `mixin/MouseHandlerMixin.skipGrabInOverview`（HEAD cancel `grabMouse`） | cancel 后不触达 `InputConstants` | 不需要 |
| 过渡期断视角 | `worldbox` `MouseHandlerMixin.blockLookDuringFade`（HEAD cancel `onMove`） | 与我们的 `onMove` 断流并存，均为 HEAD cancel | 不需要 |
| 读光标位置/状态 | `PlacementInput`/`PlacementOverlay`/`SandboxInputHandler`/`ViewCommands` 读 `xpos()/ypos()/isMouseGrabbed()` | 只读，不写系统光标 | 不涉及 |

全仓 grep（`glfwSetInputMode|GLFW_CURSOR|grabOrReleaseMouse|grabMouse|releaseMouse|mouseGrabbed|glfwSetCursorPos|MouseHandler`）：worldbox **没有**任何直接调
`org.lwjgl.glfw.GLFW.glfwSetInputMode` / `glfwSetCursorPos` / 改
`MouseHandler.mouseGrabbed` 的点；也没有聚焦守卫之外的隐藏路径。

结论：现版本 3D 视角的「强控」与第一人称同根——旧 aiscaffold 每 tick 抓放指针并摆
系统光标；worldbox 近景段**每帧**调 `grabMouse()`，让旧实现的摆光标在 3D 视角下
高频复现，主人因此感觉「进 3D 视角就被强控」。新模型下这条路已被
`InputConstantsMixin` 按 `cursorModeForState` 压住；为防任何第三方 mod 绕开 vanilla
单点直调 LWJGL，另在唯一系统出口补兜底（见下）。

**兜底实现（提交 `37578fe`）**：新增 `mixin/GlfwCursorBoundaryMixin.java`，
`@Mixin(value = org.lwjgl.glfw.GLFW.class, remap = false)`：

- `glfwSetInputMode(JII)V` HEAD：`mode == GLFW_CURSOR` 且 value 非 NORMAL 时，按
  `MouseFocusRules.cursorModeAtGlfwBoundary(ai, focused, value)` 重判——AI 态或窗口
  失焦一律改写成 `GLFW_CURSOR_NORMAL` 下发（改写重发而非 cancel：cancel 会让已捕获
  的错误模式一直留着）；人类 + 聚焦原样透传，正常游玩零变化。焦点用
  `glfwGetWindowAttrib(window, GLFW_FOCUSED)` 问操作系统，不信陈旧字段（与
  `abde1e6` 同理由）。重发时 value 已是 NORMAL，不会再进拦截，无递归。
- `glfwSetCursorPos(JDD)V` HEAD：`shouldBlockSystemCursorMove(ai)` 为真（AI 态）
  直接 cancel，任何 mod 都拽不动系统光标。
- `MouseFocusRules` 新增 `cursorModeAtGlfwBoundary`；`MouseFocusRulesTest` 增
  `glfwBoundarySuppressesCaptureForAi`、`glfwBoundaryKeepsHumanPlayAndCoversUnfocused`
  2 条；`MixinShadowIntegrityTest` 的 `MIXIN_CLASSES` 登记新 mixin（无 `@Shadow`）；
  `aiscaffold.mixins.json` client 数组同步注册（现 9 个 mixin 类，jar 内与注册表
  双向零差集）。

实际读数：**真机未跑**（窗口未派发），以下为本地验证：

- `./gradlew build --console=plain` -> `BUILD SUCCESSFUL`，全仓单测 **68** 条 0 失败
  （66 + 新 2）；
- jar **244597 bytes**、**94** 个 class、**9** 个 mixin 类（含新
  `GlfwCursorBoundaryMixin.class`），已同步 `run/mods/aiscaffold-1.0.0.jar`；
- 注入目标签名核对：对依赖里的 `lwjgl-glfw-3.3.3.jar` 跑
  `javap org.lwjgl.glfw.GLFW`，实测
  `public static void glfwSetInputMode(long,int,int)`、
  `public static void glfwSetCursorPos(long,double,double)`、
  `public static int glfwGetWindowAttrib(long,int)` 均存在，与新 mixin 的
  `glfwSetInputMode(JII)V` / `glfwSetCursorPos(JDD)V` 注入签名一致；
- CI run `47857404445`（`a6b0883` 报告提交，代码为 `37578fe`）：`build` success
  （45s）、`windows-selftest` success（1m22s）。

- 本地验证（新规矩允许本地跑单测）：
  - `./gradlew build --console=plain` -> `BUILD SUCCESSFUL in 30s`（含单测）；
  - 全仓单测 **63** 条全过；其中 `MouseFocusRulesTest` **19** 条、0 失败
    （新增 `onlyFocusedHumanInWorldWithoutScreenMayCapture`、
    `cursorModeFollowsFocusAndOwnership`、`regrabOnlyHumanInWorldWithoutScreen`）；
  - jar `build/libs/aiscaffold-1.0.0.jar` 更新为 **243039 bytes**，已同步
    `run/mods/aiscaffold-1.0.0.jar`；
  - 新类产物：`client/WindowFocusSync.class` 3365 bytes、
    `mixin/MinecraftFocusMixin.class` 1139 bytes、
    `client/MouseFocusRules.class` 3518 bytes、
    `mixin/InputConstantsMixin.class` 2068 bytes。
  - `abde1e6` 启动实测补强后再次 `./gradlew build --console=plain` ->
    `BUILD SUCCESSFUL in 16s`；63 条单测仍全过；jar 更新为 **243277 bytes** 并同步
    `run/mods/aiscaffold-1.0.0.jar`。
- 全仓排查（`glfwSetInputMode|grabOrReleaseMouse|grabMouse\(|releaseMouse\(`）：
  - 光标模式写入只剩 `InputConstantsMixin` 与 `WindowFocusSync` 两处，均走
    `MouseFocusRules` 判定；
  - `AiControl.java:178/:189` 的 `releaseMouse/grabMouse` 是状态切换的正常入口，
    走 vanilla `MouseHandler` 并被 InputConstants 闸门重决定；
  - `MouseHandlerMixin.java:99` 的 `GLFW.glfwSetCursorPos` 只属于 HUMAN 调试移动，
    AI 态由 `shouldBlockSystemCursorMove` 拦住；`InputConstants.updateRawMouseInput`
    的 `glfwSetInputMode` 是 RAW_MOUSE_MOTION，不是 `GLFW_CURSOR`，不属于捕获链路。

## 本轮窗口记录与后续

- 19:43 与 20:09 两次 `mcadb.cmd launch --port 25703` 都在 HTTP 就绪前中断，
  600 秒超时退出；最后一次自己的日志停在 `20:13:32` 的 mod discovery，
  没有产生 `/api/health`。期间未抢槽、未杀别人的进程、未使用 `--no-gate`。
- 20:35 协调者协调出 20:35 ~ 20:58 的独占窗口；20:48 实测可用内存 2.35GB，
  低于 2.6GB 门槛，按指示没有硬起。槽保持 free，客户端 0，本任务没有占用。
- 20:52 推送 `c9165bd` 到 `origin/YuMo/mouse-ownership`，工作区已清掉临时
  gate 配置与 vanilla 源码抽取目录，`git status --short` 为空。
- 20:58 窗口到点，槽按协调者安排交给画面图标线；本任务保持 ready，等下一个
  按完整一轮计算的窗口。
- 22:02 ~ 22:28 推送 `d276395`/`8323ac5`/`b7ce4f5`/`abde1e6`，焦点修复、报告与
  CI 读数均已上分支；MO-FOCUS-1/MO-FOCUS-2 真机仍未跑，等窗口派发。
- 23:09 修完协调者报的 P0 启动崩溃并推送 `1b086ba`（删除 `MouseHandlerMixin`
  的假 `@Shadow window`，加 `MixinShadowIntegrityTest` 反射护栏），CI run
  `47850609130` build 48s/selftest 97s 全绿；本地 jar 243305 bytes、CI jar
  243392 bytes，jar 内 8 个 mixin 类与 `aiscaffold.mixins.json` 双向零差集。
  真机门禁仍未跑，等窗口。
- 23:5x 排查主人「worldbox 3D 视角被强控」观察（只读 `D:/app/小游戏mod`）并推
  `37578fe`（GLFW 出口兜底）与 `355c06f`（回收误提交的 `logs/` 运行日志）；
  本地 68 单测全过，jar 244597 bytes。MO-GRAB-1 真机未跑，等窗口。

下一次窗口需要按顺序补：

1. 启动修复 jar 前先把焦点放在别的应用，后台启动客户端并全程采样 OS 光标，
   跑 MO-FOCUS-1；随后建/进世界，进 AI，第一人称；
2. 用 Alt+Tab 跑 MO-FOCUS-2，再跑 MO-OSCUR 与 MO-FP（主人补报的回归和点进窗口的
   捕获问题），接着进 worldbox 沙盘跑 MO-GRAB-1（俯瞰/近景两段都要过），最后跑
   MO4 ~ MO8；
3. 每条门禁保留命令输出、OS 光标采样、逻辑光标读数；截图只落盘不读回；
4. 收工 stop，确认 `visual-1 free`、`mc clients running: 0`；
5. 更新本报告的门禁勾选、实际读数与 PR 说明。

## 证据文件

- `docs/screenshots/`：本轮未产生（未启动修复版客户端）。
- OS 光标采样与 JSON 读数：见本文各段，均为当次命令实际输出。
- 构建产物：`build/libs/aiscaffold-1.0.0.jar`（239727 bytes，`c9165bd`）。
