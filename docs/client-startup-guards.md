# 无人值守客户端的启动护栏

所有开关都写在 `run/config/aiscaffold-common.toml` 的 `[client]` 段里，改完重启客户端生效。
本机自己开开发客户端时，前三个都可以关掉。

| 开关 | 默认 | 管什么 |
| --- | --- | --- |
| `gateGuard` | `true` | 启动时自检窗口坑位（mcgate `visual-1`），没坑位就不让进游戏 |
| `autoConfirmExperimentalWorld` | `true` | 自动按掉原版「实验性存档」确认框（"I know what I'm doing!"），并把 `confirmedExperimentalSettings` 写成 1 |
| `autoDismissBlockingScreens` | `true` | 自动按掉其他「一次性、会挡住启动」的原版界面（目前是首次启动的辅助功能引导） |
| `gateRoot` | `""` | mcgate 根目录；留空按 `-Dmcgate.root` → `MCGATE_ROOT` → `C:\Users\Administrator\.mc-dev-gate` → `%LOCALAPPDATA%\mc-dev-gate` 顺序探测 |

---

## 一、没坑位就起不来（`gateGuard`）

### 它挡的是什么

`mcgate` 是「同机只许一个开窗口的客户端」的闸门，`visual` 只有一个槽（`visual-1`）。
走 `mcadb launch` 的客户端会自己 `mcgate acquire`，天然满足；
但直接 `gradlew runClient` 完全不经过闸门，于是同机出现第二个客户端。这道护栏就是补这个洞：
**客户端 mod 自己在启动时读一次槽位文件，占不到就拒绝进游戏。**

### 判定怎么做的

启动阶段（`FMLClientSetupEvent`，在 `Minecraft` 构造里、任何界面出现之前）读
`<gateRoot>/visual-1/owner.txt`（就是 `bin/mcgate.ps1` 写的那个文件，没有新协议），然后：

| 情况 | 结果 |
| --- | --- |
| `owner.txt` 不存在 | 拒绝 |
| `owner.txt` 空 / 解析不出字段 | 拒绝 |
| `kind` 不是 `visual` | 拒绝（`headless` 槽不算窗口坑位） |
| `rundir` 和本客户端游戏目录（`FMLPaths.GAMEDIR`，NeoForge 里就是 `run/`）对不上 | 拒绝 |
| `deadline` 缺失或已过期 | 拒绝 |
| 以上都过 | 放行，打一条 INFO 说明持有者 |

路径比较是宽容的：大小写不敏感、`\` 与 `/` 等价、去首尾引号与空白、去结尾斜杠、盘符大写。
另外允许 `rundir` 与本目录**差一层**（`rundir` 是工作区根、本目录是 `<ws>/run`，或反过来），
日志里会写清匹配到的是 `exact` / `parent` / `child`。

### 拒绝时会看到什么

控制台里一段用 `====` 框起来的中文日志，`MARK aiscaffold.gate_guard.denied` 这行是锚点，
后面依次给：原因、本客户端目录、gate root 与 owner.txt 路径、槽位里现有的持有者信息、
**补救命令**、让位提示、逃生开关。然后客户端进程直接结束，不会进主菜单。

补救命令就是它打出来的那条，形如：

```
mcgate acquire --holder ai-client --kind visual --run-dir "<本客户端 run 目录>" --hold 30
```

占完再启动一次即可。**别**用 `mcgate release` 抢别人的槽，那是别人正在用的。

### 关掉它（本机开发客户端）

两种等价方式，任选其一：

- JVM 参数：`-Daiscaffold.gateGuard=off`（也认 `false` / `0` / `no`）
- 配置：`run/config/aiscaffold-common.toml` 里 `[client] gateGuard = false`

关掉时只打一条 WARN（写明是哪个开关关的），正常进游戏。

### 相关文件

- `src/main/java/com/yumo233/aiscaffold/client/GateGuard.java` —— 纯逻辑（路径规范化、判定、日志文案），不依赖 Minecraft
- `src/main/java/com/yumo233/aiscaffold/client/GateGuardEvents.java` —— `FMLClientSetupEvent` 里的那一次自检
- `src/test/java/com/yumo233/aiscaffold/client/GateGuardTest.java` —— 29 个纯函数用例

---

## 二、实验性存档确认框自动按（`autoConfirmExperimentalWorld`）

### 它挡的是什么

我们注册了 `worldbox:sandbox` 维度，存档 `level.dat` 里 `WasModded=1`、`confirmedExperimentalSettings=0`。
原版每次打开这种世界都弹一次「Worlds using Experimental Settings are not supported」，
无人值守的客户端就永远停在那个框上——它自己不点，脚本也不会点。

### 怎么做的

原版那个框上有三颗按钮，第二颗是 **"I know what I'm doing!"**（翻译键 `selectWorld.backupJoinSkipButton`），
按下去等于告诉原版「我知道风险，跳过备份直接进」。它的回调在 NeoForge 里还会把
`PrimaryLevelData` 的 `confirmedExperimentalWarning` 置真，`setTitle` 时写出
`confirmedExperimentalSettings=1`，所以**点一次以后就不再弹了**。

两个 mixin（都注入 `init` 的 TAIL）：

| 场景 | 目标类 | 按钮 |
| --- | --- | --- |
| 打开**已有**沙盘存档 | `net.minecraft.client.gui.screens.BackupConfirmScreen`（标题 `selectWorld.backupQuestion.experimental`） | `selectWorld.backupJoinSkipButton` |
| **新建**世界时启用实验性特性 | `net.minecraft.client.gui.screens.worldselection.ConfirmExperimentalFeaturesScreen`（标题 `selectWorld.experimental.title`） | `gui.proceed` |

> 注意包名：打开存档那个框在 `client.gui.screens` 下，**不在** `worldselection` 下；
> `ConfirmExperimentalFeaturesScreen` 只用于新建世界（`CreateWorldScreen` 里唯一一处 `new`）。

三条硬要求：**只点一次**（每个界面实例一个开关）、**在渲染线程**（`Minecraft.execute` 推迟一帧）、
**不抢焦点**（推迟后如果界面已经被换掉就直接放弃，不强行 `setScreen`）。

### 关掉它

`[client] autoConfirmExperimentalWorld = false`。关掉后框原样留着等人点，日志会写一条说明。

### 相关文件

- `src/main/java/com/yumo233/aiscaffold/client/AutoConfirm.java` —— 找按钮 + 推迟一帧按一次（含开关判断与日志）
- `src/main/java/com/yumo233/aiscaffold/mixin/BackupConfirmScreenMixin.java`
- `src/main/java/com/yumo233/aiscaffold/mixin/ConfirmExperimentalFeaturesScreenMixin.java`

真机效果（确认框被自动按掉、直接落在世界里）：

![自动确认后进世界](screenshots/c6-experimental-world.png)

---

## 三、首次启动的辅助功能引导（`autoDismissBlockingScreens`）

### 它挡的是什么

`Minecraft#buildInitialScreens` 里有一句 `if (this.options.onboardAccessibility) {...}`：
只要 `options.txt` 里 `onboardAccessibility` 为 true 或整个键缺失，客户端启动时先弹

```
Welcome to Minecraft!
Would you like to enable the Narrator or visit the Accessibility Settings?
[Narrator: OFF] [Accessibility Settings...] [Language...] [Continue]
```

它是 `net.minecraft.client.gui.screens.AccessibilityOnboardingScreen`，排在主菜单**之前**，
不点 Continue 就一直挡着——无人值守的客户端等于死在门口。

### 怎么做的

mixin 注入这个界面 `init` 的 TAIL，标题对上 `accessibility.onboarding.screen.title` 后按一次
`gui.continue`。那个按钮的回调是 `onClose()` → `close(true, ...)` →
`options.onboardingAccessibilityFinished()`，它把 `onboardAccessibility` 置 false 并写进
`options.txt`，然后才进主菜单。**所以自动按一次 = 人手点一次，第二次启动不再出现。**

选 mixin 而不是「在别处 `mc.execute` 定期扫界面」的原因：只有这个界面活着时才动手，
不会在别的界面上误按；`init` 的 TAIL 时按钮一定已经建好；再配合每实例一个 `@Unique` 开关，
窗口缩放导致 `init` 重跑也不会重复按。

### 双保险：`mcadb launch` 会直接写好选项

`bin/mcadb.cmd` 在启动客户端前（步骤 4.5）会检查 `<run>/options.txt`：

- 文件不存在 → 新建，只写 `onboardAccessibility:false`
- 有文件但没这个键 → 追加一行 `onboardAccessibility:false`
- 有键但不是 `false` → 改写成 `false`

这样即使 Java 侧开关被关掉（或者 mod 没加载），走 mcadb 起的客户端也不会卡在引导界面。
写文件用 **UTF-8 无 BOM**（原版按 UTF-8 读 `options.txt`，带 BOM 会把第一个键名弄坏）。

### 关掉它

`[client] autoDismissBlockingScreens = false`。关掉后引导界面原样留着等人点，日志写一条说明。

### 相关文件

- `src/main/java/com/yumo233/aiscaffold/mixin/AccessibilityOnboardingScreenMixin.java`
- `src/main/java/com/yumo233/aiscaffold/client/AutoConfirm.java`（与「实验性存档」共用按键逻辑）
- `bin/mcadb.cmd`（步骤 4.5：`options.txt` 兜底）

---

## 四、一次性拦截界面清单（1.21.1 客户端）

反编译源码 `net/minecraft/client/gui/screens/` 里过了一遍「只在首次或有条件出现一次、不处理就一直挡着」的界面：

| 界面 | 什么时候出现 | 我们怎么办 |
| --- | --- | --- |
| `AccessibilityOnboardingScreen` | `options.txt` 没有 `onboardAccessibility:false`，启动时挡在主菜单前 | **自动按 Continue**（`autoDismissBlockingScreens`）+ mcadb 直接写选项 |
| `BackupConfirmScreen`（标题 `selectWorld.backupQuestion.experimental`） | 打开含实验性维度的存档 | **自动按 "I know what I'm doing!"**（`autoConfirmExperimentalWorld`） |
| `ConfirmExperimentalFeaturesScreen` | 新建世界时勾了实验性特性 | **自动按 Proceed**（同一个开关） |
| `DatapackLoadFailureScreen`（`datapackFailure.title`） | 打开的世界数据包加载失败，只能「安全模式」或「返回」 | **故意不自动**：安全模式会用原版数据包加载世界，可能和存档原意不一致，留给人判断 |
| `SafetyScreen`（`multiplayerWarning.header`） | 首次点「多人游戏」 | **不自动**（是需要用户同意的安全提示）；要走多人就在 `options.txt` 里写 `skipMultiplayerWarning:true` |
| `NoticeWithLinkScreen`（`symlink_warning.*`） | 存档/资源包是符号链接 | **不自动**：按钮只有「浏览器打开 / 复制链接 / 返回」，没有「继续」语义 |
| `RecoverWorldDataScreen` | 存档数据损坏，要选恢复方式 | **不自动**：选错会丢数据 |
| `OutOfMemoryScreen` / `ErrorScreen` | 致命错误 | 不适用（这时客户端已经要死了） |
| `DemoIntroScreen` / `WinScreen` / `CreditsAndAttributionScreen` | 试玩提示、通关、制作人员 | 不在启动路径上，不处理 |
| NeoForge 的模组加载失败界面 | 模组崩了 | 不适用（那时本 mod 自己可能都没加载） |

原则：只自动按「点一下就等于人手点一次、点完状态是确定的」那种界面；
涉及数据取舍（数据包失败、存档恢复）或用户同意（多人提示）的一律留给人。

---

## 排查速查

| 症状 | 先看哪里 |
| --- | --- |
| 客户端启动就退出，控制台有 `MARK aiscaffold.gate_guard.denied` | 日志里那条补救命令，`mcgate status` 看 `visual-1` 是谁占着 |
| 想确认护栏是放行了还是没跑 | 搜日志里的 `窗口坑位放行`；没这条就是被逃生开关关掉了（会有一条 WARN） |
| 打开沙盘世界还停在确认框 | 搜 `MARK aiscaffold.auto_confirm`：没有就是配置关了或标题没对上；有但没有「自动按下」就是按钮没找到 |
| 同样的世界第二次打开还弹 | 看 `level.dat` 里 `confirmedExperimentalSettings` 是不是 1 |
| 明明有非原版维度的存档，却**根本不弹**确认框 | 十有八九是那个维度解码失败被 lenient codec 丢了（日志搜 `Failed to decode` / `Unknown registry key`）。维度数回落成原版 3 个 → `WorldDimensions.bake()` 判 `stable` → 不弹。要么把对应的 mod 装上，要么把该维度的 `type`/`generator` 换成原版可解码的形式、**只保留非原版 key**（改 `level.dat` 里的 `Data.WorldGenSettings.dimensions`，gzip NBT） |
