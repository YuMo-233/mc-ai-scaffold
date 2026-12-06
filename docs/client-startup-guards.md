# 无人值守客户端的两道启动护栏

两个开关都写在 `run/config/aiscaffold-common.toml` 的 `[client]` 段里，改完重启客户端生效。
本机自己开开发客户端时，两个都可以关掉。

| 开关 | 默认 | 管什么 |
| --- | --- | --- |
| `gateGuard` | `true` | 启动时自检窗口坑位（mcgate `visual-1`），没坑位就不让进游戏 |
| `autoConfirmExperimentalWorld` | `true` | 自动按掉原版「实验性存档」确认框（"I know what I'm doing!"），并把 `confirmedExperimentalSettings` 写成 1 |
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

---

## 排查速查

| 症状 | 先看哪里 |
| --- | --- |
| 客户端启动就退出，控制台有 `MARK aiscaffold.gate_guard.denied` | 日志里那条补救命令，`mcgate status` 看 `visual-1` 是谁占着 |
| 想确认护栏是放行了还是没跑 | 搜日志里的 `窗口坑位放行`；没这条就是被逃生开关关掉了（会有一条 WARN） |
| 打开沙盘世界还停在确认框 | 搜 `MARK aiscaffold.auto_confirm`：没有就是配置关了或标题没对上；有但没有「自动按下」就是按钮没找到 |
| 同样的世界第二次打开还弹 | 看 `level.dat` 里 `confirmedExperimentalSettings` 是不是 1 |
