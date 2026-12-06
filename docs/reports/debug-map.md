> 同一份报告，yumoai 与 mc-ai-scaffold 各存一份（硬链接）；改一边必须同步另一边，验收跑 diff 确认。

# 调试地图交付报告（yumoai / mc-ai-scaffold）

日期：2026-12-04。分支：`YuMo/debug-map`（两个仓库各一份）。

## 1. 这次交了什么

| 仓库 | 新增 |
|---|---|
| `D:\app\yumoai` | `docs/debug_md/INDEX.md`、`docs/debug_md/yumoai_debug.md` |
| `D:\app\mc-ai-scaffold` | `docs/debug_md/INDEX.md`、`docs/debug_md/aiscaffold_debug.md`、`.gitignore` 加 `docs/debug_shots/` |
| `D:\app\小游戏mod` | `docs/debug_md/INDEX.md` 里「AI 对话小窗」「yumoai 核心模组」两行状态改为指向新文档（只改这两行） |

两份文档都按 `D:\app\小游戏mod\docs\debug_md\` 的组织方式写，五条清洗原则逐条遵守：只留流程级、模块隔离、入口最短路径、不写死像素坐标、只写结论（锚点用「元素 id + 文本」，坐标不落文档）。

## 2. 采样环境（可复现）

| 项 | 值 |
|---|---|
| 客户端 | 小游戏mod 的 worktree（分支 `YuMo/Debug-maps`）跑 `./gradlew runClient`，集成服、单人 |
| 端口 | 25603（配置写死在 worktree 的 `run/config/aiscaffold-common.toml`；没碰 25599 / 25602 / 25604 / 25605） |
| 实例 id | `Dev`（玩家名 `Dev`） |
| 世界 | `dbg-1`（先前采样）、`scaffold-3` / `scaffold-4`（建世界时产生的默认名，见 §4.1） |
| 窗口 | 854×480 像素，GUI 缩放 2 → 界面坐标空间 427×240 |
| 语言 | 中文（`zh_cn`） |
| 引擎 | 本次没有自己起推理引擎：采样时 11434 已被另一个游戏实例的 `llama-server` 占着，`GET /health` 返回 `{"status":"ok"}`；本机再起会撞提交内存上限（早前实测过一次 OOM 崩溃） |
| 机器闸 | 起客户端前取了 `mcgate` 的 visual 槽位，采样结束已 release，客户端用 `CloseMainWindow` 正常关窗（实例注册表已清空） |
| 截图 | 全部落在 worktree 的 `docs/debug_shots/`（已 gitignore，不入库） |

## 3. 每份文档覆盖到哪一步

### 3.1 `yumoai_debug.md`

实测到位的：

- 对话面板：世界里按 `V` 打开（`client.key` 注入成功，`screen` 变成面板），Esc 关闭；面板的元素 id（`#ya-log` / `#ya-status` / `#ya-input` / `#ya-send` / `#ya-close`）与画面文本逐条对上（截图 `12-chatpanel.png`）。
- 设置页：从标题界面的模组列表进（搜 `Yumo` → 选中 → Config）渲染正常；状态行显示「未启动」、端口 `11435`、模型芯片 `Qwen3.5-4B-Q4_K_M.gguf`、HUD 分组可读（截图 `09-config.png`）。
- 指令输出（聊天栏原文，截图 `11-yumoai-cmds.png`）：
  - `[Yumo AI] HUD 已隐藏。`（`yumoai hud off`）
  - `[Yumo AI] HUD 已打开。`（`yumoai hud on`）
  - `[Yumo AI] models 目录里没有"nope"。现有：Qwen3.5-4B-Q4_K_M.gguf`
  - `[Yumo AI] 引擎：未启动（端口 -1）｜模型：Qwen3.5-4B-Q4_K_M.gguf｜对话 0 轮｜HUD 开`
- 引擎侧：日志路径、日志时间戳语义（进程启动后经过的秒数、空闲不追加）、`model loaded` + `listening on` 两行判据、`/health` 探活、端口从配置值往上找空位（实测 11435）。
- HUD 画不出来的根因定位（HUD 是「画在世界里」的页面，模组从不创建世界窗口 → 普通界面渲染会跳过它）。
- 设置页「立即启动」小窗口被裁、设置页不铺底导致上一帧残影。

没验的（文档里已列进「缺口」）：

- 干净端口上跑整轮对话（发一句 → 流式回复 → 气泡渲染）。
- 换端口/换模型后「立即启动」的重启流程。
- 英文界面下的文本。

### 3.2 `aiscaffold_debug.md`

实测验过的：`devices`、`status`、`functions`、`ui`、`shot`、`control`（三态切换与 `human_control` 拒绝）、`call mc.getBlock`、`command /time set day`（含 Git Bash 斜杠改写踩坑与 `//` 绕法）、`client.tap` / `client.key` / `client.text` / `enterWorld` / `createWorld` / `leaveWorld`、`/api/health`、`/api/instances`、`/api/state` 原始 JSON。

没验的（文档里已列进「缺口」）：调度接口 `/api/schedules` 系列、专服侧行为、`client.swipe` 在界面里的效果、带 token 的鉴权、多实例并发。

## 4. 采样中发现的问题（都是通道这一侧的，不是文档笔误）

### 4.1 `/api/call` 会把名为 `name` 的参数丢掉

调用外层用 `name` 表示「调哪个函数」，服务端在处理请求时会主动把参数里的 `name` 删掉。后果：`client.createWorld` 的 `name` 参数永远传不进去，`requested` 恒为 `scaffold`，新建的世界只能叫 `scaffold`、`scaffold-2`…（实测两次：`name=dbg-1` 与 `{"name":"dbg-1"}`，返回都是 `requested: "scaffold"`）。这是通道的接口缺陷，不是使用者的问题；要修得改服务端（本次按边界没有动源码）。

### 4.2 客户端指令在非渲染线程执行，开界面的指令会把客户端打崩

`/api/clientcommand` 的客户端指令跑在后台线程池里。只要这条指令最终会切界面（例如「打开设置页」），就会抛「渲染系统被错误的线程调用」，界面初始化跑不完，下一帧叙述回调拿到空对象 → 客户端崩溃。本次复现两次，崩溃报告为 `run/crash-reports/crash-2026-12-04_10.01.19-client.txt` 与 `crash-2026-12-04_10.05.12-client.txt`，都是 `Screen.shouldRunNarration` 上的空指针，`Screen` 名是设置页。只往聊天栏打字的客户端指令不受影响。同样按边界没动源码。

### 4.3 自绘界面在自动化下基本不可操作

`client.tap` 在有界面时直接调界面对象的点击方法，`client.text` 走字符输入回调 —— 自绘（页面渲染）界面的按钮和输入框都不在那两条路上，点了没反应、字也打不进去。按键反而是通的（有界面走界面对象的按键回调）。这条同时写进了两份文档，因为它决定了「页面渲染的界面只能靠真人操作或真键盘鼠标」这个受控边界。

### 4.4 范本里可能有偏差的一条（按约定只报告，没有改范本）

`小游戏mod/docs/debug_md/common_debug.md` §1.2 写「接管按钮**不在截图里**（它画在截图之后）」。本次采样用同一套截图接口，在**设置这类界面**的截图里能清楚看到顶部那条「AI 操作中 · 点击接管」，而同期的**世界内**截图里没有。也就是说「不在截图里」至少不是普遍成立，更像是与「当时有没有界面」有关，机制未查清。建议有空时复核这一条，我没动范本。

另外，小游戏mod `INDEX.md` 里「AI 脚手架模组（mc-ai-scaffold）」那一行还写着「未建」—— 这次已经建在 `D:\app\mc-ai-scaffold\docs\debug_md\`，但按「唯一允许动两行」的边界我没改它，留给主人决定。

## 5. 遗留

- 两份文档里的「缺口」小节就是待办清单。
- 4.1 / 4.2 两条是通道缺陷，需要单独开单修（本次只写进文档与报告）。
- 采样用的 worktree（`C:\Users\Administrator\orca\workspaces\小游戏mod\Debug-maps`）里的临时日志与证据截图没有入库；证据截图保留在原地，`docs/debug_shots/` 已在三个仓库里都 gitignore。

## 6. 分支与推送

- `D:\app\yumoai`：分支 `YuMo/debug-map`，已推送到 `origin`（`https://github.com/YuMo-233/yumoai.git`）。
- `D:\app\mc-ai-scaffold`：分支 `YuMo/debug-map`，已推送到 `origin`（`https://github.com/YuMo-233/mc-ai-scaffold.git`）。
- `D:\app\小游戏mod`：那个仓库没有配远程，推不了；两行状态改动提交在 worktree 的分支 `YuMo/Debug-maps` 上（与主仓共用同一个 `.git`）。
