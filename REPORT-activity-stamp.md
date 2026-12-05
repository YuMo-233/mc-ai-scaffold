# HTTP 活动时间戳报告（Item #85）

给 mcgate 递一个「这个实例到底还有没有人在用」的信号。全机只有一个视觉槽（`visual-1`），
抢到槽的人可能卡住、掉线、去干别的，窗口空放，后面的人只能等他的 hold 到期（默认 30–45 分钟）。
能判「有没有人在用」的唯一可靠信号是 **aiscaffold 的 HTTP 接口最近有没有被调用** —— `mcadb` CLI、`vapi.sh`、
工人脚本最终都打这个接口。

本单只做「记录最近一次请求时间」，回收槽的逻辑在 mcgate 侧，不在本仓库。

分支 `YuMo-233/activity-stamp`，PR 到 `main`。门禁见 `GATES.md` 的「HTTP 活动时间戳（G-ACT-1 ~ G-ACT-6，Item #85）」一节的
G-ACT-1 ~ G-ACT-6。

---

## 1. 改了哪些文件

| 文件 | 改动 |
|---|---|
| `src/main/java/com/yumo233/aiscaffold/http/ActivityStamp.java` | **新增**。活动戳的全部逻辑：路径、节流、写盘、读回、给 health 供字段 |
| `src/main/java/com/yumo233/aiscaffold/http/HttpApiServer.java` | 加 `activity` 字段；`handle()` 开头打戳；`health()` 末尾加两个字段；构造函数加一个包私有重载（注入时钟/临时目录用） |
| `src/test/java/com/yumo233/aiscaffold/http/ActivityStampTest.java` | **新增**。8 个用例，纯文件 + 假时钟，不启 MC |
| `build.gradle` | 加 JUnit 5（BOM 5.11.4）+ `useJUnitPlatform()`。这是本仓库第一个 `src/test` |
| `GATES.md` | 追加 G-ACT-1 ~ G-ACT-6 |
| `docs/debug_md/aiscaffold_debug.md` | `/api/health` 那行补两个新字段；§9 缺口加一条真机待验 |

没动的东西（任务要求「不要动」）：端口逻辑、`/api/control` 接管层三态、任何既有接口的返回结构与字段名。

## 2. 节流策略

```java
public static final String FILE_NAME = "aiscaffold-activity.txt";
public static final long ACTIVITY_WRITE_INTERVAL_MS = 5000L;
```

- 每个 HTTP 请求进 `HttpApiServer.handle()` 第一件事就是 `activity.touch()`，**包括 `/api/health` 自己** ——
  探活也是「有人在用」的证据。
- 到点条件：`lastWrittenMs == NEVER`（第一次）|| 时钟回拨（`now < last`，不然回拨后永远卡住）|| `now - last >= 5000`。
  不到点且文件还在 → 直接 return，一次 `stat` 都不多做（`Files.isRegularFile`）。
- **文件被人删了就立刻补写**：不到点但文件不存在，照样写。这样「有人手动清了文件」不会让信号空窗 5 秒。
- 判断与「记时刻」都在 `synchronized (this)` 里：HTTP 线程池 4 条线程，不加锁会在窗口边界同时写两次；
  写本身 5 秒最多一次，锁竞争可以忽略。
- `lastWrittenMs` 在**写之前**就置位：只读盘导致写失败时，不会退化成「每个请求都重试一次」。
- 写盘方式与 `InstanceRegistry` 一致：先写同目录 `aiscaffold-activity.txt.tmp`，再 `Files.move(REPLACE_EXISTING, ATOMIC_MOVE)`，
  `AtomicMoveNotSupportedException` 退化成普通覆盖。读的一方（mcgate / 人的 `cat`）永远看不到写了一半的空文件。

为什么节流（代码里也有注释）：脚本轮询 `mcadb` 一次几十个请求，不节流等于把磁盘写穿；而 mcgate 判「空放」的时间尺度是分钟，
5 秒的精度绰绰有余。

## 3. 健壮性

- 写文件任何 `IOException` / `RuntimeException` 都只 `LOGGER.warn` **一次**（`AtomicBoolean writeWarned`），
  之后静默 —— 每次请求刷一条 WARN 会把 `latest.log` 淹掉。
- `handle()` 里 `activity.touch()` 外层再 `catch (Throwable)` 兜一层：活动戳只是旁路信号，任何意外都不许影响响应、
  不许把 HTTP 线程打挂、更不许重启服务。
- `lastRequestMs()` 读失败（文件不存在 / 内容不是数字 / 空文件）一律返回 `0`，不抛。
- 游戏目录取 `FMLPaths.GAMEDIR.get()`（客户端和服务端都能用，**显式不用 `Minecraft.getInstance()`**，那玩意专服里是 null）；
  取不到（FML 没初始化）退化到当前工作目录并 warn 一次，宁可在奇怪的地方留个文件，也不能让 HTTP 服务起不来。
- 不做 flush / fsync / `FileChannel.force`：这信号晚几毫秒无所谓，不能让请求多等一次磁盘同步。

## 4. `/api/health` 的两个新字段

```json
{
  "ok": true, "mod": "aiscaffold", "version": "1.0.0", "port": 25566,
  "side": "client", "world": true, "client": true, "instance": "…", "functions": 61,
  "lastRequestMs": 1765000000123,
  "activityFile": "D:\\app\\.minecraft\\run\\aiscaffold-activity.txt"
}
```

只加字段，既有 9 个字段名字、顺序、类型一字不动。`lastRequestMs` 读不到给 `0`（JSON 里是数字，不是 null）。
`activityFile` 是 `Path#toAbsolutePath().normalize()` 的结果，直接给 mcgate 拿去 `stat`。

## 5. 单测覆盖（`ActivityStampTest`，8 个用例）

| 用例 | 盯的是 |
|---|---|
| `firstTouchWritesEpochMillis` | 首次调用写出文件；内容 `Long.parseLong` 能过；读回 == 写入值 |
| `secondTouchWithinWindowDoesNotRewrite` | 手改文件内容后，窗口内再 `touch()` 内容不变（`10_000 + 5000 - 1`） |
| `touchAfterWindowWritesAgain` | 恰好到 `10_000 + 5000` 就重写 |
| `missingFileReadsZero` | 文件不存在 → `lastRequestMs() == 0`，且 `touch()` 之前不会凭空建文件 |
| `unreadableContentReadsZero` | 内容 `"not-a-number"` → 读 0，不抛 |
| `unwritableDirectoryDoesNotThrow` | 拿一个普通文件当「目录」用（比 `chmod` 可靠，Windows 上 `chmod` 不生效），连打两次 `touch()` 都不抛 |
| `reinstatedFileIsWrittenImmediately` | 窗口没过但文件被删 → 下一次请求立刻补写 |
| `healthFieldsHaveExpectedKeysAndTypes` | `putHealthFields` 产出的 `lastRequestMs` 是 `Long`、`activityFile` 是绝对路径 `String`（G-ACT-3 的 CI 侧证据） |

时钟一律用 `AtomicLong` 假时钟注入（`ActivityStamp(Path, LongSupplier)`），目录一律 `@TempDir`，不碰真实 `run/`。

**没做的**：没有起真 `HttpServer` 打 `/api/health` 的集成测试 —— `health()` 里 `ScaffoldConfigView.current()` 依赖 FML 配置，
在纯 JVM 单测里跑不起来。所以 G-ACT-3 的端到端部分靠「读代码 + 手动 curl」那条 CHECK 兜，键名与类型由上面第 8 个用例在 CI 里守。

## 6. jar 与依赖（G-ACT-6）

JUnit 只挂 `testImplementation` / `testRuntimeOnly`，编译期与运行期都不进主 classpath；主代码只多了 `ActivityStamp.java`
一个类（无第三方 import）。CI 实测（最终 commit `aa91782`，run 47543852556 的「报告 jar 体积」步骤）：

| 指标 | `main`（4cec687） | 本分支 | 差 |
|---|---|---|---|
| `build/libs/aiscaffold-1.0.0.jar` 字节 | 197 136 | 200 934 | **+3 798（< 5 KB）** |
| 嵌套 `.jar` 条目（jarJar） | 0 | **0** | 0 |
| `.class` 条目 | 71 | 72 | +1（`ActivityStamp.class`，6 476 B） |

条目级 diff 只有三处：`+ ActivityStamp.class`、`HttpApiServer.class` 23 807 → 24 321 B、
`META-INF/neoforge.mods.toml` 2 352 → 2 607 B（`main` 上那个 jar 是更早一次构建留下的，模板展开后字节数不同）。
没有多出任何依赖类。

## 7. 门禁与 CI

CI 走 `.github/workflows/build.yml`（push + PR 触发，`ubuntu-latest`，JDK 21），流水线是
`./gradlew test --no-build-cache` → `./gradlew runData` → `./gradlew build` → 报告 jar 体积 → 上传 jar artifact。
**这是本仓库第一次真的跑单测** —— 之前工作流注释写的是「当前没有 src/test，test 以 NO-SOURCE 通过」，现已改掉。

- CI 运行（全绿，最终 commit `aa91782`）：<https://github.com/YuMo-233/mc-ai-scaffold/actions/runs/47543852556>（PR 触发）
  / <https://github.com/YuMo-233/mc-ai-scaffold/actions/runs/47543844957>（push 触发）
- 8 个用例在 CI 日志里逐个 `PASSED`；`BUILD SUCCESSFUL`（test / runData / build 三步都是）。

踩到的两个坑（都在本分支修掉了）：

1. **CI 第一次真跑单测就红**：`ActivityStamp` 的 `static LOGGER` 初始化时
   `NoClassDefFoundError: org/slf4j/LoggerFactory` —— NeoForge 的日志实现只在 `compileOnly`/开发运行时，
   `test` 运行时 classpath 上没有 slf4j。改成 `testImplementation 'org.slf4j:slf4j-api:2.0.16'` +
   `testRuntimeOnly 'org.slf4j:slf4j-simple:2.0.16'`（后者只为让 WARN 真能打出来）。
2. **jarJar 计数假阳性**：`unzip -l "$JAR" | grep -c '\.jar$'` 会把表头 `Archive: ….jar` 算成一条，
   报出「nested_jars=1」。改用 `unzip -Z1`（只列条目名）后是 0。

本地没有跑 `build` / `test` / `runClient`（按任务要求，非图形化验证一律走 CI；本机只有一个视觉槽，归协调者统一分配）。
G-ACT-3 的 curl 部分与 G-ACT-4 的落盘位置需要真机，本单未跑，已记进 `docs/debug_md/aiscaffold_debug.md` §9。
