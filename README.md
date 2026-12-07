# AI Scaffold（mc-ai-scaffold）

Minecraft 版 ADB（Android Debug Bridge）。一个 **可复用的 NeoForge 核心模组**：别的模组把功能注册进来，AI（或人）通过本地 HTTP 接口或游戏内 `/scaffold` 指令查状态、调函数、定时触发——像调试一个安卓应用一样调试 Minecraft 模组。

- **Minecraft** 1.21.1 / **NeoForge** 21.1.268 / **Java** 21
- mod id：`aiscaffold`
- 包名：`com.yumo233.aiscaffold`
- 作者：郁子酱（YuMo233）

## 它解决什么问题

开发 NeoForge 模组时，「看世界状态 / 改方块 / 触发某个函数 / 等 N tick 再跑一次」这些事，现在只能靠进游戏手点、写临时指令、或者加一堆调试代码。AI 想帮忙，也没有一个统一的入口。

AI Scaffold 就是那个统一入口：

- **函数注册表**：任何模组把自己的能力注册成一个具名函数（带参数 schema），AI 就能发现并调用它。
- **本地 HTTP 接口**：`127.0.0.1` 上开一个小 HTTP 服务，外部脚本 / AI / curl 都能查状态、调函数、定时任务。
- **游戏内指令**：`/scaffold list | call | state | schedule | cancel | config`（同一棵树也挂在 `/aiscaffold` 下），人在游戏里也能手动试。
- **调度器**：`schedule` 一个函数在 N tick 后执行，或每 N tick 重复执行。
- **内置世界函数**：查方块、改方块、批量填充、列实体、列玩家、传送、执行原版命令、快进 tick 等。

## 给别的模组用

```java
// 在模组的初始化阶段注册自己的函数
ScaffoldApi.register(
    "worldbox.spawnCitizen",
    "在指定位置生成一个市民",
    List.of(Param.intParam("x"), Param.intParam("y"), Param.intParam("z")),
    args -> { ... return Map.of("ok", true); }
);
```

注册后，AI 通过 `POST /api/call {"name":"worldbox.spawnCitizen","args":{"x":10,"y":64,"z":20}}` 就能调用。

## 鼠标与光标（AI 接管）

AI 接管时，游戏内光标和操作系统光标按控制权分开管理：

- **AI 态**：游戏内坐标由逻辑光标决定，AI 的移动、点击、拖拽只改它；原版抓放指针时
  不再改操作系统光标位置，也不会每 tick 抓了又放。AI 非注入期，真人的移动、点击和
  滚轮在鼠标回调入口整体断开，所以不会出现按钮发白、槽位高亮、tooltip 残留，世界内
  也不会被真人转视角。屏幕顶部的「AI 操作中 · 点击接管」胶囊始终可以用真鼠标点击。
- **HUMAN 态**：逻辑光标失效，抓放、系统光标、悬停、世界视角全部回到原版行为。

这套模型的取舍见 [`docs/adr/0001-mouse-ownership.md`](docs/adr/0001-mouse-ownership.md)，
术语见 [`CONTEXT.md`](CONTEXT.md)。

配套两个调试接口，用来摆光标 / 读光标（**不做** AI 态限制 —— 人态也要能用，方便对照）：

```bash
# 读当前光标、是否被窗口抓住、当前控制态；AI 态另有 physicalX/physicalY 记录真人鼠标旁路
curl -s http://127.0.0.1:25599/api/input/cursor
# -> {"ok":true,"x":300,"y":300,"grabbed":false,"ai":true,"state":"ai",
#     "physicalX":312,"physicalY":288,"physicalSeen":true}

# 把光标移到 (300,300)，只移动、不点击；越界会被夹回窗口内。
# 坐标是窗口屏幕像素（不是 GUI 缩放坐标）；AI 态只走逻辑光标，系统光标不动。
curl -s -X POST -H "Content-Type: application/json" \
     -d '{"x":300,"y":300}' http://127.0.0.1:25599/api/input/move
# -> {"ok":true,"x":300,"y":300,"grabbed":false,"ai":true,"state":"ai",
#     "path":"logical","requestedX":300,"requestedY":300,"clamped":false}
```

对应的函数名是 `client.cursor`（无参）与 `client.move`（参数 `x`、`y`），也能走 `/api/call` 调。
注意 `POST /api/input/move` 只管光标位置，要真的点一下请用 `/api/input/tap`（后者用 GUI 坐标）。

## 配置文件在哪

配置文件**不叫** `aiscaffold.toml` —— NeoForge 按 `<modid>-common.toml` 落盘，所以真实文件名是 **`aiscaffold-common.toml`**。目录看你是谁：

| 你是什么身份 | 文件绝对在哪里 |
| --- | --- |
| 玩家 / 整合包 | `.minecraft/config/aiscaffold-common.toml`（Windows 官方启动器默认 `C:\Users\<你>\AppData\Roaming\.minecraft\config\`） |
| 开发工作区 | `<工作区>/run/config/aiscaffold-common.toml` |

两个不用翻目录的查法：

- 游戏里敲 **`/aiscaffold config`**（等价写法 `/scaffold config`）：一行一条打印配置目录的绝对路径、这个文件的绝对路径和「存不存在」、每个开关现在生效的值，以及哪些改动要重启、哪些保存就生效。
- 启动日志里也有一行：`[AI Scaffold] 配置文件目录：…，aiscaffold-common.toml：…`，客户端和专用服务端都会打（路径现取，跟着你的游戏目录走，不写死盘符）。

**同一个 config 目录里还躺着一堆别家的配置**，认准自己那份，别改错（各家归各家仓库管，本仓库只管 `aiscaffold-common.toml`）：

| 文件 | 归谁 |
| --- | --- |
| `aiscaffold-common.toml` | 本项目（AI Scaffold） |
| `yumoai-server.toml` / `yumoai-client.toml` | YuMoAI 引擎（`yumoai`） |
| `worldbox-common.toml` / `worldbox-client.toml` | WorldBox |
| `apricityui_config.toml` | ApricityUI（界面库） |

改完怎么生效：保存文件即可，NeoForge 会自己重载，不用手动 `/reload`；只有 `[http]` 的 `enabled` / `port` / `token` 需要重启客户端或服务端（HTTP 服务是启动阶段才拉起的，端口在那一步绑死 `127.0.0.1`）。

## 一条指令起客户端（`bin/mcadb launch`）

`bin/mcadb.cmd` 除了当 adb 用，还能把「拿窗口槽」和「起客户端」焊成一条指令：

```bat
REM 起客户端：拿窗口槽 → ./gradlew runClient → 等 /api/health 就绪 → 打印结果
bin\mcadb.cmd launch

REM 指定端口（写进 run\config\aiscaffold-common.toml，只改 [http] 那一段的 port 一行）
bin\mcadb.cmd launch --port 25621

REM 停掉 launch 起的那个客户端，并把窗口槽还回去
bin\mcadb.cmd stop
```

- 成功打印 `{"ok": true, "already": false, "serial": "Steve", "port": 25621, "pid": 12345}`，客户端留在后台继续跑。
- **幂等**：启动记录（`run/.mcadb-launch.json`）里的 PID 还活着、端口上 `/api/health` 也真回 `ok` 时，再跑一次 `launch` 只会打印 `"already": true`，不会起第二个客户端。想换端口先 `stop`。
- **先占槽再起客户端**：`launch` 先 `mcgate acquire`（默认 `--hold 180` 分钟）再起 `gradlew`，起不成就一个客户端都不起；拿到槽之后任何失败（就绪超时、Ctrl+C）都会先还槽再退。
- **`stop` 只杀启动记录里的那个 PID**，且杀之前复核命令行确实是 Minecraft 客户端（防 PID 复用）；`--keep-gate` 保留窗口槽不还。
- 退出码：`0` 成功（含已存在）、`1` 参数错 / 没有启动记录、`4` 窗口槽被占（超时）、`5` 客户端就绪超时。详细参数见 `bin\mcadb.cmd launch --help`。

端口为什么写配置文件而不是命令行：`./gradlew runClient -Dfoo=bar` 只会把 `-D` 交给 Gradle 自己的 JVM，传不进游戏客户端；`run/config/aiscaffold-common.toml` 的 `[http] port` 是客户端自己读的，所以这是唯一不依赖 Gradle 的传参方式。

## 坑位（机器级窗口锁）

一台机器同时开两个 Minecraft 客户端会互相抢 GPU/CPU，帧数双双跳水。`mcgate` 就是机器级的「窗口坑位」锁：一个槽同一时间只允许一个客户端占着，第二个要么等，要么超时报错。

仓库自带 `bin/mcgate.cmd`（包装 `bin/mcgate.ps1`），**clone 下来直接用**，不用安装、不用配环境变量：

```bat
REM 看当前谁占着槽
bin\mcgate.cmd status

REM 占一个窗口槽（最多 30 分钟，等不到就 2 分钟后超时）
REM 窗口槽必须带 --run-dir（客户端 run 目录），否则门看不见客户端空闲、也认不回自己的窗口
bin\mcgate.cmd acquire --holder my-test --kind visual --hold 30 --timeout 120 --run-dir D:\work\MyMod\run

REM 续期 / 还槽
bin\mcgate.cmd renew --holder my-test --hold 30
bin\mcgate.cmd release --holder my-test
```

- **状态目录**：优先级是环境变量 `MCGATE_ROOT` → `mcgate.conf` 里的 `gate-root` → 老机器上已存在的 `<用户目录>\.mc-dev-gate`（兼容，不用搬家）→ 默认 `%LOCALAPPDATA%\mc-dev-gate`，换机器自动跟着用户目录走。
- **槽数可调**：窗口槽默认 1 个（`--visual-slots N`），无头槽默认 2 个（`--headless-slots N`），例如 `bin\mcgate.cmd status --visual-slots 2 --headless-slots 3`；不想每次敲参数就写进 `mcgate.conf`（见下条）。
- **默认参数文件 `%LOCALAPPDATA%\mc-dev-gate\mcgate.conf`（一台机器一份）**：槽数、占坑时长、空闲回收这些默认值全在这一个文件里。**不是每个 worktree 一份**——这台机器上有几十个 worktree、每个都有自己的 `bin\mcgate.ps1`，conf 要是跟着脚本走就会散成几十份，改一次超时得挨个改。

  第一次跑 `mcgate` 的时候由脚本自动生成（UTF-8 带 BOM，每个键上面一行中文注释），生成那一下会打一行 `NOTE   conf created: <路径> (编辑它就能改默认值，存盘即生效)`，再跑就不再吭声了。纯 `KEY = value` 格式，`#` 开头是注释，改完**存盘即可，下一条 `mcgate` 命令就生效**，没有常驻进程要重启。

  优先级从高到低：**命令行参数 > 环境变量 `MCGATE_CONF` 指定的文件 > 脚本同目录的 `bin\mcgate.conf` > 全机那份 > 脚本内置默认值**。想让单个仓库用不同配置就在 `bin\mcgate.conf` 放一份——它优先于全机那份，但**不会**被自动创建，没有就静默跳过（不报 WARN）；自检和门禁则用 `MCGATE_CONF` 指到临时目录，绝不碰真机配置。

  自动生成出来的模板长这样，直接照着改就行：

  ```ini
  # mcgate 默认参数（全机一份；改完存盘即生效：下一条 mcgate 命令就读到新值，没有进程要重启）
  #
  # 只有两种行算数：整行以 # 开头的注释，和 KEY = value。
  # 优先级：命令行参数 > 本文件 > 脚本内置默认值。整数项不许写负数或小数；hold 与 timeout 最小 1。
  # 本文件由 mcgate 第一次运行时自动生成；删掉它也不会坏，下次运行会再生成一份。
  #
  # 想让单个仓库单独配：在 mcgate.ps1 同目录放一份 mcgate.conf（那份优先于本文件）。
  # 想临时换一份（自检 / 门禁用）：设环境变量 MCGATE_CONF=<路径>，它最优先。

  #槽数（visual）：同时允许几个开窗口的真机客户端；默认 1，改大就能同时开多个窗口（每个窗口占一个坑），改小多开的会被回收
  visual-slots = 1

  #无头槽数（headless）：同时允许几个无窗口的 runData / GameTest 服务端；默认 2，改大能并行多跑几份服务端，改小同时跑的会被拦
  headless-slots = 2

  #占坑时长（分钟）：acquire 不写 --hold 时，槽多久自动到期回收；默认 30，调大活儿能干更久，调小到期回收得更早
  hold = 30

  #空闲回收（分钟）：客户端多久没提请就自动退位放槽；默认 3，设 0 = 关掉（只认占坑到期），调大容忍更久、更容易留下没人管的槽
  idle-min = 3

  #开机宽限（分钟）：客户端还没写过活动戳时至少替它保住槽多久，免得刚启动就被判空闲回收；默认 10，调小刚开机容易被误回收
  boot-grace-min = 10

  #等坑超时（秒）：槽被占时 acquire 最多等多少秒，等不到就退出码 2；默认 1800（30 分钟），调小客户端更快失败退出，调大占着终端等更久
  timeout = 1800

  #门根目录：槽记录（owner.txt / 活动戳）放在哪；不写这一项 = 用 %LOCALAPPDATA%\mc-dev-gate。
  #想换地方就把下面这行前面的 # 去掉再填路径（目录不存在会自动建）；环境变量 MCGATE_ROOT 优先于这一项。
  #gate-root = D:\mc-dev-gate
  ```

  对应的键和管什么：

  | 键 | 内置默认 | 管什么 |
  |---|---|---|
  | `visual-slots` | 1 | 同时允许几个开窗口的客户端，每个窗口占一个槽；改大能并行开多个窗口 |
  | `headless-slots` | 2 | 同时允许几个无窗口的 `runData` / GameTest 服务端 |
  | `hold` | 30 | `acquire` 不写 `--hold` 时，占槽多少分钟后自动到期回收 |
  | `idle-min` | 3 | 客户端多少分钟没有 `aiscaffold` 请求就自动退位（`0` = 关掉空闲回收，只认 deadline） |
  | `boot-grace-min` | 10 | 还没写过活动戳的客户端至少保住槽多少分钟（盖住冷编译 + 启动，免得刚开机就被判空闲） |
  | `timeout` | 1800 | 槽被占时 `acquire` 最多等多少秒，等不到就退出码 `2` |
  | `gate-root` | 不写（用 `%LOCALAPPDATA%\mc-dev-gate`） | 槽记录放哪个目录；环境变量 `MCGATE_ROOT` 优先于它。模板里这行是注释掉的例子，要用就把 `#` 去掉 |

  某行少个等号、键名打错、数字写成字——都只打一条 `WARN   conf ...` 然后那一项退回内置默认值，**门照常开工**，不会因为 conf 坏了就不发槽。`bin\mcgate.cmd status` 输出里的 `config :` 那一行会打印**实际生效的那份 conf 路径**、此刻真正生效的值（`idle-min=3 (reclaim at 180s)  boot-grace-min=10  hold=30  timeout=1800 ...`），以及一句「conf 里没写的键用内置默认值」——改了没生效就先看这一行。

- **和 `mcadb` 的配合**：`bin\mcadb.cmd launch` 会优先找**同目录**的 `mcgate.cmd`，所以只要用仓库里的 `mcadb`，坑位自动生效，不用配 `--gate` 或 `MCGATE_CMD`。查找优先级：同目录 → `--gate` → `MCGATE_CMD` → `%APPDATA%\aiscaffold\mcadb.json` 的 `gate` → `PATH`。
- **自检**：`powershell -NoProfile -ExecutionPolicy Bypass -File bin\mcgate-selftest.ps1`，用临时假根目录跑三十个测试组、一百八十一条断言（acquire/status/renew/release/空闲回收/坏 rundir，加「一次只留一个客户端」那组的 N1~N9，加「槽记录加固」那组的 N10~N17，加「`mcgate.conf`」那组的 C1~C7），退出码 `0` = 全过，`1` = 有失败。CI 的 `windows-latest` job 每次 push 都会跑；自检全程用 `MCGATE_CONF` 和 `MCGATE_ROOT` 指到临时目录，不碰本机的真 conf 和真根。

## 一次只能有一个客户端

一台机器上**任何时刻最多只能有一个开着窗口的 Minecraft 客户端**。这是硬规矩，下面四道闸一起把它按住。

1. **`mcadb launch` 默认拒绝第二个客户端**。起客户端之前它先扫全机的 `java.exe`/`javaw.exe`，只要发现一个命令行含 `net.minecraft.client.main.Main`、又不是本项目的客户端，立刻退出码 `6`，不拿槽、不起客户端：

   ```
   ERROR: another Minecraft client is already running (pid 34888, gameDir unknown);
   use 'mcadb devices' / ask its owner to stop it, or pass --force
   ```

   确认那个客户端真的是自己不要的，再 `mcadb stop` 掉它；`--force` 可以强行绕过（**危险**，等于允许两个窗口同开）。

2. **`--no-gate` 必须先证明槽真是自己的**。`mcadb launch --no-gate` 现在必须配 `--gate-holder <名字>`，脚本会调 `mcgate verify --holder <名字>` 确认那个 visual 槽确实在你名下；不是你的（或根本没槽）就退出码 `6`，一个进程都不起。找不到 `mcgate` 同样拒绝。`--force` 是唯一例外。

3. **槽里记的是真实客户端 PID，回收时先杀客户端**。`owner.txt` 多了 `clientpid=`（由 `mcgate attach` 在客户端 `/api/health` 就绪后回写），回收槽（idle 默认 3 分钟 / deadline 到期）时会先 `Stop-Process` 杀掉这个客户端，杀干净了才把槽放出来；杀不掉就保留槽报错，轮不到下一个人。只想留槽不想杀进程，用 `mcgate status --no-kill`（打印 `KEPT`）。`mcgate release` 也会拒绝「槽里客户端还活着」的请求，除非 `--force`（只删槽，不杀进程）。

4. **手动 `./gradlew runClient` 仍然是禁止的**。脚本拦不到直接敲 Gradle 的人，这条只能靠自觉：真要起客户端就走 `bin\mcadb.cmd launch`，它会拿槽、会记录 PID、会在 `stop` 时精确收尾。

另外几条相关变化：`mcgate status` 现在把「客户端」和「测试 JVM」分开数——`mc clients running:` 只数 `net.minecraft.client.main.Main`，`mc test JVMs running:` 数 `-Dfml.modFolders` 的 GameTest / runData 服务端，不再把无头测试进程当成开着的窗口；visual 槽如果不带 `--run-dir`，`acquire` 直接报错（没有 run 目录就查不了空闲，也没法认回自己的窗口），非要这样得显式加 `--no-idle-check --accept-blind-slot`，代价是只能靠 `--hold`/deadline 到期才能放开。

## 槽记录加固（盲槽、attach、status、verify）

2026-12-07 补的一组：有人能用「只 WARNING」的路拿到一个没有 run 目录的 visual 槽，再用 `mcadb launch --no-gate` 起客户端，于是槽里 `rundir=` 空、`clientpid=` 空，门既读不到活动戳也杀不到进程，idle 回收永远不触发，只能干等 deadline —— 窗口就成了没人管的幽灵。这一组把六个口子堵上：

- **盲槽要显式确认**。visual 槽不给 `--run-dir` 时，`acquire` 不再「只警告就发槽」，而是直接 `exit 1`；真要一个盲槽，必须自己加 `--no-idle-check --accept-blind-slot`，`owner.txt` 里会记 `blind=1`，`ACQUIRED` 行也会追加 `blind=1 (no rundir: idle reclaim off, free this slot by hand)`。盲槽不参与 idle 回收，只能人工 `release`。
- **`attach` 自己补 rundir**。`mcgate attach --holder X --client-pid <pid> [--run-dir <dir>]`：给了 `--run-dir` 就直接落盘；没给就从客户端命令行反查 `--gameDir`（退而求其次 `--assetsDir`、`-Dfml.gameDir`），反查成功写回真实目录并打印 `(probed from client command line)`；反查失败写 `rundir=unknown` 并 `WARN: slot holder=X has clientpid but no rundir; idle reclaim will stay off`。
- **`mcadb` 的 attach 失败即停**。`mcadb launch` 起完客户端发现 `mcgate attach` 不成功，不再只 warn 了事，而是把刚起的客户端 `Stop-Process` 掉再 `exit 7` —— 宁可这次启动失败，也不留一个没人认领的窗口。`mcadb` 传给 gate 的 verify 也升级成 `--strict`。
- **`status` 暴露 UNATTACHED**。clientpid 空、进程已死、或 rundir 空的槽，客户端那一栏显示 `client=UNATTACHED (rundir unknown; idle reclaim off)`；同一个槽匹配到多个客户端时显示 `client=MULTI(pid1,pid2) (alive)`，不再只报第一个。`mcgate status --json` 的每个槽同步带 `blind` / `unattached` / `kindMismatch` / `clientpid` / `rundir` 字段。
- **`verify --strict`**。`mcgate verify --holder X --kind visual --strict` 对盲槽（和 `kind` 与槽目录名不一致的槽）返回 `UNSAFE ...` 并 `exit 1`；不加 `--strict` 时仍返回 `OK ... (not strict: blind slot accepted)` 并 `exit 0`，保持旧脚本兼容。`mcadb` 内部一律走 strict。
- **`kind` 与槽目录名要一致**。`owner.txt` 里写的 `kind` 必须和槽目录前缀（`visual-*` / `headless-*`）对得上，`attach` 发现不一致会 `exit 3` 并打印 `slot dir visual-1 says kind=... but owner.txt records kind=...`；`status` 也会打 `KIND-MISMATCH(dir=visual recorded=headless)`。这样 `--kind visual` 不可能悄悄落进 `headless-*` 槽（或反过来）。

## 许可证

本项目采用 **Apache License 2.0**，作者：郁子酱 (YuMo233)。完整条款见仓库根目录的 [`LICENSE`](LICENSE)。

- 可以自由使用、修改、再分发，包括商用，无需另行申请授权。
- 分发修改后的版本时，须保留许可证与版权声明，并注明你做了哪些改动（Apache 2.0 第 4 条）。
- 许可证不授予商标使用权，模组名称与标识不随代码一起授权。


## 状态

v1 骨架搭建中。
