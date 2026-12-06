# 开发者性能模组档（REPORT-perfmods）

把 yumoai 已经踩通的「开发环境默认带性能模组」搬到 AI Scaffold（`aiscaffold`）。
做法、坑、门禁全部照抄 yumoai 的 `docs/reports/perf-mods.md`；本文件只写**这个仓库不一样的地方**和**实测数字**。

## 一句话

`./gradlew runClient` 不带参数就带着 Sodium + FerriteCore + C2ME 跑；加 `-PnoPerfMods` 回到纯净环境。
发布 jar 与此无关：两档逐字节相同，`META-INF/jarjar/` 仍然是 0（本仓库刻意零依赖）。

## 怎么用

```bash
./gradlew runClient                # 带 Sodium + FerriteCore + C2ME
./gradlew runClient -PnoPerfMods   # 纯净环境，用来归因「是我们的 bug 还是优化模组的锅」
```

其他 `run*` 同理：

| 任务 | 默认档装什么 |
|---|---|
| `runClient` | Sodium + FerriteCore + C2ME |
| `runServer` / `runGameTestServer` / `runData` | FerriteCore + C2ME（**没有 Sodium**，它 `mods.toml` 里就是 client-only，进专用服务器会崩） |

## 技术路线

### 硬约束与落点

| 约束 | 落点 |
|---|---|
| 不进编译类路径 | 用 `clientAdditionalRuntimeClasspath` / `localRuntime`，**不用** `implementation`——我们的代码碰不到这些模组 |
| 不进发布 jar | **不用** `jarJar`。本仓库本来零依赖，这条同时也是 G5（jarjar 计数 0）的要求 |
| 两档 jar 与开关无关 | 依赖只挂在 run 任务的 classpath 上，`build` 产物不含任何模组条目（P1 实测） |
| 一键关掉 | `def perfModsEnabled = !project.hasProperty('noPerfMods')`，`-PnoPerfMods` 即短路 |
| 版本号不散落 | 全在 `gradle.properties` 的 `perf_*` 三条里 |

### 为什么分成两种配置（本次唯一非照抄不可的地方）

ModDevGradle 给每个 run 都生成一个 `<runName>AdditionalRuntimeClasspath`。这批 jar **只写进
`-DlegacyClassPath.file`**，不在 JVM 的 `-cp` 上；FML 的 `UserdevLocator` 只扫上下文类加载器的 classpath
（`DevEnvUtils.findFileSystemRootsOfFileOnClasspath`），所以扫不到它们。

唯一能自己跳出来的，是自带 `IModFileCandidateLocator` 的模组——Sodium 正是如此
（`net.caffeinemc.mods.sodium.service.SodiumServiceModLocator`，ServiceLoader 注册），
它能在 legacy classpath 里把自己捞出来。FerriteCore / C2ME 没有自带 locator，放这条路上日志里根本看不到它们。

所以：

- **Sodium → `clientAdditionalRuntimeClasspath`**（靠谱点就一条：它能自捞）
- **FerriteCore + C2ME → `localRuntime`**（本仓库 `build.gradle` 里本来就有
  `configurations { runtimeClasspath.extendsFrom localRuntime }`，无需新增；
  `localRuntime → sourceSet.runtimeClasspath → JavaExec 的真实 -cp → UserdevLocator 可见`）

先在 yumoai 上撞出来的结论，这里原样复用，实测有效（P2 两条日志对得上）。

### 发布 jar 为什么不会变

`implementation` 会把依赖带进编译与 `jarJar` 可能把它嵌进产物；我们两条都没用。
`clientAdditionalRuntimeClasspath` 与 `localRuntime` 只参与 run 任务的进程启动，`jar` 任务看不到它们。
P1 直接拿改动前 `main` 打出来的 jar 当基线做 `cmp`，三份完全一致。

## 三个模组的精确版本

| 模组 | 坐标 | 版本 | 端 |
|---|---|---|---|
| Sodium | `maven.modrinth:sodium` | `mc1.21.1-0.8.13-neoforge` | client |
| FerriteCore | `maven.modrinth:ferrite-core` | `7.0.3-neoforge` | 双端 |
| C2ME | `maven.modrinth:c2me-neoforge` | `0.4.0-alpha.0.124+1.21.1` | 双端 |

坐标走 `https://api.modrinth.com/maven`（`repositories` 里 `content { includeGroup 'maven.modrinth' }`，
只放行这一个 group，别让它把别的仓库都绕过去）。注意 artifact 名是 **`ferrite-core`**（带横杠），
写成 `ferritecore` 会 404。

## P1 — 纯净档与性能档打的 jar 逐字节相同

```text
基线（改动前 main，c0fb431）：aiscaffold-1.0.0.jar  185,425 B
                            sha256 68134ec44f671fe1ea47ed5f3d7758ee523ff0c1cd982efa429bb8c76402558f
构建前先 rm -rf src/generated/resources/.cache

./gradlew clean build             -> BUILD SUCCESSFUL   185,425 B  sha256 68134ec4…76402558f
./gradlew clean build -PnoPerfMods -> BUILD SUCCESSFUL  185,425 B  sha256 68134ec4…76402558f

cmp baseline.jar perf.jar  -> IDENTICAL
cmp perf.jar      pure.jar  -> IDENTICAL
cmp baseline.jar  pure.jar  -> IDENTICAL

unzip -l perf.jar | grep -c "META-INF/jarjar/"        -> 0
unzip -l perf.jar | grep -icE 'sodium|ferrite|c2me'   -> 0
```

依赖解析也对照过：

```text
./gradlew dependencies --configuration runtimeClasspath
  +--- maven.modrinth:ferrite-core:7.0.3-neoforge
  +--- maven.modrinth:c2me-neoforge:0.4.0-alpha.0.124+1.21.1
./gradlew dependencies --configuration runtimeClasspath -PnoPerfMods
  grep -icE 'modrinth|sodium|ferrite|c2me'  -> 0
./gradlew dependencies --configuration clientAdditionalRuntimeClasspath
  \--- maven.modrinth:sodium:mc1.21.1-0.8.13-neoforge (n)
```

Sodium 那行的 `(n)` 是 Gradle 的正常标记（该 configuration 不是可解析的产物名，也没人 `resolve` 它），
不代表依赖没配好——它会出现在 `-DlegacyClassPath.file` 里，P2 的客户端日志能证明。

### 一个会咬人的坑：`src/generated/resources/.cache`

`runData` 会生成**空目录** `src/generated/resources/.cache`，它会被当成一条目录条目打进 jar，
让 jar 体积变化（yumoai 那边 +92 字节，本仓库同样会出现）。P1 之前先
`rm -rf src/generated/resources/.cache`。空目录 git 不跟踪，所以这条坑不体现在 `git status` 上，
只有比 jar 尺寸时才会发现。

## P2 — 默认档读到三个模组；关掉后三个都没有

### 默认档：`./gradlew runClient --console=plain`

日志 2,100 行，`grep -cE 'ferritecore|c2me|sodium'` = **1,239**。Mod List **29 条**，关键三行：

```text
Concurrent Chunk Management Engine 0.4.0-alpha.0.124+1.21.1 (c2me)
Ferrite Core 7.0.3 (ferritecore)
Sodium 0.8.13+mc1.21.1 (sodium)
```

`Found valid mod file` 行也都在：

```text
Found valid mod file net.caffeinemc.sodium-neoforge-0.8.13+mc1.21.1-mod.jar with {sodium} mods - versions {0.8.13+mc1.21.1}
Found valid mod file ferrite-core-7.0.3-neoforge.jar with {ferritecore} mods - versions {7.0.3}
Found valid mod file c2me-neoforge-0.4.0-alpha.0.124+1.21.1.jar with {c2me} mods - versions {0.4.0-alpha.0.124+1.21.1}
```

从 `mc.mods` 接口看也一样：`count` = **29**，构成为 20 条 `c2me*` 子模块 +
`ferritecore 7.0.3` + `sodium 0.8.13+mc1.21.1` + 4 条 Forgified Fabric API
（`fabric_api_base` / `fabric_renderer_api_v1` / `fabric_block_view_api_v2` / `fabric_rendering_data_attachment_v1`，
Sodium 的传递依赖）+ `minecraft` / `neoforge` / `aiscaffold`。

### 纯净档：`./gradlew runClient -PnoPerfMods --console=plain`

日志 546 行，同一条 `grep -cE 'ferritecore|c2me|sodium'` = **0**。Mod List **3 条**：

```text
AI Scaffold 1.0.0 (aiscaffold)
Minecraft 1.21.1 (minecraft)
NeoForge 21.1.268 (neoforge)
```

`mc.mods` `count` = **3**，id 依次 `minecraft / aiscaffold / neoforge`。

默认档客户端日志里 `ERROR|Exception` 有 6 条，全是 Sodium 自己的兼容 mixin 找不到目标类
（`ca.spottedleaf.starlight.common.thread.SchedulingUtil`、`me.jellysquid.mods.sodium…SodiumGameOptionPages`、
`net.caffeinemc.sodium.config.user.UserConfigCategories`、`net.vulkanmod.config.option.Options` …），
**`WARN` 级、加载后自愈、不影响启动**；纯净档 0 条。要抄的人别被这 6 条吓退。

## P3 — `runData` 与 `runGameTestServer` 两档各跑一次，输出并列

### `runData`

| 档 | 耗时 | EXIT | `grep -cE 'ferritecore\|c2me'` | Mod List |
|---|---|---|---|---|
| 默认 | 15s | 0 | **669** | 24 条（含 `Ferrite Core 7.0.3` + `Concurrent Chunk Management Engine 0.4.0-alpha.0.124`，无 Sodium） |
| 纯净 | 13s | 0 | **0** | 3 条 |

### `runGameTestServer`

| 档 | 耗时 | EXIT | `grep -cE 'ferritecore\|c2me'` | 日志行数 | `No test functions were given!` |
|---|---|---|---|---|---|
| 默认 | 16s | 0 | **700** | 1,312 | 第 1278 行（1 条） |
| 纯净 | 14s | 0 | **0** | 418 | 第 384 行（1 条） |

那条 `java.lang.IllegalArgumentException: No test functions were given!`
（`net.minecraft.gametest.framework.GameTestServer.create(GameTestServer.java:78)`）**基线既有**——
本仓库没有任何 `@GameTest` 用例（`grep -rln "@GameTest\|GameTestHolder" src/main/java` 空），
两档各 1 条、`BUILD SUCCESSFUL`、EXIT=0。不是性能模组引起的，别顺手“修”。

顺带记一笔：`runGameTestServer`（专用服务端侧）日志里 Sodium 的 mixin 仍会尝试加载客户端类，
出现 `Attempted to load class net/minecraft/client/OptionInstance for invalid dist DEDICATED_SERVER`
这类 `RuntimeDistCleaner` 报错——这是 Sodium 装不装都会有的 mixin 探测行为（它自己也出现在纯净档的
NeoForge 侧 mixin 名单里），不影响服务端跑测试。

## P4 — 默认档客户端：世界 / 打字 / 界面

全部经本仓库自己的 HTTP 接口驱动（`POST /api/call`，体是 `{"name":"…","args":{…}}`），截图走 `/api/screen/shot`。

| 截图 | 抓到了什么 |
|---|---|
| `docs/debug_shots/perf-client-01-world.png` | `client.createWorld` 后进世界：天空/云/蘑菇/快捷栏/十字准星都在，画面正常（非黑非倒置），玩家 `(96.5, 133.0, -23.5)` creative |
| `docs/debug_shots/perf-client-02-typing.png` | `client.text "SODIUMOK"` 返回 `openedChat:true`；`client.ui` 显示 `ChatScreen$1` focused 且 `text:"SODIUMOK"`；截图里聊天栏确实有 `SODIUMOK` |
| `docs/debug_shots/perf-client-03-inventory.png` | `ENTER` 发送（聊天出现 `<Dev> SODIUMOK`）后按 `E`，`CreativeModeInventoryScreen` 打开、slot 有 Oak Log 等 |
| `docs/debug_shots/perf-client-04-sodium-video.png` | 设置 → 视频设置被 Sodium 接管：`net.caffeinemc.mods.sodium.client.gui.VideoSettingsScreen`，侧栏 `Sodium 0.8.13`、General/Quality/Performance/Advanced |
| `docs/debug_shots/pure-client-01-world.png` | 纯净档同场景进世界（存档 `scaffold-2`），画面正常 |
| `docs/debug_shots/pure-client-02-vanilla-video.png` | 纯净档视频设置是**原版** `net.minecraft.client.gui.screens.options.VideoSettingsScreen`，没有 Sodium 条目 |

两档的「视频设置」界面是同一操作路径下最直观的差别：默认档整页换成 Sodium UI，纯净档是原版那一列按钮。
这也是本仓库 P4 的特别之处——**不需要额外装取证工具**，`/api/screen/shot` 就在自己身上。

### 实测发现：Sodium 界面在 `client.ui` 里几乎看不出来

默认档在 Sodium 的 `VideoSettingsScreen` 上做 `client.ui`，只枚举到 **1 个** widget：

```json
{"screen":"net.caffeinemc.mods.sodium.client.gui.VideoSettingsScreen",
 "widgets":[{"type":"EditBox","id":"editbox.0","text":"","x":5,"y":6,"w":254,"h":20,"active":true}]}
```

Sodium 的选项页是自绘的，不走 vanilla 的 widget 树，所以 `client.ui` 拿不到那些行的坐标——
AI 要在这个界面里点具体某一项，只能靠截图 + `client.tap` 估坐标。这是本次实测出来的**能力边界**，
不是 bug，但调度方得知道。

## P5 — `/api/screen/shot` 返回非全黑 PNG

```text
curl -s --ssl-no-revoke -o shot.png http://127.0.0.1:25599/api/screen/shot
HTTP 200  272,325 B  854×480
平均 RGB [109.5, 117.9, 133.9]，非黑像素 404,137 / 409,920 = 98.6%
```

端口：`ScaffoldConfig.java:43` `defineInRange("port", 25599, 1, 65535)`，
优先级 `-Daiscaffold.port` > toml > 默认 25599。跑之前先 `curl -s http://127.0.0.1:25599/api/health`
等 `"ok":true` 再往下做，别在端口没起时反复试。

六张截图亮度对照（同一套 `PIL` 口径，看是否全黑）：

| 文件 | 尺寸 | 字节 | 平均 RGB | 非黑占比 |
|---|---|---|---|---|
| `perf-client-01-world.png` | 854×480 | 272,325 | [109.5, 117.9, 133.9] | 98.6% |
| `perf-client-02-typing.png` | 854×480 | 266,332 | [111.1, 119.7, 136.3] | 98.8% |
| `perf-client-03-inventory.png` | 854×480 | 163,721 | [75.2, 75.2, 75.4] | 97.9% |
| `perf-client-04-sodium-video.png` | 854×480 | 221,732 | [65.6, 70.6, 77.4] | 87.9% |
| `pure-client-01-world.png` | 854×480 | 224,602 | [106.9, 129.0, 139.4] | 98.2% |
| `pure-client-02-vanilla-video.png` | 854×480 | 199,400 | [74.1, 80.9, 83.1] | 93.3% |

## 这个档测不出来的东西

老实列，别把「没验」写成「应该没问题」：

1. **真实整合包环境**。本档只装 3 个模组。玩家实际环境是几十上百个模组、可能还叠光影和其他优化模组
   （Embeddium、ModernFix、BadOptimizations…）。Sodium 的 `mods.toml` 明确写着与 embeddium 不兼容，
   这类冲突本档一律测不出来。
2. **收益的量化**。没测 FPS、1% low、内存峰值、区块加载耗时。一是本机同时还有其他 worktree 的客户端/服务端在跑，
   抢 GPU 和桌面；二是这类数字要在固定场景、固定视距、固定存档下对比才有意义。
   本报告只证明「装上去不崩、加载得上」，**不证明变快**。
3. **C2ME 长时间跑图的边界**。C2ME 重写的是并发世界生成与区块 IO，它的问题（区块空洞、
   `ConcurrentModificationException`、生成结果与 vanilla 不一致）要在长时间、大范围跑图后才暴露。
   本次只进世界看一眼、开了个创造模式背包，没做长跑图、没做大范围新区块生成、没做存档兼容性回归。
4. **专用服务器真跑**。只验了 `runData` / `runGameTestServer` 的 classpath 与 Mod List，以及它们退出码为 0。
   **没有**真的 `runServer` 让多个玩家连进去；玩家加入/离开、跨维度传送、长时间在线都没测。
5. **C2ME 的 `notickvd` / `uncapvd` 分支**。这个仓库没有强制加载 / 自主视距的玩法，正常运行里这两个子模块
   几乎不触发——要看它们的真实行为，得在 worldbox 那边（1024 沙盘全盘强制加载）复测。本次没验。
6. **Sodium 与光影（Iris / ShaderPack）**。没装 Iris，没测光影开启后的渲染路径。
7. **客户端控制层的深度**。只用了 `client.text` / `client.key` / `client.tap`。
   没验：`client.swipe` 拖拽、鼠标滚轮长列表、GUI scale 换值（本次固定 2.0 / 界面 427×240）、
   窗口拉伸 / 全屏切换、多显示器、长按与连点节奏。Sodium 换的是渲染后端，理论上影响面很小，但没验就是没验。
8. **AI 接管层在性能档下没复验**。本次全程是 IDLE→AI 自动接管这条路径，**没点接管按钮**，
   没验 HUMAN 态、悬停高亮/音效、`/api/control` 往返、HUMAN 下 `400 human_control` 的整条链。
   overlay 按钮的定位与渲染在 Sodium 下没复看。这些是既有 G 门禁，不是本次改动引入，但同样没验。
9. **`bin/mcadb.cmd` 在性能档下没跑**。它只是 HTTP 客户端，理论上与渲染后端无关，本次没走一遍。
10. **Sodium 自绘界面与 `client.ui` 的兼容性**（见 P4 实测发现）。`client.ui` 在
    `VideoSettingsScreen` 上只给 1 个 widget，AI 无法枚举 Sodium 的控件坐标。**没验**用截图坐标盲点
    能否稳定点中某一项。
11. **CI**。`.github/workflows/build.yml` 只跑 `./gradlew build`（ubuntu-latest）。
    它天然不覆盖性能档，也不需要覆盖——两档 jar 逐字节相同（P1）。但要提醒：
    **任何只有在 `run*` 里才炸的问题，CI 永远抓不到**；反过来，性能档也不会给 CI 增加 Modrinth 依赖。
12. **macOS / Linux 客户端**。Sodium 的渲染后端、C2ME 的线程调度在不同平台行为不同，
    本次只在 Windows 11 + NVIDIA 的机器上跑过。
13. **C2ME 是 alpha 通道**。1.21.1 上它没有 release 版本，钉的是 `0.4.0-alpha.0.124`。
    alpha 意味着上游自己都不承诺稳定；它出问题时不该记到 AI Scaffold 头上——这也是 `-PnoPerfMods` 存在的意义。
14. **连开连关的稳定性**。没做「装模组情况下反复启动/关闭 10 次」的回归。本次是各档开关一次。
15. **`mc.mods` 的 `side` 字段**。`DiscoveryFunctions.java:91` 恒填 `"both"`，
    所以 Sodium 也被报成 `both`，尽管它 `mods.toml` 是 `CLIENT`。这是既有实现的选择，
    本次没有改（也不该由性能档来改），只记一笔，免得有人把「Sodium 显示 both」当成配置错了。

## 复现命令

```bash
# P1：两档 jar 逐字节对比
rm -rf src/generated/resources/.cache
./gradlew clean build --console=plain
cp build/libs/aiscaffold-1.0.0.jar /tmp/perf.jar
./gradlew clean build -PnoPerfMods --console=plain
cp build/libs/aiscaffold-1.0.0.jar /tmp/pure.jar
cmp /tmp/perf.jar /tmp/pure.jar && echo IDENTICAL
unzip -l /tmp/perf.jar | grep -c "META-INF/jarjar/"       # 0
unzip -l /tmp/perf.jar | grep -icE 'sodium|ferrite|c2me'   # 0

# 依赖解析对照
./gradlew dependencies --configuration runtimeClasspath --console=plain
./gradlew dependencies --configuration runtimeClasspath -PnoPerfMods --console=plain
./gradlew dependencies --configuration clientAdditionalRuntimeClasspath --console=plain

# P2：客户端两档
./gradlew runClient --console=plain              # Mod List 应含 Sodium / Ferrite Core / C2ME
./gradlew runClient -PnoPerfMods --console=plain # Mod List 应为 3 条

# P3：数据生成 / 游戏测试服两档
./gradlew runData --console=plain
./gradlew runData -PnoPerfMods --console=plain
./gradlew runGameTestServer --console=plain
./gradlew runGameTestServer -PnoPerfMods --console=plain

# P4 / P5：客户端要真的跑起来，先等 health
curl -s --ssl-no-revoke http://127.0.0.1:25599/api/health          # 直到 "ok":true
printf '{"name":"client.createWorld","args":{"seed":"12345","gamemode":"creative"}}' > /tmp/w.json
curl -s --ssl-no-revoke -X POST -H "Content-Type: application/json" \
     --data-binary @/tmp/w.json http://127.0.0.1:25599/api/call
curl -s --ssl-no-revoke -o shot.png http://127.0.0.1:25599/api/screen/shot
```

原始日志留在工作树的 `.tmp-perf/logs/`（未提交，已在 `.gitignore`）；
P1 的三份 jar 副本也留在 `.tmp-perf/`。截图在 `docs/debug_shots/`，同样不进 git。

## 改动清单

| 文件 | 改了什么 |
|---|---|
| `build.gradle` | `repositories` 加 Modrinth（`content { includeGroup 'maven.modrinth' }`，只放行这一个 group，插在 Aliyun 之后、`mavenCentral()` 之前）；`def perfModsEnabled = !project.hasProperty('noPerfMods')` 放在 `dependencies` 之前；`dependencies` 里按端分发（Sodium → `clientAdditionalRuntimeClasspath`，FerriteCore / C2ME → `localRuntime`）。**没有** `implementation`、**没有** `jarJar` |
| `gradle.properties` | 末尾加 `perf_sodium_version` / `perf_ferritecore_version` / `perf_c2me_version`，附 Modrinth 取版本接口的注释 |
| `GATES.md` | 末尾新增「开发性能模组档（P1–P5）」一节：两档实测数字、P4/P5 的本仓库特化用法、`.cache` 坑、复跑命令 |
| `.gitignore` | 加 `.tmp-perf/`（本地日志/jar 副本）与 `docs/debug_shots/`（门禁截图，不进版本库） |

没动：`docs/adr/`、`CONTEXT.md`、`docs/debug_md/`、`src/` 的任何代码。