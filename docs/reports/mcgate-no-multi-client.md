# 一次只留一个客户端：mcgate + mcadb 堵漏报告

- 分支：`YuMo/mcgate-no-multi-client` → `main`
- PR：https://github.com/YuMo-233/mc-ai-scaffold/pull/5（工作树本地分支是 `YuMo-233/no-multi-client`，推的是同一个 commit）
- 工作树分支（同一份 commit）：`YuMo-233/no-multi-client`
- 改动文件：`bin/mcgate.ps1`、`bin/mcadb.cmd`、`bin/mcgate-selftest.ps1`、`README.md`、`GATES.md`、`docs/reports/mcgate-no-multi-client.md`
- 日期：2026-12-06
- 全程没有启动 Minecraft 客户端，没有对真实门根 `C:\Users\Administrator\.mc-dev-gate` 跑 `acquire`/`release`/`attach`/`status`（`status` 会触发回收），也没有碰机器上正在跑的客户端进程。

## 一、结论摘要

四条漏点全部堵上，并且都做了「验证时真的把客户端杀掉」的实测：

| 漏点 | 原来的样子 | 现在 |
| --- | --- | --- |
| 回收槽不杀客户端 | `Clear-Expired` 只删 `owner.txt`，客户端活着，下个人看到 `[visual-1] free` 又起一个 | idle / deadline 回收**先杀客户端再放槽**，杀不掉则留槽并报错 |
| `--no-gate` 只警告 | 工人等不到槽就直接 `--no-gate` 起客户端，启动记录 `gate:false` | `--no-gate` 必须带 `--gate-holder`，且 `mcgate verify` 真的持有槽才放行 |
| 槽里记错 PID | `pid=` 是 PowerShell 的 PID，门不知道客户端还在不在 | 新增 `clientpid=`，`attach` 写真实客户端 PID，`status` 显示 `client=<pid> (alive|dead|not-recorded)` |
| `mc clients running` 数字误导 | `Main` 或 `fml.modFolders` 都算客户端，经常显示 3、4 | 拆成两行：客户端只数 `net.minecraft.client.main.Main`，测试 JVM 单列 `mc test JVMs running: M` |

另外 `mcadb launch` 现在**默认拒绝第二个客户端**（退出码 6），`mcgate release` 拒绝在客户端还活着时释放槽，`acquire --kind visual` 强制要 `--run-dir`（否则 idle 回收无从判断客户端在哪）。

## 二、改了什么

### 1. `bin/mcgate.ps1`

- **槽记录**：`owner.txt` 新增 `clientpid=` 与 `idlecheck=` 两行；`Read-Owner` 增加 `clientpid`（默认空串）。`renew`、`attach` 一律用 `Write-Owner` 回写，保留全部已知字段与未知字段，不会整行重写丢字段。
- **新动作 `attach`**：`mcgate attach --holder <名字> [--client-pid <pid>] [--kind visual]`。不给 `--client-pid` 时按槽的 `rundir` 在 `java.exe`/`javaw.exe` 里找命令行同时含 `net.minecraft.client.main.Main` 和 `--gameDir <rundir>` 的进程（路径 `\`/`/` 归一化 + 大小写不敏感 `-ieq`）。成功打印 `ATTACHED slot=<槽> holder=<名字> client=<pid>`。
- **新动作 `verify`**：`mcgate verify --holder <名字> [--kind visual]`，持有打印 `OK slot=<槽> holder=<名字>` 退出 0，否则 `NO slot=<kind> holder=<名字>` 退出 1，**只读**。
- **`status`**：槽行追加 `client=<pid> (alive|dead|not-recorded)`；结尾两行 `mc clients running: N` 与 `mc test JVMs running: M`。
- **回收前先处理客户端**（`Clear-Expired`）：找到客户端后无 `--no-kill` 则 `Stop-Process -Force`，最多等 10 秒；全死才打印 `KILLED slot=<槽> holder=<holder> client=<pids>` 并删槽；杀不掉打印 `ERROR slot=<槽> client <pid> still alive; slot kept` 且**保留槽**。有 `--no-kill` 打印 `KEPT slot=<槽> holder=<holder> client=<pids> still alive; not reclaimed (--no-kill)`，留槽留进程。**idle 与 deadline 两条路都走这套**。
- **`release` 拒绝活客户端**：活客户端存在且无 `--force` → 退出 1 `ERROR: holder <名字> still has a live client pid <pid>; run 'mcadb stop' first, or pass --force`，槽保留；有 `--force` → 只删槽不杀，打印 `WARNING: released slot ... while client <pid> is still running`，退出 0。
- **`acquire --kind visual` 强制 `--run-dir`**：没有 `--run-dir` 且没有 `--no-idle-check` → 退出 1 `ERROR: visual slots require --run-dir <worktree>/run (idle reclaim would be impossible); pass --no-idle-check to override`。带 `--no-idle-check` 允许建槽，打印 `WARNING: slot created without idle reclaim (--no-idle-check)`，并在 `owner.txt` 写 `idlecheck=0`。
- **顺手修掉一个真 bug**：原来 `if ($left -lt 0)` 把「deadline 已过期」当成「没有 deadline」，直接删槽、不杀客户端——这正是今天 20:08 那次「槽被回收但客户端没死」的同源问题。现在用 `Get-Deadline` 显式区分「无 deadline」和「deadline 已过期」。

### 2. `bin/mcadb.cmd`

- **唯一性检查**：`launch` 在幂等检查之后、拿槽之前，扫描全部 `java.exe`/`javaw.exe` 中命令行含 `net.minecraft.client.main.Main` 的进程；本项目之外还存在活客户端 → 打印 `ERROR: another Minecraft client is already running (pid <pid>, gameDir <...>); use 'mcadb devices' / ask its owner to stop it, or pass --force`，**退出码 6，不拿槽、不起客户端**。`--force` 跳过（帮助里写「危险：绕过唯一客户端保护和 --no-gate 校验」）。本项目自己的客户端由幂等检查先处理，不会把自己算进去。
- **`--no-gate` 必须先证明自己真持槽**：缺 `--gate-holder` → 退出 1 `ERROR: --no-gate requires --gate-holder <holder> (the slot you already hold); or pass --force`；给了 `--gate-holder` 就调 `mcgate verify --holder <名字> --kind visual`，非 0 → 退出 **6** `ERROR: --no-gate refused: holder <名字> does not own the visual slot ...`；找不到 `mcgate` 时 `--no-gate` 一律退出 6。通过则继续，启动记录写 `gate:false` 并新增 `gateHolder=<名字>`。正常拿槽路径启动记录同样新增 `gateHolder=<holder>`。
- **客户端就绪后回写真实 PID**：`/api/health` ok 且拿到客户端 PID 后，调 `mcgate attach --holder <holder> --client-pid <pid> --kind visual`；失败只打 `warn: mcgate attach failed: ...`，不改退出码，启动记录照常写。
- **`stop` 保持「先杀客户端、再 release」**：杀完最多等 10 秒，进程还没退出就打印提示并退出 1，**不删记录、不还槽**（否则 `release` 会因为客户端还活着而拒绝，槽会永远占着）。
- 帮助文字补上 `--gate-holder`、`--force`、默认「有别的客户端就拒绝」、退出码 6。

### 3. `bin/mcgate-selftest.ps1`

保留原 T1~T6 的 38 条断言，新增 N1~N9（共 84 条断言、15 组）。新增 helper：`Set-OwnerDeadlinePast`、`New-FakeProcess`（假客户端）、`New-FakeJava($Marker)`（假 java 进程，用于 N9 的 GameTest 计数）。`Set-OwnerStartAgo` 改为行级替换 `start=` 一行，**保留 `clientpid=` 等新字段**。结尾的组数改为动态统计，不再硬编码 `6/6`。

## 三、门禁证据

### G-N1 自检（自动）

命令：

```sh
powershell -NoProfile -ExecutionPolicy Bypass -File bin/mcgate-selftest.ps1
```

退出码 0，末行：

```
mcgate selftest: OK 84/84 checks passed (15/15 test groups)
```

84 = 原 38 条（T1~T6，一条未删未弱化）+ 新增 N1~N9 共 46 条。全程只在 `%TEMP%\mcgate-selftest-*` 假根下操作。

N6（idle 回收杀客户端）与 N8（deadline 回收杀客户端）的实测结果（脚本里先起一个假客户端再 `Set-OwnerStartAgo 5` / 把 deadline 改到过去）：

```
---- N6 idle reclaim kills the slot's client (KILLED) and only then frees the slot
  ok   acquire exit 0
  ok   attach of the fake client
  ok   reclaim reports KILLED
  ok   slot directory is gone
  ok   client process is gone
  ok   slot reads free afterwards
RESULT N6 PASS (6 checks)
---- N7 status --no-kill keeps an idle slot and its client (KEPT)
  ok   acquire exit 0
  ok   attach of the fake client
  ok   reclaim reports KEPT
  ok   slot is still held
  ok   client still running
RESULT N7 PASS (5 checks)
---- N8 a passed deadline kills the client too, then frees the slot
  ok   acquire exit 0
  ok   attach of the fake client
  ok   deadline reclaim reports KILLED
  ok   slot directory is gone
  ok   client process is gone
RESULT N8 PASS (5 checks)
```

### G-N2 假根手工跑（脚本与日志）

脚本：`C:\Users\Administrator\AppData\Roaming\orca\chat-scratch\10c51b3af62ec68e51ef09748ff4a0ef\gn2-manual.ps1`（日志同目录 `gn2-manual.log`）。假门根 `%TEMP%\mcgate-manual-716e18`，假 run 目录 `%TEMP%\mcgate-manual-run-9412bc`。关键输出：

```
---- 1) visual 槽不带 --run-dir
$ mcgate.cmd acquire --holder manual --kind visual --hold 5 --timeout 5
   ERROR: visual slots require --run-dir <worktree>/run (idle reclaim would be impossible); pass --no-idle-check to override
-> exit 1
   slot dir exists? False

---- 2) 带 --run-dir 拿槽 + attach 真实客户端 PID
$ mcgate.cmd acquire --holder manual --kind visual --hold 30 --timeout 5 --run-dir <假 run 目录>
   ACQUIRED slot=visual-1 holder=manual hold=30min deadline=2026-12-06T13:08:29.7870383Z
-> exit 0
$ mcgate.cmd attach --holder manual --client-pid 16548 --kind visual
   ATTACHED slot=visual-1 holder=manual client=16548
-> exit 0
   owner.txt:
     holder=manual / kind=visual / pid=36704 / start=... / deadline=...
     rundir=<假 run 目录> / clientpid=16548 / idlecheck=1
$ mcgate.cmd status --kind visual
     [visual-1] BUSY   holder=manual  pid=36704  remaining=1799s  client=16548 (alive)
   mc clients running: 1
   mc test JVMs running: 2
-> exit 0

---- 3) release 拒绝活客户端
$ mcgate.cmd release --holder manual --kind visual
   ERROR: holder manual still has a live client pid 16548; run 'mcadb stop' first, or pass --force
-> exit 1
   slot still there? True

---- 4) idle 回收：先杀客户端再放槽
$ mcgate.cmd status --kind visual --idle-min 4
   KILLED slot=visual-1 holder=manual client=16548
   [visual-1] free
-> exit 0
   fake client alive? False
   slot dir exists?   False

---- 5) --no-kill：留槽不杀
$ mcgate.cmd status --kind visual --idle-min 4 --no-kill
   KEPT slot=visual-1 holder=manual client=24312 still alive; not reclaimed (--no-kill)
     [visual-1] BUSY   holder=manual  pid=33984  remaining=1799s  idle=300s (reclaim at 240s)  client=24312 (alive)
-> exit 0
   fake client alive? True
   slot dir exists?   True
$ mcgate.cmd release --holder manual --kind visual --force
   WARNING: released slot visual-1 holder=manual while client 24312 is still running
-> exit 0

---- 6) deadline 到期：同样先杀客户端
$ mcgate.cmd status --kind visual
   KILLED slot=visual-1 holder=manual client=22268
-> exit 0
   fake client alive? False
   slot dir exists?   False
```

### G-N3 `mcadb` 守护（不真起客户端）

假门根 `%TEMP%\mcgate-gn3-root`，项目目录 `%TEMP%\mcadb-gn3-proj`（里面故意**不放** `gradlew.bat`，用来确认一个客户端进程都没起）。

```
$ mcadb launch --no-gate --project %TEMP%\mcadb-gn3-proj
ERROR: --no-gate requires --gate-holder <holder> (the slot you already hold); or pass --force
-> exit 1

$ mcadb launch --no-gate --gate-holder not-a-real-holder --project %TEMP%\mcadb-gn3-proj
ERROR: --no-gate refused: holder not-a-real-holder does not own the visual slot (NO slot=visual holder=not-a-real-holder); acquire it first or pass --force
-> exit 6
（临时目录里没有 gradlew、没有 mcadb-launch.log，一个进程都没起）

$ mcadb launch --project %TEMP%\mcadb-gn3-proj --port 25777
ERROR: another Minecraft client is already running (pid 34888, gameDir unknown); use 'mcadb devices' / ask its owner to stop it, or pass --force
-> exit 6
（不拿槽、不起客户端）

$ mcadb launch --project %TEMP%\mcadb-gn3-proj --port 25777 --force
mcadb launch: 找不到 <项目目录>\gradlew.bat
-> exit 1
（--force 绕过两道闸后停在「找不到 gradlew」，仍未起任何进程；假门根事后为空，说明 acquire 的槽被正常还了）
```

环境备注：验证时机器上 34888 是真实客户端（命令行只有 `net.caffeinemc.sodium / net.minecraft.client.main.Main /`，**不含 `--gameDir`**，所以 `gameDir` 显示 `unknown`），被唯一性检查拦下。真实门根 `C:\Users\Administrator\.mc-dev-gate` 全程只读查看、未执行任何动作。

### G-N4 构建

```
$ sh ./gradlew build
BUILD SUCCESSFUL in 8s
7 actionable tasks: 4 executed, 3 from cache
```

本单未改任何 Java 文件，仅确认仓库没被弄坏。

### G-N5 改动范围与编码

```
$ git diff --stat
 GATES.md                |  50 ++++++++
 README.md               |  26 +++-
 bin/mcadb.cmd           | 153 ++++++++++++++++++++++-
 bin/mcgate-selftest.ps1 | 220 ++++++++++++++++++++++++++++++++-
 bin/mcgate.ps1          | 317 +++++++++++++++++++++++++++++++++++++++++-------
 5 files changed, 715 insertions(+), 51 deletions(-)
```

`git status` 另有新增的 `docs/reports/mcgate-no-multi-client.md`。白名单之外没有其它文件被改（`src/main/java/**`、`build.gradle`、`gradle.properties` 均未动）。

BOM 检查：

```
$ head -c 3 bin/mcgate.ps1 | od -An -tx1
 ef bb bf
$ head -c 3 bin/mcgate-selftest.ps1 | od -An -tx1
 ef bb bf
$ head -c 3 bin/mcadb.cmd | od -An -tx1
 40 65 63
```

`bin/mcadb.cmd` 的 `###PSCODE###` 之后仍是引导代码 `@ec...`，与 HEAD 完全一致（BOM 由引导在运行时用 `UTF8Encoding($true)` 写给提取出来的 PS 尾巴，行为未变）。

### G-N6 CI

见 PR 的 Actions：`build`（ubuntu：test / runData / build jar）与 `windows-selftest`（windows-latest 跑 `bin/mcgate-selftest.ps1`）两条全绿。

## 四、已知限制

1. **按 `rundir` 自动找客户端在真机上可能匹配不到。** 真实客户端 34888 的 OS 命令行只有 56 字符（`net.caffeinemc.sodium / net.minecraft.client.main.Main /`），`--gameDir` 藏在子进程的 `ProcessEnvironmentBlock`/argfile 里，看不到。所以对老槽 `attach`（不带 `--client-pid`）可能返回 0 命中，这时按工单要求回退到老行为（直接删槽）。**主要机制是 `mcadb launch` 在客户端就绪后用 `attach --client-pid` 回写真实 PID**，这条链路不依赖命令行里的 `--gameDir`。新建的槽都会走这条路，`clientpid=` 一写上，回收就一定能杀到客户端。
2. `--no-kill` 是全局开关，对所有动作生效；`status --no-kill` 走「不杀、只留槽」这条，行为已实测（见 G-N2 第 5 段）。
3. 手动 `./gradlew runClient` 脚本管不到，仍在文档里明确禁止。

## 五、给主人看的三句话

1. 现在同机第二个客户端起不来：`mcadb launch` 会直接拒绝并给退出码 6，除非你显式 `--force`。
2. 占着槽没人管的客户端，回收时**会被真的杀掉**再放槽；不想杀就加 `--no-kill`（槽留着，后面的人排队）。
3. 槽里现在记的是真实客户端 PID，`mcgate status` 一眼能看到这个槽的客户端还活着没有。
