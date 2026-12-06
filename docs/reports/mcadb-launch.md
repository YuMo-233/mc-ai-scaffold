# mcadb launch / stop 交付报告

分支 `YuMo/mcadb-launch`。改动文件：`bin/mcadb.cmd`（+594 行）、`GATES.md`（新一节「mcadb launch / stop」）、`README.md`（新一节「一条指令起客户端」）、本报告。没有动 `src/main/java`。

## 一、最终用法（help 原文）

`bin\mcadb.cmd launch --help`：

```text
mcadb launch - 拿窗口槽并启动 Minecraft 客户端（一条指令，起来就占住槽）

用法:
  mcadb launch [--project <目录>] [--port <n>] [--hold <分钟>]
               [--timeout <秒>] [--no-gate] [--gate <mcgate.cmd>] [--wait]

选项:
  --project <dir>    Gradle 项目目录（省略时从当前目录向上找 gradlew.bat + build.gradle）
  --port <n>         客户端 HTTP 端口，写进 <project>/run/config/aiscaffold-common.toml
  --hold <分钟>      窗口槽最长占用分钟数（默认 180）
  --timeout <秒>     等窗口槽超时（默认 600）与等客户端就绪超时（默认 900）
  --no-gate          不拿窗口槽直接启动（危险：可能同开两个客户端互相拖帧）
  --gate <path>      指定 mcgate.cmd 路径（优先于 MCGATE_CMD / mcadb.json / PATH）
  --wait             前台守着：每 20 分钟 mcgate renew，客户端退出后 mcgate release

默认行为（后台）：拿到槽 -> 起 gradlew runClient -> 等到 /api/health 返回 "ok":true ->
打印 {"ok":true,"already":false,"serial":"...","port":...,"pid":...}，客户端继续在后台跑。

退出码: 0 成功 / 1 参数错误或找不到项目 / 4 窗口槽被占 / 5 客户端没就绪
启动记录: <project>/run/.mcadb-launch.json（stop 据此精确 PID 收尾）
```

`bin\mcadb.cmd stop --help`：

```text
mcadb stop - 停掉 mcadb launch 起的客户端并还窗口槽（只杀启动记录里的精确 PID）

用法:
  mcadb stop [--project <目录>] [--port <n>] [--keep-gate]

选项:
  --project <dir>    Gradle 项目目录（省略时从当前目录向上找 gradlew.bat + build.gradle）
  --port <n>         启动记录里的端口（多条记录时用来挑；仅一条时可省略）
  --keep-gate        只杀客户端，不释放窗口槽

只杀「启动记录里的 PID 且命令行含 net.minecraft.client.main.Main」的进程；
不满足（进程已死 / PID 被复用）时只删记录并还槽，不动任何进程。

退出码: 0 成功或记录已失效 / 1 没有启动记录或参数错误
```

主帮助里新增的两行（原有 8 条子命令一字未动）：

```text
  mcadb launch [--project <目录>] [--port <n>]  拿窗口槽并起客户端（详见 mcadb launch --help）
  mcadb stop [--project <目录>] [--port <n>]    停掉 launch 起的客户端并还槽（详见 mcadb stop --help）
```

## 二、L1–L8 与 L10 实跑（原始输出）

L1–L8 用假根假实例跑，不需要真客户端；假客户端是 55 行 PowerShell（起 TCP 监听回 `/api/health`、写 `instances.json`、写活动戳、按配置里的 `token` 校验 `X-Scaffold-Token`），假项目里放一个 `gradlew.bat` 直接拉它。夹具与每条的命令原文都写进了 `GATES.md` 的「## mcadb launch / stop」一节。

下面是脚本原样输出（`$` 开头是命令行，`[exit=N]` 是退出码）：

```text

========== L1 launch/stop --help ==========
用法:
  --project <dir>    Gradle 项目目录（省略时从当前目录向上找 gradlew.bat + build.gradle）
  --port <n>         客户端 HTTP 端口，写进 <project>/run/config/aiscaffold-common.toml
[exit=0]
用法:
  --project <dir>    Gradle 项目目录（省略时从当前目录向上找 gradlew.bat + build.gradle）
  --port <n>         启动记录里的端口（多条记录时用来挑；仅一条时可省略）
-- 断言：两条 help 退出码 0 且都含 --project / --port（见上）

========== L2 幂等：已有活实例不再起第二个 ==========
$ powershell -File /tmp/mcadb-gates/fake-client.ps1 -ProjectDir C:\Users\ADMINI~1\AppData\Local\Temp\mcadb-gates\l2proj -Marker net.minecraft.client.main.Main
fake client pid=32412  health={"ok":true,"mod":"aiscaffold","version":"1.0.0","port":25599,"side":"client","world":true,"client":true,"instance":"Steve","functions":0}
$ cat run/.mcadb-launch.json
{"project":"C:/Users/ADMINI~1/AppData/Local/Temp/mcadb-gates/l2proj","port":25599,"serial":"Steve","pid":32412,"holder":"mcadb:l2proj","startedAt":1796504912018,"gate":false}
假客户端进程数（跑 launch 之前）= 2
$ /c/Users/Administrator/orca/workspaces/mc-ai-scaffold/mackerel/bin/mcadb.cmd launch --project C:\Users\ADMINI~1\AppData\Local\Temp\mcadb-gates\l2proj --no-gate
{
    "ok":  true,
    "already":  true,
    "serial":  "Steve",
    "port":  25599,
    "pid":  32412
}
[exit=0]
$ /c/Users/Administrator/orca/workspaces/mc-ai-scaffold/mackerel/bin/mcadb.cmd launch --project C:\Users\ADMINI~1\AppData\Local\Temp\mcadb-gates\l2proj --no-gate
{
    "ok":  true,
    "already":  true,
    "serial":  "Steve",
    "port":  25599,
    "pid":  32412
}
[exit=0]
假客户端进程数（两次 launch 之后）= 2
$ wc -l < run/fake-client-spawns.log
1
$ powershell Get-Process -Id 32412
alive pid=32412

========== L3 拿槽：launch 先 acquire 再起客户端 ==========
$ mcgate status
gate root : C:/Users/ADMINI~1/AppData/Local/Temp/mcadb-gates/l3gate
  [visual-1] free
$ /c/Users/Administrator/orca/workspaces/mc-ai-scaffold/mackerel/bin/mcadb.cmd launch --project C:\Users\ADMINI~1\AppData\Local\Temp\mcadb-gates\l3proj --timeout 40
{
    "ok":  true,
    "already":  false,
    "serial":  "Steve",
    "port":  25599,
    "pid":  12996
}
[exit=0]
$ cat /tmp/mcadb-gates/l3gate/visual-1/owner.txt
holder=mcadb:l3proj
kind=visual
pid=13172
start=2026-12-05T21:22:59.3976084Z
deadline=2026-12-06T00:22:59.3944378Z
rundir=C:\Users\Administrator\AppData\Local\Temp\mcadb-gates\l3proj\run
$ /c/Users/Administrator/orca/workspaces/mc-ai-scaffold/mackerel/bin/mcadb.cmd stop --project C:\Users\ADMINI~1\AppData\Local\Temp\mcadb-gates\l3proj
{
    "ok":  true,
    "stopped":  12996
}
[exit=0]
$ ls /tmp/mcadb-gates/l3gate
(空 = 槽已还)

========== L4 槽被占：一个客户端都不许起 ==========
$ /c/Users/Administrator/orca/workspaces/mc-ai-scaffold/mackerel/bin/mcadb.cmd launch --project C:\Users\ADMINI~1\AppData\Local\Temp\mcadb-gates\l4proj --timeout 5
gate busy: TIMEOUT after 10s holder=mcadb:l4proj occupied: other-task(=30588s)
[exit=4]
$ ls /tmp/mcadb-gates/l4home/instances.json
ls: cannot access '/tmp/mcadb-gates/l4home/instances.json': No such file or directory
$ ls /tmp/mcadb-gates/l4proj/run/
config
(run/ 下没有 mcadb-launch.log、没有 fake-client-spawns.log = 客户端没起)

========== L5 端口优先级：--port > 配置 [http] port > 25599 ==========
$ 配置里写的是 port = 25677
$ /c/Users/Administrator/orca/workspaces/mc-ai-scaffold/mackerel/bin/mcadb.cmd launch --project C:\Users\ADMINI~1\AppData\Local\Temp\mcadb-gates\l5proj --no-gate --timeout 30
{
    "ok":  true,
    "already":  false,
    "serial":  "Steve",
    "port":  25677,
    "pid":  24716
}
[exit=0]
$ cat run/.mcadb-launch.json | grep port
    "port":  25677,
$ /c/Users/Administrator/orca/workspaces/mc-ai-scaffold/mackerel/bin/mcadb.cmd launch --project C:\Users\ADMINI~1\AppData\Local\Temp\mcadb-gates\l5proj --port 25688 --no-gate --timeout 30
{
    "ok":  true,
    "already":  false,
    "serial":  "Steve",
    "port":  25688,
    "pid":  11720
}
[exit=0]
$ grep port run/.mcadb-launch.json
    "port":  25688,
$ grep port run/config/aiscaffold-common.toml
port = 25688

========== L6 配置文件只改一行 ==========
$ /c/Users/Administrator/orca/workspaces/mc-ai-scaffold/mackerel/bin/mcadb.cmd launch --project C:\Users\ADMINI~1\AppData\Local\Temp\mcadb-gates\l6proj --port 25688 --no-gate --timeout 3
client did not become ready in 3s, see run/mcadb-launch.log
[exit=5]
$ diff -u run/config/aiscaffold-common.toml.before run/config/aiscaffold-common.toml
@@ -2,7 +2,7 @@
 
 [http]
 enabled = true
-port = 25602   # 旧端口
+port = 25688   # 旧端口
 token = ""
 
 [scheduler]

========== L7 --no-gate 不碰窗口闸 ==========
$ /c/Users/Administrator/orca/workspaces/mc-ai-scaffold/mackerel/bin/mcadb.cmd launch --project C:\Users\ADMINI~1\AppData\Local\Temp\mcadb-gates\l7proj --no-gate --timeout 30
{
    "ok":  true,
    "already":  false,
    "serial":  "Steve",
    "port":  25599,
    "pid":  15812
}
[exit=0]
$ ls -A /tmp/mcadb-gates/l7gate
(空 = 没建任何槽)

========== L8 stop 没记录时不动任何进程 ==========
java/javaw 进程数（前）= 7
$ /c/Users/Administrator/orca/workspaces/mc-ai-scaffold/mackerel/bin/mcadb.cmd stop --project C:\Users\ADMINI~1\AppData\Local\Temp\mcadb-gates\l8empty
no launch record for C:\Users\Administrator\AppData\Local\Temp\mcadb-gates\l8empty
[exit=1]
java/javaw 进程数（后）= 7

========== L10 老命令不回退 ==========
$ /c/Users/Administrator/orca/workspaces/mc-ai-scaffold/mackerel/bin/mcadb.cmd --help
mcadb - AI Scaffold 命令行客户端（adb 风格）

用法:
  mcadb devices                            列出所有实例
  mcadb [-s <id>] status                    查看状态 (GET /api/state)
  mcadb [-s <id>] functions                 列出函数 (GET /api/functions)
  mcadb [-s <id>] call <fn> [json|k=v ...]  调用函数 (POST /api/call)
  mcadb [-s <id>] command <text ...>        直通指令 (POST /api/clientcommand)
  mcadb [-s <id>] shot [-o <file>]          截图 PNG (GET /api/screen/shot)
  mcadb [-s <id>] ui                        当前界面 (GET /api/screen/ui)
  mcadb [-s <id>] control [ai|human]        读/写接管状态 (GET|POST /api/control)
  mcadb launch [--project <目录>] [--port <n>]  拿窗口槽并起客户端（详见 mcadb launch --help）
  mcadb stop [--project <目录>] [--port <n>]    停掉 launch 起的客户端并还槽（详见 mcadb stop --help）

选项:
  -s, --serial <id>   指定实例（单实例可省略，多实例必须指定）
  -o, --out <file>    截图保存路径（shot 专用）
  -t, --token <tok>   HTTP token（默认取 AISCAFFOLD_TOKEN 环境变量）
  -h, --help          显示本帮助

退出码: 0 成功 / 1 参数错误 / 2 连不上 / 3 服务端 ok:false

注册表: %APPDATA%\aiscaffold\instances.json（可用 AISCAFFOLD_HOME 覆盖）
只连接 127.0.0.1，不对外暴露。
[exit=0]
$ file bin/mcadb.cmd
bin/mcadb.cmd: DOS batch file, Unicode text, UTF-8 text, with CRLF line terminators
$ git diff --stat
 GATES.md      | 157 ++++++++++++++++
 README.md     |  23 +++
 bin/mcadb.cmd | 594 ++++++++++++++++++++++++++++++++++++++++++++++++++++++++++
 3 files changed, 774 insertions(+)

DONE
```

逐条对照：L1 两条 `--help` 都退 0 且带 `--project`/`--port`；L2 两次都 `"already": true` 且 pid 不变、`fake-client-spawns.log` 只有 1 行；L3 拿到槽（`owner.txt` 里 `holder=mcadb:l3proj`、`rundir=` 指向 `l3proj\run`、`deadline` 非空），`stop` 后槽和记录都没了；L4 退出码 4、stderr 一行 `gate busy: TIMEOUT after 10s holder=mcadb:l4proj occupied: other-task(=30588s)`，`instances.json` 和 `mcadb-launch.log` 都没被创建；L5 配置 25677 时用 25677、给 `--port 25688` 时记录和配置文件一起变 25688；L6 退出码 5 且 diff 只有 `port = ` 那一行；L7 假闸根下 0 个槽目录；L8 退出码 1、`no launch record for ...`、java 进程数不变；L10 退出码 0 且编码不变。

另外补跑了三个边界用例（不在 L1–L8 里，但都在同一条链路上）：

- **配置里配了 `token`**：假客户端强制校验 `X-Scaffold-Token`，`launch` 从 `run/config/aiscaffold-common.toml` 读出 token 用于 `/api/health`，输出 `"ok": true` 退 0，`stop` 正常收尾。
- **就绪超时**（`gradlew` 是死的，`--timeout 6`）：退出码 5，stderr `client did not become ready in 6s, see run/mcadb-launch.log`，**槽已还**（假根下 `visual-1` 目录没了），启动记录没写。
- **`stop --keep-gate`**：客户端被杀、记录删除，`owner.txt` 保留；手动 `mcgate release --holder mcadb:keepproj` 之后才消失。

## 三、L9（真机、真客户端）

跑了。真窗口闸 `C:\Users\Administrator\.mc-dev-gate`（`mcgate.cmd` 在这台机器上不在 PATH 里，所以 `--gate` 显式给路径），真客户端 `./gradlew runClient`，端口 25621。第一次等槽时它还被别的任务占着（`holder=territory-2`、空闲内存 0.6GB），释放后才开的工。

```text
$ mcgate status
gate root : C:\Users\Administrator\.mc-dev-gate
kind      : visual
  [visual-1] free
mc clients running: 1
ram total=15.7GB free=3.4GB

$ bin/mcadb.cmd launch --project . --port 25621 --gate C:\Users\Administrator\.orca\bots\bot\bin\mcgate.cmd --timeout 900
{
    "ok":  true,
    "already":  false,
    "serial":  "Dev-7372",
    "port":  25621,
    "pid":  7372
}
[launch exit=0]

$ cat run/.mcadb-launch.json
{
    "project":  "C:\\Users\\Administrator\\orca\\workspaces\\mc-ai-scaffold\\mackerel",
    "port":  25621,
    "serial":  "Dev-7372",
    "pid":  7372,
    "holder":  "mcadb:mackerel",
    "startedAt":  1796505737538,
    "gate":  true,
    "gatePath":  "C:\\Users\\Administrator\\.orca\\bots\\bot\\bin\\mcgate.cmd"
}

$ cat C:\Users\Administrator\.mc-dev-gate\visual-1\owner.txt
holder=mcadb:mackerel
kind=visual
pid=34648
start=2026-12-05T21:21:51.8538699Z
deadline=2026-12-06T00:21:51.8504901Z
rundir=C:\Users\Administrator\orca\workspaces\mc-ai-scaffold\mackerel\run
```

```text
$ bin/mcadb.cmd -s Dev-7372 status | head -6
{
    "ok":  true,
    "side":  "client",
    "screen":  {
                   "name":  "net.minecraft.client.gui.screens.TitleScreen",
                   "width":  427,

$ bin/mcadb.cmd stop --port 25621
{
    "ok":  true,
    "stopped":  7372
}
[stop exit=0]

$ mcgate status
gate root : C:\Users\Administrator\.mc-dev-gate
kind      : visual
  [visual-1] free
mc clients running: 3
ram total=15.7GB free=1.4GB

$ ls run/.mcadb-launch.json
ls: cannot access 'run/.mcadb-launch.json': No such file or directory

$ ls C:\Users\Administrator\.mc-dev-gate\visual-1
ls: cannot access 'C:\Users\Administrator\.mc-dev-gate\visual-1': No such file or directory
```

对照 EXPECT：

- `launch` 退出码 0、`"ok": true`，`serial` / `pid` 都有（`Dev-7372` / `7372`），pid 命令行含 `net.minecraft.client.main.Main`；
- 拿到槽：`owner.txt` 里 `holder=mcadb:mackerel`、`kind=visual`、`rundir=` 指向本 worktree 的 `run`、`deadline=` 是三小时后；
- `mcadb -s Dev-7372 status` 查得到这台客户端（HTTP 通、`screen.name` 有值）；
- `stop` 只杀 7372 这个 PID、退出码 0；启动记录删除、`visual-1` 目录消失、`mcgate status` 回到 `[visual-1] free`。

一处与原来设想不同、需要说明：`status` 里 `world` 是 `null`。不是链路坏了——这个 worktree 的 `run/` 是全新的，客户端第一次启动停在辅助功能引导界面（`AccessibilityOnboardingScreen`），还没进世界。我用 `mcadb -s Dev-7372 ui` 读出按钮坐标（`button.continue` 在 138,214，150x20），再 `mcadb -s Dev-7372 call client.tap '{"x":213,"y":224}'` 点掉 Continue，客户端从 `AccessibilityOnboardingScreen` 走到了 `TitleScreen` —— 顺带证明控制链路端到端是通的，也让客户端能停在标题界面而不是卡在引导页。要真查到 `world` 得再建/进一个世界，那一步不在本单范围里。

## 四、踩到并修掉的真 bug

1. **`mcadb launch` 用管道调用会永久挂住** —— 症状：`bin/mcadb.cmd launch --project ... --no-gate | cat` 120 秒不返回（客户端已起、记录已写、`/api/health` 也 ok，但调用方读不到 EOF）。根因：原来用 `Start-Process -FilePath gradlew.bat ... -RedirectStandardOutput <log>`，该模式走 `UseShellExecute=false`，孙进程继承了调用方（管道）的 stdout/stderr 句柄，管道写端一直不关。改法：改用 `ProcessStartInfo` + `UseShellExecute = $true` 起 `cmd /c ""gradlew.bat" runClient --console=plain > launch.log 2> launch.err.log"`，重定向交给 cmd 自己干，客户端与调用方的管道彻底脱钩；修后 `launch | cat` 1.37s 返回、`launch > file` 1.96s 返回，日志照常落盘。
2. **配置里配了 `[http] token` 时 `launch` 永远等不到就绪** —— 症状：`token = "abc123"` 时 `/api/health` 回 403，`launch` 白等到 `--timeout`（默认 900 秒）。根因：`/api/health` 走 `authorized()`，token 非空时所有请求都要 `X-Scaffold-Token`，而 `-t` 只认命令行参数，没读配置文件。改法：新增 `Get-ConfigString`（只认 `[http]` 段、剥两端双引号），在幂等检查之前把配置里的 token 灌进 `$script:Token`，`Test-Health` 于是自动带上这个头。
3. **写端口时直接 `Set-Content` 会毁掉文件** —— 症状：注释、段顺序、行尾空白全没了。根因不必细说：`Set-Content` 是把整个文件重写。改法：读全文 → 只替换 `[http]` 段里 `port =` 那一行（`enabled` 缺失就补一行）→ 写同目录临时文件 → `Move-Item -Force` 原子改名；行尾按原文件原样保留。L6 的 diff 就是证据（只差一行）。
4. **`stop` 找不到闸，槽没还** —— 症状：真机 L9 第一次 `stop` 打 `warn: no mcgate found, cannot release window slot for holder 'mcadb:mackerel'`，客户端死了但 `mcgate status` 还显示 `[visual-1] BUSY holder=mcadb:mackerel`。根因：`stop` 还槽时只在本机 PATH 上找 `mcgate`，而闸不在 PATH 上（`launch` 是用 `--gate` 显式指定的，这个信息没落盘）。改法：启动记录里多存一个 `gatePath`（`launch` 解析出的闸绝对路径），`stop` 优先用它、没有再回退 `Find-Mcgate`；改完重跑 L9，`stop` 直接就把槽还了。

## 五、编码与体量

```text
901 bin/mcadb.cmd
=== file ===
bin/mcadb.cmd: DOS batch file, Unicode text, UTF-8 text, with CRLF line terminators
=== xxd ===
00000000: 4065 6368 6f20 6f66                      @echo of
=== diffstat ===
 GATES.md      | 157 ++++++++++++++++
 README.md     |  23 +++
 bin/mcadb.cmd | 594 ++++++++++++++++++++++++++++++++++++++++++++++++++++++++++
 3 files changed, 774 insertions(+)
```

`bin/mcadb.cmd` 现在 901 行（原 307 行，+594 行）。启动记录 `run/.mcadb-launch.json` 除了工单列的字段，还多存了一个 `gatePath`（上面第 4 条 bug 的修法）。

## 六、与工单不符的地方（如实说）

工单写「`mcadb.cmd` 带 UTF-8 BOM 必须保住」，但**仓库里的 `bin/mcadb.cmd` 从来就没有 BOM**，主分支与各历史提交都一样：

- `xxd -l 8 bin/mcadb.cmd` → `4065 6368 6f20 6f66`（`@echo of`），不是 `ef bb bf`；
- `git show HEAD:bin/mcadb.cmd | xxd -l 8` 同样；
- `file` 一直报 `Unicode text, UTF-8 text, with CRLF line terminators`，没有「with BOM」。

而且**加上 BOM 会让文件坏掉**：实测用 cmd.exe 跑一个带 BOM 的 `.cmd`，第一行报 `'@echo' 不是内部或外部命令，也不是可运行的程序或批处理文件。`——那个 `'@echo'` 前面其实有一个不可见的 U+FEFF（BOM），cmd 把它当成了命令名的一部分。

所以本单的处理是：**保持 UTF-8 无 BOM + CRLF 不变**（这是它能跑的前提），L10 的检查按实况写成「`file` 报 UTF-8/CRLF、首 3 字节不是 `ef bb bf`」。如果工单本意是「别因为写入把编码弄丢」，那目标已经达成；如果确实要 BOM，得先解决 cmd.exe 首行报错的问题，建议另开一单。
