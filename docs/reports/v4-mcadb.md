# AI Scaffold v4 实现报告：mcadb 命令行客户端

- **项目**：`mc-ai-scaffold`，分支 `YuMo-233/mojarra`
- **交付物**：`bin/mcadb.cmd`（单文件，13150 字节，302 行）
- **形态**：Windows 单文件 polyglot —— ASCII 的 cmd 引导段（1036 字节）+ `###PSCODE###` 标记 + UTF-8（写临时文件时补 BOM）的 PowerShell 尾段；HTTP 走系统自带 `curl.exe`。零构建、零依赖、零新增 jar 条目。
- **范围**：只做客户端调用。**不改 HTTP API 本体**，只读注册表找实例、转 HTTP、打印或存文件。

---

## 一、门禁结论总表

| 门禁 | 内容 | 结论 | 证据 |
|---|---|---|---|
| G27 | `devices` 列实例；`call mc.getBlock` 通 | ✅ PASS | §三 |
| G28 | 实例选择：0 / 1 / 多 三种 | ✅ PASS | §四 |
| G29 | `shot -o` 存 PNG；接管往返 | ✅ PASS | §五 |
| G30 | 双击可用、中文不乱码、帮助可读（人工） | ✅ PASS | §六 |

---

## 二、设计与实现要点

### 2.1 单文件 polyglot 结构

`bin/mcadb.cmd` 整文件为 **UTF-8 无 BOM + CRLF**（无 BOM 是硬要求：带 BOM 的 `.cmd` 会让 cmd 把首行当命令报错；cmd 段必须纯 ASCII，否则 cmd 解析乱码）。

- **cmd 引导段**（前 1036 字节，纯 ASCII）：`chcp 65001` 切 UTF-8 控制台 → 用一段 `powershell -Command` 读自身文件（按 UTF-8）、定位 `###PSCODE###` 标记、把标记之后的文本以「带 BOM 的 UTF-8」写到 `%TEMP%\mcadb_<随机>.ps1` → 再 `powershell -File` 跑该临时脚本并传入 `%*` → 透传退出码并删除临时脚本。
- **为何必须 `-File`**：若把参数直接拼进 `-Command`，cmd 下未加引号的 JSON（如 `{"x":0,"y":64,"z":0}`）会被 PowerShell 当 token 重新解析，报 `Unexpected token ':0'` / `A positional parameter cannot be found`。走 `-File` 后 JSON 原样作为单个 `$args` 元素传入。
- **为何写带 BOM 的临时脚本**：PowerShell 5.1 读无 BOM 的 `.ps1` 会按 ANSI/GBK 解码，中文变豆腐。引导段用 `[Text.Encoding]::UTF8` 显式读、`UTF8Encoding($true)` 写出，规避之。
- **标记不自匹配**：cmd 段写 `set "MK=###PS""CODE###"`、PowerShell 段写 `$m='###PS'+'CODE###'`，空中拼接，`IndexOf` 不会提前命中。

### 2.2 退出码

| 码 | 含义 | 触发点 |
|---|---|---|
| 0 | 成功 | 正常返回；`devices` 空注册表也返回 0 |
| 1 | 参数错误 | 多实例未给 `-s`、`-s` 未命中、未知子命令、缺参数、`control` 非法状态 |
| 2 | 连不上 | 注册表为空（非 devices）、`curl` 非 0 退出（连接被拒等） |
| 3 | 服务端 `ok:false` | 函数调用失败、`human_control` 等 |

### 2.3 实例选择

读注册表 `instances.json`（默认 `%APPDATA%\aiscaffold\instances.json`，可用环境变量 `AISCAFFOLD_HOME` 覆盖；该值应为直接含 `instances.json` 的目录，对齐服务端 `-Daiscaffold.home` 语义）。

- 0 个：`devices` 打印「没有运行中的实例」退出 0；其它子命令退出 2。
- 1 个：省略 `-s` 自动选用。
- ≥2 个且未给 `-s`：报「检测到多个实例，请用 -s <id> 指定」并列出全部候选，退出 1。
- `-s <id>` 精确匹配 `id`，未命中则报「找不到实例: <id>」并列出候选，退出 1。

### 2.4 HTTP 通路

- 一律 `http://127.0.0.1:<port>`，不对外暴露。
- GET：`status`→`/api/state`、`functions`→`/api/functions`、`ui`→`/api/screen/ui`、`control`（读）→`/api/control`。
- POST：`call`→`/api/call`（体 `{"name":...,"args":{...}}`）、`command`→`/api/clientcommand`（体 `{"command":"..."}`）、`control <state>`→`/api/control`（体 `{"state":"..."}`）。
- 截图 `shot`→GET `/api/screen/shot`，二进制：给 `-o` 存文件，否则原样写 stdout（不混入任何文本）。
- 请求体写入 UTF-8 无 BOM 临时文件后经 `curl --data-binary @file` 发送，规避命令行参数编码问题；服务端按 UTF-8 解码。
- 可选 token：环境变量 `AISCAFFOLD_TOKEN` 或 `-t`，走 `X-Scaffold-Token` 头；为空则免鉴权。

### 2.5 编码与显示

- 脚本开头 `chcp 65001` + `[Console]::OutputEncoding = UTF8`，中文（帮助、`候选`、`检测到多个实例`、`AI 操作中 · 点击接管`、函数描述等）均正常显示，无豆腐。
- JSON 打印经 `ConvertTo-Json` 美化后，用正则把 `\uXXXX` 还原为真实字符（PowerShell 5.1 默认会把非 ASCII 转义），保证中文可读且不改动数值。

---

## 三、G27 实测

```
$ bin/mcadb.cmd devices
ID                       PORT   SIDE         WORLD                    PLAYER
Dev                      25599  integrated   scaffold-2               Dev
exit=0

$ bin/mcadb.cmd call mc.getBlock '{"x":0,"y":64,"z":0}'
{
    "ok":  true,
    "result":  {
                   "block":  "minecraft:stone",
                   "properties":  {

                                  },
                   "biome":  "minecraft:wooded_badlands"
               }
}
exit=0
```

结论：`devices` 表头与当前实例（id `Dev`、port `25599`）齐全；`call` 返回 `"ok": true` 且带 `block` 字段，退出码 0。

---

## 四、G28 实测

`(a)` 空注册表：

```
$ AISCAFFOLD_HOME=.tmp-g28-empty bin/mcadb.cmd devices
没有运行中的实例
exit=0
```

`(b)` 单实例省略 `-s`：

```
$ bin/mcadb.cmd status        # 只有一个真实实例 Dev
ok=True
exit=0
```

`(c)` 伪造两实例（alpha:25601 / beta:25602）不给 `-s`：

```
$ AISCAFFOLD_HOME=.tmp-g28-two bin/mcadb.cmd devices
ID                       PORT   SIDE         WORLD                    PLAYER
alpha                    25601  client       w1                       Alice
beta                     25602  client       w2                       Bob

$ AISCAFFOLD_HOME=.tmp-g28-two bin/mcadb.cmd status
检测到多个实例，请用 -s <id> 指定
候选:
  alpha  (port=25601, side=client)
  beta  (port=25602, side=client)
exit=1
```

`(c+)` 加 `-s alpha`（该端口无监听）：

```
$ AISCAFFOLD_HOME=.tmp-g28-two bin/mcadb.cmd -s alpha status
mcadb: 连不上 http://127.0.0.1:25601/api/state (curl 退出码 7)
exit=2
```

结论：0 / 1 / 多 三种分支与退出码 0 / 0 / 1 / 2 全部符合预期。

---

## 五、G29 实测

```
$ bin/mcadb.cmd shot -o a.png
saved: a.png
exit=0
# a.png 字节数 932506，前 4 字节 89504e47（PNG 魔数）

$ bin/mcadb.cmd control human
{ "ok": true, "state": "human", ... }            # exit=0
$ bin/mcadb.cmd control
# read_state=human

$ bin/mcadb.cmd call client.tap '{"x":10,"y":10}'
{
    "ok":  false,
    "error":  "human_control"
}
exit=3

$ bin/mcadb.cmd control ai
{ "ok": true, "state": "ai", ... }               # exit=0
```

结论：截图落盘为合法 PNG；`control human` 后读回 `human`，HUMAN 态下 `client.tap` 返回 `ok:false` / `human_control` 且退出码 3；`control ai` 复位成功。

---

## 六、G30 实测（人工项）

- `bin/mcadb.cmd -h` 帮助正常输出 8 个子命令与退出码说明，中文标题/用法无豆腐、无问号乱码，退出码 0。
- 无参双击（等价无参运行）：先打印帮助再 `pause` 停留，窗口不秒关；引导段纯 ASCII、`chcp 65001` 已就位，双击可直接运行。
- 旁证：`functions` 返回 28 个函数、`control` 的 `label` 显示「AI 操作中 · 点击接管」，中文均正确渲染。

---

## 七、复跑方法

门禁正文见 `GATES.md` 的「mcadb 命令行客户端（bin/mcadb.cmd）」段（G27–G30）。要点：

1. 先起一个客户端实例（`./gradlew runClient`），门禁默认针对唯一实例省略 `-s`。
2. G28 的多/空实例用环境变量 `AISCAFFOLD_HOME` 指向伪造注册表目录（相对路径即可，CLI 进程继承当前目录）；两实例的 `instances.json` 见门禁正文。
3. G29 的截图文件用 4 字节魔数 `89 50 4E 47` 判 PNG。
4. G30 为人工项：双击 `bin/mcadb.cmd` 或跑 `-h`，肉眼确认中文与帮助可读。

---

## 八、边界与已知限制

- 只连 `127.0.0.1`；不提供远程/跨机访问。
- 只做客户端调用，不改 HTTP API、不做 REPL/补全/插件，`bin/` 不进 jar（`mods.toml`、jarmod 均不涉及）。
- `devices` 显示注册表里的全部条目（服务端 `/api/instances` 会额外过滤已死 pid，CLI 侧不重复过滤，便于排障时看到残留记录；连到死实例会以退出码 2 明确报错）。
- 从 Git Bash 调用时，`command` 子命令里以 `/` 开头的指令（如 `/worldbox hud off`）会被 MSYS 路径转换改写，需 `MSYS2_ARG_CONV_EXCL='*'` 或改用 cmd.exe 调用；从 cmd.exe / 双击运行无此问题。
- 跨平台（Linux/macOS）后续可换单文件 Java（`java bin/mcadb.java`，JDK 21）实现，本版先交付 Windows 形态。
