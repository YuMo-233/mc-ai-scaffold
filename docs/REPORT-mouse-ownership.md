# 鼠标所有权与第一人称回归：门禁报告

- 分支：`YuMo/mouse-ownership`
- 工作区：`C:/Users/Administrator/orca/workspaces/mc-ai-scaffold/catfish`
- 日期：2026-12-07
- 客户端端口：`25703`
- 实现提交：`254c9da 鼠标所有权模型`

## 结论

核心实现、完整云构建、无头单测、云自检和文档已完成。首轮 CI 只有一处测试期望写错，已在
`f6fe92d` 修正；第二轮 CI `build` 与 `windows-selftest` 全绿，59 条单测全过。真机门禁
MO4 ~ MO8 与新增第一人称门禁 **未跑（等槽）**：按协调者的槽位调度，当前这一组只做了
旧 jar 基线探针，随后立即停客户端放槽；修复版客户端不再自行启动，等下一次窗口。下面
逐条写清已跑命令、实际读数和未跑原因，没有把未跑项写成通过。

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

## 逐门禁

### MO1 构建与产物：**PASS**

本地命令（按「单测只上 CI」的规矩加 `-x test`）：

```text
./gradlew build -x test --console=plain
-> BUILD SUCCESSFUL in 1s（配置缓存复用，5 actionable tasks）
本地 jar: build/libs/aiscaffold-1.0.0.jar = 239573 bytes

unzip -l build/libs/aiscaffold-1.0.0.jar \
  | grep -E 'MouseHandlerMixin|InputConstantsMixin|aiscaffold.mixins.json'
-> com/yumo233/aiscaffold/mixin/InputConstantsMixin.class   1453 bytes
-> com/yumo233/aiscaffold/mixin/MouseHandlerMixin.class     3739 bytes
-> aiscaffold.mixins.json                                    464 bytes
```

CI 完整构建（含测试）的实际读数：

```text
run 47782041716
Unit tests -> BUILD SUCCESSFUL in 23s
Datagen    -> BUILD SUCCESSFUL in 11s
Build jar  -> BUILD SUCCESSFUL in 962ms
jar_bytes  = 239661
class_count = 91
```

jar 内 `aiscaffold.mixins.json` 的 `client` 数组：

```json
["MouseHandlerMixin","InputConstantsMixin","AbstractContainerScreenMixin",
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
```

### MO3 无头单测：**PASS（CI）**

- 首轮 run `47781573884`：59 条完成、1 条失败，失败用例
  `MouseFocusRulesTest.handlesNonFiniteAndZeroSizedWindow`，断言错误为
  `array contents differ at index [1], expected: <0.0> but was: <240.0>`。
  这是测试期望写错：窗口宽为 0 时 x 归零，但高度仍有效，y 应保留 240；
  产品逻辑无需改。修复提交 `f6fe92d 修正零尺寸断言`。
- 第二轮 run `47782041716`：CI 日志里 `> .* PASSED` 共 **59** 条，全部通过；
  其中 `MouseFocusRulesTest` 15 条全过。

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

- 新建 `CONTEXT.md`：只含 AI 态、HUMAN 态、逻辑光标、人类断流、系统光标零触碰、接管按钮六个术语。
- 新建 `docs/adr/0001-mouse-ownership.md`：记录旧方案失败原因、所有权决策、四个备选方案与代价。
- `GATES.md` 末尾新增「鼠标所有权（MO1 ~ MO10）」段，未改既有门禁段。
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

### MO-FP 第一人称 AI 态：**未跑（等槽）**

计划：第一人称世界内保持 AI 态，记录 `/api/state` 的 yaw/pitch 与 `Cursor.Position`；
OS 级把鼠标从窗口中心移到四角再移回，持续 5 秒。期望 yaw/pitch 完全不变，OS 光标停在
人为摆放的位置不被拉中心，逻辑 x/y 不动而 `physicalX/physicalY` 跟随人类。

## 未跑原因与后续

协调者 16:06 通知：槽位调度改为拍完即放，未跑门禁不要硬凑，写「未跑（等槽）」；槽空后
先给扩容线 15 分钟、画面图标 10 分钟，本任务排第三，等通知再起。因此修复版客户端一次
都没有启动，MO4 ~ MO8、MO-FP 均无真机读数，MO2/MO3 等 PR 与 CI。

下一次窗口需要按顺序补：

1. 启动修复 jar，建/进世界，进 AI，第一人称；
2. MO-FP 先验主人补报的回归，再跑 MO4 ~ MO8；
3. 每条门禁保留命令输出、OS 光标采样、逻辑光标读数；截图只落盘不读回；
4. 收工 stop，确认 `visual-1 free`、`mc clients running: 0`；
5. 更新本报告、GATES 勾选与 PR 说明。

## 证据文件

- `docs/screenshots/`：本轮未产生（未启动修复版客户端）。
- OS 光标采样与 JSON 读数：见本文各段，均为当次命令实际输出。
- 构建产物：`build/libs/aiscaffold-1.0.0.jar`（239573 bytes）。
