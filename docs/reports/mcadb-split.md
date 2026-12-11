# mcadb 按职责拆分：单文件 960 行 → 分层模块

分支 `YuMo/mcadb-split`，基于 `origin/main`（`9ea19b8`）。改的是 `bin/mcadb.cmd` 和它新开的
`bin/mcadb/` 目录，外加 `.gitignore` 一行例外、`bin/sync-mod-jar-selftest.ps1` 两行（原因见第四节）。
没有动 `src/main/java`，没有动 `.github/`。

结论先说：**`mcadb.cmd` 的调用方式、参数、默认值、输出文案、退出码一个都没变**，
用法输出拆分前后逐字节相同（第四节贴了比对结果，空 diff）。

---

## 一、先说一处与工单不符的地方

工单写「现在是 959 行」，并列出五块，其中第一块是**槽（mcgate）管理**：
`Find-Mcgate` / `Invoke-Mcgate` / `Invoke-GateRelease`。

实际 `origin/main` 上是 **960 行**，而且**已经没有槽逻辑了**：

```
$ git log --oneline -3 -- bin/mcadb.cmd
f278c49 删掉窗口槽位
34789f9 jar 落后自动覆盖 (#25)
91fd3fe 启动时看 jar 新旧
```

`f278c49 删掉窗口槽位` 把下面这些一并拿掉了：`Find-Mcgate` / `Invoke-Mcgate` /
`Invoke-GateRelease` / `Invoke-GateVerify` / `Invoke-GateAttach`，以及 `launch` 的
`--no-gate` / `--gate-holder` / `--force` / `--gate` / `--wait` / `--hold` 六个开关，
`stop` 的 `--keep-gate`，还有 `bin/mcgate.cmd`、`bin/mcgate.ps1`、`bin/mcgate-selftest.ps1` 三个文件。

所以「槽管理」这一块现在没有东西可拆。本次拆分按**当前实际的职责**落成 6 个模块，
没有凭空造一个空的 gate 模块。如果后面槽逻辑要回来，按现有结构直接加一个 `gate.ps1`
并登记进 `main.ps1` 的模块清单即可（自检会盯着清单与磁盘是否一致）。

---

## 二、模块划分

入口仍是 `bin/mcadb.cmd`（.cmd，纯 ASCII + CRLF，28 行），它只做三件事：
设 `MCADB_SELF_DIR`、检查 `mcadb\main.ps1` 在不在、`powershell -File` 交给它并透传退出码。
PowerShell 实现全部搬到 `bin/mcadb/`，一个职责一个文件。

| 文件 | 行数 | 负责什么 |
| --- | ---: | --- |
| `bin/mcadb.cmd` | 28 | cmd.exe 入口：设 `MCADB_SELF_DIR`、转交 `main.ps1`、透传退出码、双击时 pause |
| `bin/mcadb/main.ps1` | 43 | PowerShell 入口：初始化 `$script:` 共享状态、按清单 dot-source 全部模块、把 `$args` 交给分发器 |
| `bin/mcadb/common.ps1` | 124 | 底座：`Err` 输出、实例注册表读写、`Invoke-Api`（curl）、`Handle-Response`、`Resolve-Instance`、`Get-FullPath` |
| `bin/mcadb/help.ps1` | 100 | 三份 usage 文案：`Show-Help` / `Show-LaunchHelp` / `Show-StopHelp`（纯文本，无逻辑） |
| `bin/mcadb/run-dir.ps1` | 217 | 端口与 run 目录：工区定位、端口校验、`run/config/*.toml` 的 `[http]` 段读写、`options.txt` 的 `onboardAccessibility:false` 兜底 |
| `bin/mcadb/jar.ps1` | 105 | jar 跟版：找 `sync-mod-jar.ps1`、算 md5、解析权威 jar、`--sync-jar` 与自动跟版（只复制不 rebuild） |
| `bin/mcadb/client.ps1` | 245 | 客户端起停：`launch` / `stop`、真实 PID、进程存活与命令行复核、`/api/health` 就绪等待、启动记录 |
| `bin/mcadb/cli.ps1` | 167 | 参数解析与子命令分发：全局选项、`launch`/`stop` 先分流、7 个子命令各自发哪个请求 |
| `bin/mcadb/selftest.ps1` | 237 | 自检（不启客户端）：模块清单、函数清单、dot-source 可解析、编码与入口行数 |

模块合计 1001 行（不含自检），入口 28 行，合计 1029 行，对比拆分前 960 行多 69 行——
全部是每个文件顶部的 banner 注释和 `main.ps1` 里的模块清单，没有逻辑增量。

分层依赖方向（也是 `main.ps1` 里的 dot-source 顺序）：

```
common.ps1 (底座)  ->  help.ps1 / run-dir.ps1 / jar.ps1  ->  client.ps1  ->  cli.ps1
```

### 为什么用 dot-source 而不是 Import-Module

`Import-Module` 会让每个模块有自己的作用域，`$script:Token`、`$script:Port`、`$script:OutFile`、
`$script:RegPath`、`$script:ModJarName` 五个共享状态就得改成参数传递或全局变量。
dot-source 把所有函数放回**同一个 script 作用域**，这五个 `$script:` 变量的语义与拆分前一字不差，
`Invoke-Launch` 里给 `$script:Token` 赋值、`cli.ps1` 里读它，跨模块照常生效。

### 模块契约

模块里只允许有函数定义：没有顶层可执行代码，没有函数外的 `exit`。
否则 dot-source 的那一刻就会执行，命令行还没解析。自检的 M3 用子进程真跑了一遍 dot-source 来盯这条。

---

## 三、行为零改动的证据

### 3.1 用法输出逐字节比对（最关键的一条）

拆分前的文件取自 `git show HEAD:bin/mcadb.cmd`，**还原成 CRLF**（仓库里 `*.cmd` 以 LF 存、
checkout 时转 CRLF；不还原的话基线自己就会挂，因为 cmd 按字节偏移重读会跑飞，报
`'tstrap' is not recognized`）。基线摆进 `bin\` 以便和拆分后看到同一份 `sync-mod-jar.ps1`
与同一个权威 jar，跑完即删。

14 条无副作用用例，stdout / stderr 按 SHA-256 逐字节比，退出码同比：

```
== mcadb split: baseline vs new (byte-identical stdout/stderr + exit code) ==
  help             exit 0/0  stdout same stderr same  SAME
  help-short       exit 0/0  stdout same stderr same  SAME
  help-q           exit 0/0  stdout same stderr same  SAME
  launch-help      exit 0/0  stdout same stderr same  SAME
  stop-help        exit 0/0  stdout same stderr same  SAME
  noargs           exit 1/1  stdout same stderr same  SAME
  bad-subcmd       exit 1/1  stdout same stderr same  SAME
  launch-badopt    exit 1/1  stdout same stderr same  SAME
  stop-badopt      exit 1/1  stdout same stderr same  SAME
  launch-badport   exit 1/1  stdout same stderr same  SAME
  call-noarg       exit 1/1  stdout same stderr same  SAME
  command-noarg    exit 1/1  stdout same stderr same  SAME
  control-bad      exit 2/2  stdout same stderr same  SAME
  devices          exit 0/0  stdout same stderr same  SAME

RESULT: all 14 cases identical
```

`launch` / `stop` 另外单独比了一组（stub gradlew 的假项目，`--timeout 2`，绝不产生 JVM）：

```
== launch (stub gradlew, --timeout 2) ==
  exit base=5 new=5   stdout same   stderr same
== options.txt written by the new side ==
  | onboardAccessibility:false
== port written by the new side ==
  | [http]
  | enabled = true
  | port = 25889
== stop (no launch record) ==
  exit base=1 new=1   stdout+stderr same

RESULT: launch/stop identical
```

新版 `launch` 那一路的完整 stdout，证明 `options.txt` 兜底和 jar 跟版都在跑：

```
options.txt: 新建 ...\stubproj\run\options.txt，写入 onboardAccessibility:false
aiscaffold jar sync
mode    : copy
jar     : D:\app\mc-ai-scaffold\build\libs\aiscaffold-1.0.0.jar
jar md5 : e49fe3379ebee0e7e561c5f3ad1e91a8
targets : 1 (explicit -Target; -Root ignored)
summary: targets=1 copied=0 created=1 same=0 would=0 failed=0
auto-sync: 新工区 run/mods 缺 jar，已对齐到 e49fe3379ebee0e7e561c5f3ad1e91a8
```

stderr：`client did not become ready in 2s, see run/mcadb-launch.log`，退出码 5 —— 两侧一致。

### 3.2 usage diff 为空的直接证据

上面 14 条里 `help` / `help-short` / `help-q` / `launch-help` / `stop-help` 五条都是 usage 输出，
全部 `stdout same stderr same`，退出码都是 0/0 或 1/1。等价于：

```
$ diff <(基线 --help) <(新版 --help)                              # 空
$ diff <(基线 launch --help) <(新版 launch --help)                # 空
$ diff <(基线 stop --help) <(新版 stop --help)                    # 空
$ diff <(基线) <(新版)                                            # 空（无参数 → usage + exit 1）
```

### 3.3 现有自检仍然全绿

CI 的 `windows-selftest` job 只跑 `bin/sync-mod-jar-selftest.ps1`（当前 HEAD 不存在 mcgate 相关自检）。
这条对拆分最敏感，因为它的 S6 组会把 `bin/mcadb.cmd` 复制到假 bin 里、经真 `mcadb.cmd launch`
验证 jar 跟版的四种情形——拆分后必须连 `mcadb\` 目录一起复制才能跑（见第四节）。

```
$ powershell -NoProfile -ExecutionPolicy Bypass -File bin/sync-mod-jar-selftest.ps1
...
== S6 mcadb launch jar freshness
  ok   A1 stale: auto-sync line printed
  ok   A1 stale: jar now at authoritative md5
  ok   A2 keep: keep line printed
  ok   A2 keep: jar stays at old md5
  ok   A3 fresh: no auto-sync
  ok   B missing: jar created
  ok   D no auth: exit 5 (still launches)
  ...
sync-mod-jar selftest: OK 72/72 checks passed (7/7 test groups)
=== EXIT CODE: 0 ===
```

这一组同时证明了拆分后的 `Invoke-Launch` 能完整走通：工区定位 → 端口 → `options.txt` →
jar 跟版 → 起客户端（stub）→ 就绪超时 → exit 5。

---

## 四、改到的本仓库其它文件（两处，都是拆分必需的适配）

### 4.1 `.gitignore`：给 `bin/mcadb/` 开例外

原规则 `bin/*` 会把整个 `bin/mcadb/` 子目录吃掉，git 根本不会进去看，新模块会**静默不入库**。
加一行：

```
bin/*
!bin/mcadb.cmd
!bin/mcadb/
```

只加这一行，没碰其它任何规则。

### 4.2 `bin/sync-mod-jar-selftest.ps1`：复制入口时连模块目录一起复制

S6 组原来只把 `mcadb.cmd` 单个文件复制进假 bin：

```powershell
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'mcadb.cmd') -Destination (Join-Path $b 'mcadb.cmd') -Force
```

拆分后光有入口会以退出码 2 直接拒绝（`mcadb: missing ...\main.ps1`），S6 全组会假红。
加两行让它把 `bin/mcadb/` 也带过去：

```powershell
# mcadb.cmd 只是入口，实现在同目录的 mcadb\ 里；少了它入口会以退出码 2 直接拒绝。
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'mcadb') -Destination (Join-Path $b 'mcadb') -Recurse -Force
```

这是**测试夹具的适配**，不是被测行为的改动：断言一条没动，跑出来 72/72 全绿。

---

## 五、自检脚本

`bin/mcadb/selftest.ps1`，不需要真起客户端，只验「所有模块能被 dot-source 进来且函数都在」。

```
$ powershell -NoProfile -ExecutionPolicy Bypass -File bin/mcadb/selftest.ps1
== M1 module inventory
   OK  M1 module inventory
== M2 exported function inventory
   --- functions per module ---
   common.ps1  (8 functions)
       Err
       Get-FullPath
       Get-Instances
       Get-RegPath
       Handle-Response
       Invoke-Api
       Out-Json
       Resolve-Instance
   help.ps1  (3 functions)
       Show-Help
       Show-LaunchHelp
       Show-StopHelp
   run-dir.ps1  (11 functions)
       ConvertTo-PortNumber
       Get-ConfigPort
       Get-ConfigString
       Get-LineBody
       Read-TextFile
       Replace-TomlValue
       Resolve-ProjectDir
       Set-ConfigPort
       Set-OptionsOnboard
       Split-KeepEol
       Write-TextFileAtomic
   jar.ps1  (5 functions)
       Find-SyncModJarScript
       Get-Md5OfFile
       Invoke-JarFreshnessCheck
       Invoke-SyncModJar
       Resolve-AuthoritativeJar
   client.ps1  (7 functions)
       Get-ProcessCommandLine
       Invoke-Launch
       Invoke-Stop
       Read-LaunchRecord
       Test-Health
       Test-ProcessAlive
       Write-LaunchRecord
   cli.ps1  (1 functions)
       Invoke-McadbMain
   total: 35 functions in 6 modules
   OK  M2 exported function inventory
== M3 dot-source and resolve in a child process
   ok   child process exits 0 (modules dot-source cleanly)
   ok   every function resolves as a Function
   OK  M3 dot-source and resolve in a child process
== M4 encoding and entry size
   ok   bin/mcadb.cmd is pure ASCII
   ok   bin/mcadb.cmd uses CRLF only
   ok   bin/mcadb.cmd is under 60 lines (actual 28)
   OK  M4 encoding and entry size

mcadb selftest: OK 63/63 checks passed
=== EXIT CODE: 0 ===
```

四组各管一件事：

- **M1**：`main.ps1` 登记的模块清单与磁盘对得上、无重复、不多不少。
- **M2**：每个模块导出哪些函数（就是上面那份清单），且 35 个函数名逐个断言「还都在」——
  这是以后改一处时确认没漏的主要抓手。
- **M3**：另起子进程真做一遍 dot-source，确认没有模块在加载时就报错或执行副作用。
- **M4**：7 个文件都带 UTF-8 BOM（PS 5.1 会把无 BOM 的 .ps1 当 ANSI 读，中文全炸）、
  `mcadb.cmd` 纯 ASCII + 纯 CRLF + 行数 < 60。

**没有接进 CI**：本轮 `.github/` 不许动。要接的话是在 `build.yml` 的 `windows-selftest` job
里加一行 `powershell -NoProfile -ExecutionPolicy Bypass -File bin/mcadb/selftest.ps1`，
留给下一轮决定。

---

## 六、本机实测的三类无副作用命令

| 命令 | 结果 | 说明 |
| --- | --- | --- |
| `mcadb.cmd`（不带参数） | usage + **退出码 1** | 两侧一致 |
| `mcadb.cmd --help` / `-h` / `-?` | usage + **退出码 0** | 两侧逐字节一致 |
| `mcadb.cmd nosuchcmd` | `未知子命令: nosuchcmd` + usage + **退出码 1** | 两侧一致 |
| `mcadb.cmd launch --nope` | `mcadb launch: 未知参数: --nope` + **退出码 1** | 两侧一致 |
| `mcadb.cmd launch --port 70000` | `mcadb launch: 端口必须是 1-65535 的整数（收到 '70000'）` + **退出码 1** | 两侧一致 |
| `mcadb.cmd devices` | 实例表（本机实例注册表为空时打 `没有运行中的实例`）+ **退出码 0** | 只读，不连客户端 |
| `mcadb.cmd call` | `mcadb call: 缺少函数名` + **退出码 1** | 两侧一致 |
| `mcadb.cmd control robot` | **退出码 2** `没有运行中的实例` | 见第七节第 2 条：校验顺序是既有行为，未改 |

本机**一个 JVM 都没起**。跑完确认：

```
$ wmic process where "name='java.exe' or name='javaw.exe'" get processid
（空）
```

### 未验的部分（要真客户端）

以下都依赖一个真的 Minecraft 客户端，本机没有起（按工单要求不起），**未验**：

- `status` / `functions` / `ui` / `shot` / `control ai|human` 的真实 HTTP 往返与返回体。
  本轮只验到「连不上时」的行为（退出码 2、`mcadb: 连不上 http://127.0.0.1:<port>/... (curl 退出码 N)`），
  这部分两侧一致。
- `launch` 起真客户端 → 等 `/api/health` 就绪 → 写启动记录的完整成功路径（本轮只验到就绪超时 exit 5）。
- `stop` 杀掉真实的客户端进程、`Stop-Process` 后 10 秒未退出时的 exit 1 分支。

补验步骤（云端或真机，需先按 `GATES.md` 取槽位；当前 HEAD 已无 mcgate，起客户端前按
`docs/debug_md/` 对应手册确认真机只允许一个实例）：

1. `bin\mcadb.cmd launch --project <工区> --port 25621` → 期望 `{"ok":true,"already":false,...}`、退出码 0；
   再跑一次同一条命令 → 期望 `"already":true`、PID 不变、退出码 0。
2. `bin\mcadb.cmd -s <serial> status` → 期望 JSON 里 `screen.name` 有值、退出码 0。
3. `bin\mcadb.cmd -s <serial> ui` → 期望 `widgets` 数组非空、退出码 0。
4. `bin\mcadb.cmd -s <serial> shot -o shot.png` → 期望 `saved: shot.png` 且文件是 PNG 头、退出码 0。
5. `bin\mcadb.cmd stop --project <工区>` → 期望 `{"ok":true,"stopped":<pid>}`、退出码 0，
   再 `stop` 一次 → 期望 `no launch record for ...`、退出码 1。

---

## 七、发现的既有问题（记下来，**没改**）

按工单要求「只搬家不修东西」，下面这些是拆分过程中读到的、明显不对但不属于搬家的东西，
一律保持原样：

1. **`Invoke-Api` 的 `$Method` 是死参数**（`common.ps1`）。函数签名是
   `Invoke-Api([string]$Method, [string]$Path, [string]$BodyJson)`，但函数体里从头到尾没用到
   `$Method`。现在的 POST 能work，是因为 `-H 'Content-Type: application/json' --data-binary @tmp`
   让 curl 隐式转成了 POST；一旦有人发「POST 但不带 body」，就会静默变成 GET。
2. **`control <非法值>` 先报「没有运行中的实例」而不是参数错误**（`cli.ps1`）。`control` 分支先
   `Resolve-Instance` 再校验 `ai|human`，所以无实例时退出码 2 而不是 1。第 3.1 节里
   `control-bad` 那条 `exit 2/2` 就是这个原因——两侧一致，属既有行为。
3. **`stop --port` 不匹配时的提示语有歧义**（`client.ps1`）。记录存在但端口对不上时，打印的是
   `no launch record for <project> (port <n>)`，读起来像「压根没有记录」，实际是「有记录但端口不符」。
4. **`Invoke-Launch` 里 `$client` 赋值后从未使用**（`client.ps1`）。`$client = [Process]::Start($psi)`
   的返回值没人读，无害，但会让读者以为后面要用它。
5. **两个 usage 的退出码说明不完整**。`Show-LaunchHelp` 只写了 `0 / 1 / 5`，但实现里还可能
   出现 `2`（`cli.ps1` 的 catch）和 `4`（已随槽逻辑删除，现在不会再出现）；`Show-Help` 的
   `0/1/2/3` 也没提 launch 的 `5`。属于文案与实现不一致，改了会动到 usage 文案，本轮明令不许动。

---

## 八、`.github/` 未改动

```
$ git diff --stat -- .github/
（空）
$ git status --short -- .github/
（空）
```

`.github/workflows/visual.yml` 未改动，五个 dispatch 输入名
（`scene` / `seed` / `prep_script` / `gate_script` / `timeout_minutes`）保持不变；
reusable workflow 的 `uses:` 形式与 tag 引用同样未动。本轮新增的自检脚本**没有**接进 CI，
理由就是这条约束。

---

## 九、怎么用

```bat
rem 入口完全不变，三个会话里的现有调用方式照旧
bin\mcadb.cmd --help
bin\mcadb.cmd devices
bin\mcadb.cmd launch --project . --port 25621
bin\mcadb.cmd stop --project .
```

改一处时的确认方式：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File bin/mcadb/selftest.ps1   # 期望 63/63 + exit 0
```

新增一个职责：在 `bin/mcadb/` 下加文件 → 加进 `main.ps1` 的 `$script:McadbModules` →
跑自检（M1 会盯着「清单里有、磁盘上没有」和「磁盘上有、清单里没有」两种漏）。
