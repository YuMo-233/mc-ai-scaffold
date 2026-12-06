# 窗口坑位 vendored（mcgate）交付报告

分支 `YuMo-233/mcgate-vendored`。改动文件：`bin/mcgate.ps1`、`bin/mcgate.cmd`（从验证机原样搬入，只改三处）、
`bin/mcgate-selftest.ps1`（新增）、`bin/mcadb.cmd`（`Find-Mcgate` 优先级）、`.gitignore`（bin 例外）、
`.gitattributes`（`*.cmd text eol=crlf`）、`GATES.md`（新增 V 组）、`README.md`（新增「坑位（机器级窗口锁）」）、
`docs/reports/mcgate-vendored.md`（本文件）、`.github/workflows/build.yml`（新增 `windows-selftest` job）。
**没有动任何 Java 代码**，也没动验证机上 `C:/Users/Administrator/.orca/bots/bot/bin/` 里的那份 `mcgate.*`。

## 一、为什么 vendored

`mcgate` 之前只活在验证机的 `~/.orca/bots/bot/bin/` 下，靠手工放脚本 + 配 `MCGATE_CMD` 才能用。搬进仓库后
「clone 下来 `bin\mcgate.cmd status` 就能跑」：状态目录默认落在 `%LOCALAPPDATA%\mc-dev-gate`，换机器不用配。

## 二、搬入时只允许改的三处

### 1. 根目录解析（`bin/mcgate.ps1` 16–26 行）

优先级：环境变量 `MCGATE_ROOT` → 老机器上已有的 `<用户目录>\.mc-dev-gate`（兼容，沿用旧目录不搬家）→ 否则
`%LOCALAPPDATA%\mc-dev-gate`（回退 `%USERPROFILE%\AppData\Local`）。全脚本里只剩 `18` 行一处旧绝对路径，
就是这条兼容检测。

### 2. 槽数可调（`param` + `Get-SlotNames`）

`--visual-slots N`（默认 1）、`--headless-slots N`（默认 2）；`Get-SlotNames` 按 `for ($i=1; $i -le $n; $i++)`
生成 `visual-1..N` / `headless-1..N`，`$n < 1` 时钳到 1（关不掉槽，防误配置把唯一坑位锁死）。

### 3. 帮助文本

`--help` 补了 `gate root` 的落盘说明和两条槽数开关，原「窗口/无头槽」行加上槽数提示。

`bin/mcgate.cmd` 是 5 行的 `%~dp0` 包装，逐字节未改，只统一成 CRLF（见第七节的坑）。

## 三、mcadb 同目录优先

`bin/mcadb.cmd` 的 `Find-Mcgate` 在最高优先级插入「同目录」候选：

```powershell
if (-not [string]::IsNullOrWhiteSpace($env:MCADB_SELF_DIR)) {
    foreach ($name in @('mcgate.cmd', 'mcgate')) {
        $cands += (Join-Path $env:MCADB_SELF_DIR $name)
    }
}
```

`MCADB_SELF_DIR` 在引导段用 `set "MCADB_SELF_DIR=%~dp0"` 传入（正文抽到 `%TEMP%` 后 `$PSScriptRoot` 不再是仓库，所以必须靠引导段传）。
完整优先级：同目录 → `--gate` → `MCGATE_CMD` → `%APPDATA%\aiscaffold\mcadb.json` 的 `gate` → `PATH`。
退出码与其它逻辑一行未动。

## 四、自检 `bin/mcgate-selftest.ps1`

用临时假根（`$env:MCGATE_ROOT` 指向 `%TEMP%\mcgate-selftest-<随机>`，`finally` 里还原并删除），共 38 条断言、6 组：

| 组 | 断言点 |
| --- | --- |
| T1 | acquire 后 `status` 显示 `[visual-1] BUSY` 且 `remaining>0`；`--visual-slots 2` / `--headless-slots 3` / `--headless-slots 0` 的槽数与钳位；help 提到 gate root 与两条槽数开关；release |
| T2 | 无活动戳且未超 `--boot-grace-min` 不回收（9 分钟旧客户端 + 10 分钟宽限）；`--idle-min 0` 关闭空闲回收 |
| T3 | 无活动戳超 `--boot-grace-min` 被 IDLE 回收；`--idle-min 0` 时槽保留 |
| T4 | 新鲜活动戳（`<run-dir>/aiscaffold-activity.txt`，毫秒内）槽保留，`status` 出现 `idle=<n>s (reclaim at 240s)` |
| T5 | `renew` 延 deadline；未知 holder `renew` 退出 1 且输出 `nothing renewed`；`release` 成功；重复 release 输出 `nothing released` |
| T6 | 坏 `--run-dir`（`C:\aiscaffold bad<dir>`，能过 cmd 包装）acquire/status/release 全程不崩；NUL 字符注入 `owner.txt` 强制造 `WARN   unreadable rundir=`，不误 IDLE |

退出码：`0` = 全过，`1` = 有失败（失败会打印哪条没过、期望与实际输出）。CI 用 Windows PowerShell 5.1 跑同一套。

## 五、CI

`.github/workflows/build.yml` 新增 `windows-selftest`（`runs-on: windows-latest`，单步
`powershell -NoProfile -ExecutionPolicy Bypass -File bin/mcgate-selftest.ps1`），Linux job 一行未动。

## 六、验收实跑

| 门禁 | 实跑结果 |
| --- | --- |
| G-V1 | `powershell -NoProfile -ExecutionPolicy Bypass -File bin/mcgate-selftest.ps1` 退出码 **0**，`mcgate selftest: OK 38/38 checks passed (6/6 test groups)`；日志里 `mc-dev-gate`（真实根目录）出现 **0** 次 |
| G-V2 | 把 `bin/` 复制成 `.tmp-gv2/bin`（仓库与本机 gate 都从 PATH 去掉，`MCGATE_CMD` 清空，`MCGATE_ROOT` 指副本根）：副本 `mcgate.cmd status` 退出 0 且 `gate root` 指向副本；副本 `mcadb.cmd launch --project <副本bin> --timeout 5` 报 `mcgate acquire 失败（退出码 1）: STUB-SIBLING-HIT`（副本里的桩被调用，证明同目录优先）；换回真 `mcgate.cmd` 后 status 退出 0 |
| G-V3 | `grep -nF 'C:\Users\Administrator' bin/mcgate.ps1 bin/mcadb.cmd` 只剩 1 处：`bin/mcgate.ps1:18:$legacyRoot = "C:\Users\Administrator\.mc-dev-gate"` |
| G-V4 | `head -c 3 bin/mcgate.ps1` = `ef bb bf`（UTF-8 BOM） |
| G-V5 | 回归 15/15：`--help` / `launch --help`（含 `--gate <path>`、`--keep-gate`）/ `stop --help`、无启动记录 `stop` 退出 1 且 `no launch record`、写 `run/.mcadb-launch.json`（PID 活着但不是客户端）后 `stop` 输出 `stale launch record removed`、记录删除、非客户端进程没被杀、槽已还、再 `stop` 退出 1 |
| G-V6 | `./gradlew build` 输出 `BUILD SUCCESSFUL in 6s`（`7 actionable tasks: 4 executed, 3 from cache`） |
| G-V7 | PR #4 checks 全绿：`windows-selftest` pass 23s（push）/ 29s（PR），`build` pass 1m1s / 49s（run 47624327989、47624372161） |

## 七、搬脚本时踩的三个坑（都已修，写在这防复发）

1. **`.cmd` 必须 CRLF**：cmd 按字节偏移重读自身文件，LF 尾会把 PowerShell 尾巴错位当批处理执行，症状是
   `'-Mcgate' is not recognized`。20 次里有 1 次偶发。`.gitattributes` 加 `*.cmd text eol=crlf` 后 20 次 0 失败。
2. **引导段不能出现非 ASCII，且注释里不能重复 `###PSCODE###`**：抽取脚本取第一次出现的标记，注释里写一遍就会
   在正文之前截断，把 cmd 引导行当 PowerShell 解析，报一串 `Missing '(' after 'if'`。注释已改成纯 ASCII 且不写
   标记全名；全仓只有 1 处真标记（`bin/mcadb.cmd:34`）。
3. **PowerShell 5.1 与 7 对非法路径判定不同**：`<`/`|`/`"` 让 `Test-Path` 抛 `路径中具有非法字符。`，7.7 只返回
   False；超长路径 5.1 抛、7 返回 False。T6 因此分两半：能过 cmd 包装的带空格坏路径走 acquire/status/release 不崩，
   NUL 字符走 WARN 分支（两版都会抛，判定一致）。
   另：PS 5.1 里原生命令的 stderr 会变成 `ErrorRecord`，`$ErrorActionPreference='Stop'` 会把 harness 直接终止，
   调 `mcadb` 的命令必须临时降到 `Continue`。

## 八、留给监工 / 没做的

- 真机窗口类门禁（真开一个客户端占槽、`already:true` 的重复 launch、真窗口下 10 分钟宽限回收）需要真窗口，按工单不要求
  工人跑；自检覆盖了状态机与文件读写，但没覆盖 `Get-McClientCount` 的 CIM 扫描。
- 验证机 `.orca/bots/bot/bin/` 下的 `mcgate.*` 未改（合并后是否改成转发由监工决定）。
