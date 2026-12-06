# 工单：mcgate 槽记录加固（幽灵窗口堵漏）

仓库：`D:/app/mc-ai-scaffold`（main，已含 PR #5）
改动文件只允许：`bin/mcgate.ps1`、`bin/mcadb.cmd`、`bin/mcgate-selftest.ps1`、`README.md`、`GATES.md`。不动 Java，不动 `worldbox`，不动任何 `run/` 目录。
分支：另开 `YuMo/mcgate-slot-integrity`（不要碰 `YuMo/mcgate-vendored`，PR #6 正在用它）。
验收：本机假根 `MCGATE_ROOT=<临时目录>` 跑 `bin/mcgate-selftest.ps1` 全过；真机项等 visual 槽空出后跑（别去抢别人的窗口）。

## 背景（为什么做）

2026-12-06 深夜到 12-07 凌晨，主人反复看到「窗口开着但完全没人在操作」。实测现场：

```
mcgate status  ->  [visual-1] BUSY holder=nameplate-hd pid=2472 remaining=1503s client=not-recorded
                     mc clients running: 0
owner.txt      ->  holder=nameplate-hd / kind=visual / pid=2472 / start=...Z / deadline=...Z
                     rundir= / clientpid= / idlecheck=0
真实客户端     ->  PID 27520 java, 窗口 "Minecraft NeoForge* 1.21.1", 监听 25631
                     工作区 小游戏mod/geoduck, 已进世界在渲染
launch record  ->  gate=false, gateHolder=nameplate-hd
```

即：槽被人用 `mcgate acquire --holder X --kind visual --no-idle-check`（没给 `--run-dir`）拿到，客户端用
`mcadb launch --no-gate --gate-holder X` 起的。槽里 `rundir` 空、`clientpid` 空 → 门完全瞎：

1. 没有活动戳可读 → idle 回收（4 分钟）**根本不可能触发**，只能等 40 分钟 deadline；
2. 不知道客户端 PID → 回收时杀不到进程，deadline 一到只删 owner.txt，窗口照样开着；
3. 下一个人看到空槽又起第二个客户端 = 主人说的「多开一个没人操作的窗口」。

## 要做的六件事

### 1. `--no-idle-check` 不再是默认逃生门（mcgate acquire）

现在 visual 槽缺 `--run-dir` 会 exit 1，但可以 `--no-idle-check` 静默降级，只打一条 WARNING 就发槽。
这是上面那个现场的来源：工人 run-dir 对不上就绕过去了，留下一个门管不了的槽。

- 保留 `--no-idle-check`（有时确实需要），但**必须**同时要求显式确认值
  `--accept-blind-slot`（或 `--force-blind-slot`），缺了它就 exit 1，提示写清楚后果
  「visual 槽不带 rundir 时 idle 回收与客户端回收都失效，窗口会一直挂到 deadline」。
- 只 WARNING 不发槽这条路删掉：visual + 无 rundir + 没有确认值 → exit 1。
- `idlecheck="0"` 时 owner.txt 里**额外写** `blind=1`（沿用现有已知字段白名单机制加一个键），
  让 status / verify / selftest 都能识别。

### 2. `mcgate attach` 自己补 rundir（不再依赖调用方给对）

现在 `attach --holder X --client-pid 27520` 会写 clientpid，但 `rundir` 还是空，
后续 `Get-SlotClients` 找不到客户端、`release` 的 `Get-SlotClients` 也会空。

- 给 `attach` 加 `--run-dir <path>`（可省）。给了就写进 owner 的 `rundir`（规范化：统一斜杠、
  去尾部反斜杠、去首尾引号，用现有 `ConvertTo-NormPath` 那套比较口径）。
- 没给 `--run-dir` 时，从客户端进程命令行反查 `--gameDir`/`-Dfml.gameDir`/`--assetsDir`
  （现有 `Get-SlotClients` 附近已有按命令行匹配客户端的先例，抽一个共用函数复用）。
- 反查失败时打一条 `WARN: slot holder=X has clientpid but no rundir; idle reclaim will stay off`，
  并且 owner 里写 `rundir=unknown`（不要留空字符串，空串和「没写」无法区分）。

### 3. `mcadb launch --no-gate` 的 attach 失败要终止，不是警告

`bin/mcadb.cmd` 里 attach 失败只 `Err 'warn: mcgate attach failed: ...'`，客户端已经起来了，
于是留下一个门不认识的窗口。这是最直接的漏点。

- attach 失败 → 打印清楚原因，**立刻把刚起好的客户端停掉**（复用 mcadb 现有的 stop 逻辑，
  至少 `Stop-Process -Id $clientPid`），然后 exit 非 0。不要留给用户一个野生窗口。
- 例外：如果 attach 失败原因只是「holder 不持槽」（verify 已经过了才走到 attach 的除外），
  仍然终止 —— 规则不变，attach 不上就不算起成功。
- 客户端还没 ready 之前就失败（例如 health 一直不通）保持现状即可。

### 4. status 显式暴露「持槽但看不见客户端」

`mcgate status` 对 `clientpid` 为空、或进程已死、或 `rundir` 为空的槽显示
`client=UNATTACHED (rundir unknown; idle reclaim off)`，而不是当前的 `client=not-recorded` 一句带过。
`--json` 里加同名字段。

### 5. `mcgate verify` 能表达「持槽但不安全」

现在 verify 只看 holder 有没有槽，是布尔。加 `--strict`（或默认加一段说明）：
当 kind=visual 且（`clientpid` 空 或 `rundir` 为空）时，
非 strict 返回现有 OK + 一行提示 `slot is blind: no clientpid/rundir, idle reclaim off`；
strict 下返回非 0 并在文本里写 `UNSAFE`。`mcadb --no-gate` 的 `Invoke-GateVerify` 改走 strict。

### 6. selftest 补用例

在 `bin/mcgate-selftest.ps1` 加至少：

- `N10` visual 无 rundir 且无确认值 → acquire exit 1
- `N11` visual 无 rundir + 确认值 → acquire 成功，`idlecheck=0`、`blind=1`
- `N12` attach 给 `--run-dir` → owner 的 rundir 落盘，status 显示该 run dir
- `N13` attach 不给 `--run-dir` 但有真客户端进程 → 从命令行反查到 gameDir 并写回
- `N14` attach 失败（假 holder）→ mcadb `--no-gate` 路径 exit 非 0，且客户端进程被停掉（用假 PID 桩验证）
- `N15` verify strict：盲槽返回非 0

## 不要做

- 不改 4 分钟空闲回收、不改 BootGraceMin（那是 Item 85 定下的，主人拍的板）。
- 不自动杀「别人」的客户端：只杀自己这次刚起、且登记失败的那一个。
- 不碰 `D:/app/小游戏mod/run`（25602）、不碰任何真机窗口。

## 交付

- PR 到 `YuMo-233/mc-ai-scaffold`，标题写「槽记录加固：盲槽要显式确认、attach 失败即停、status 暴露 UNATTACHED」。
- PR 描述里放：改动清单、selftest 输出（`OK xx/xx checks passed (n/n test groups)`）、
  假根验证的实际命令与输出、真机项写「未跑（等 visual 槽）」。
- 你 owns 这个 PR：CI 绿、review 意见处理完再交，别半路停。
