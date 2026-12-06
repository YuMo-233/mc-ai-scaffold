# AI Scaffold v3 报告：`@ScaffoldExpose` 注解自动挂函数（#50）

- **项目**：`mc-ai-scaffold`（GitHub `YuMo-233/mc-ai-scaffold`）
- **mod id**：`aiscaffold` · 包名 `com.yumo233.aiscaffold` · MC 1.21.1 · NeoForge 21.1.268 · Java 21
- **依赖**：仍然零新增；jar 内 `META-INF/jarjar/` = 0；`dependencies {}` 依旧全注释。
- **实测端口**：客户端 / 服务端一律 `-Daiscaffold.port=25601`（25599、25565 被 worldbox-m1 占着）。

---

## 一、门禁结论总表

| 门禁 | 内容 | 结论 | 证据 |
|---|---|---|---|
| G41 | `@ScaffoldExpose` 方法自动变成 `aiscaffold.exposeProbe` 且能调 | ✅ PASS（服务端 + 客户端各测一遍） | §三-1 |
| G42 | 注解函数可被 `ScaffoldApi.register` 手动覆盖，启动不炸 | ✅ PASS（选「后注册覆盖」语义） | §三-2 |
| G43 | 没注解的 public static 方法不进函数表 | ✅ PASS | §三-3 |
| G44 | 非静态的注解方法被拒绝、有 WARN、不构造实例 | ✅ PASS | §三-4 |
| G45 | 加注解层不回归（build + runData + G1–G44） | ✅ PASS | §二、§四 |

---

## 二、build / runData

`./gradlew build --console=plain` 末 20 行与 `./gradlew runData` 末 10 行同 `docs/reports/v2-discovery.md` §二（同一轮，均 `BUILD SUCCESSFUL`，build 1s / runData 12s，exit=0）。jar：`build/libs/aiscaffold-1.0.0.jar`，185517 字节，`META-INF/jarjar/` 计数 0。

---

## 三、门禁实测

### 三-1 G41 注解方法自动挂上并可调用

启动日志（服务端 `runServer`，`run/logs/latest.log`）：

```
[07:06:18] [modloading-worker-0/WARN] [AI Scaffold/]: [AI Scaffold] com.yumo233.aiscaffold.ScaffoldSelfTest.annotatedInstanceProbe 不是 static，@ScaffoldExpose 拒绝非静态方法（不替你构造实例），已跳过
[07:06:18] [modloading-worker-0/INFO] [AI Scaffold/]: [AI Scaffold] 已挂载注解函数 aiscaffold.overrideProbe（来自 com.yumo233.aiscaffold.ScaffoldSelfTest.overrideProbe，scope=server，1 个参数）
[07:06:18] [modloading-worker-0/INFO] [AI Scaffold/]: [AI Scaffold] 已挂载注解函数 aiscaffold.exposeProbe（来自 com.yumo233.aiscaffold.ScaffoldSelfTest.exposeProbe，scope=server，1 个参数）
[07:06:18] [modloading-worker-0/INFO] [AI Scaffold/]: [AI Scaffold] @ScaffoldExpose 扫描完成：挂载 2 个，跳过 1 个，用时 14 ms
```

客户端（`runClient`）同一套日志，`scope=client`：

```
[06:59:15] [Worker-Main-4/INFO] [AI Scaffold/]: [AI Scaffold] 已挂载注解函数 aiscaffold.exposeProbe（来自 com.yumo233.aiscaffold.ScaffoldSelfTest.exposeProbe，scope=client，1 个参数）
[06:59:15] [Worker-Main-4/WARN] [AI Scaffold/]: [AI Scaffold] com.yumo233.aiscaffold.ScaffoldSelfTest.annotatedInstanceProbe 不是 static，@ScaffoldExpose 拒绝非静态方法（不替你构造实例），已跳过
[06:59:15] [Worker-Main-4/INFO] [AI Scaffold/]: [AI Scaffold] @ScaffoldExpose 扫描完成：挂载 2 个，跳过 1 个，用时 15 ms
```

`/api/functions` 里带 `"exposed":true` 的只有 `aiscaffold.exposeProbe`，schema 用的是**真实参数名**：

```
params: [{"name":"tag","type":"string","required":true}]
```

调用（服务端）：

```
$ curl -s -X POST http://127.0.0.1:25601/api/call -H "Content-Type: application/json" -d '{"name":"aiscaffold.exposeProbe","args":{"tag":"hello"}}'
{"ok":true,"result":{"tag":"hello","n":1}}

$ curl -s -X POST .../api/call -d '{"fn":"aiscaffold.exposeProbe","args":{"tag":"hello"}}'      # 别名写法同样可用
{"ok":true,"result":{"tag":"hello","n":1}}
```

客户端（标题界面，`world=false`）：

```
G41: {"ok": true, "result": {"tag": "client", "n": 1}}
```

### 三-2 G42 手动注册覆盖注解挂载

`ScaffoldSelfTest.overrideProbe` 有 `@ScaffoldExpose(name="overrideProbe")`，`ScaffoldSelfTest.registerManualOverrides()` 在扫描**之后**（`FMLLoadCompleteEvent` 里 `ExposeScanner.scan(); ScaffoldSelfTest.registerManualOverrides();`）用 `ScaffoldApi.register` 注册同名函数。

- 启动**没有** `function already registered` 异常；
- 日志：`aiscaffold.overrideProbe 已由 @ScaffoldExpose 挂载，被手动注册覆盖`；
- `/api/functions` 里 `aiscaffold.overrideProbe` **不带** `"exposed":true`（说明它现在是手动注册的那条），且只有一条；
- 调用返回手动注册的 lambda 结果：

```
$ curl -s -X POST .../api/call -d '{"name":"aiscaffold.overrideProbe","args":{"tag":"x"}}'
{"ok":true,"result":{"from":"manual","tag":"x"}}
```

**语义选择（工单要求二选一写明）：选「后注册的覆盖前一个」。** `FunctionRegistry.register` 改为先 `putIfAbsent`，只有当已存在的那条**不是**注解挂载的（`!previous.exposed()`）才抛 `IllegalArgumentException("function already registered: " + name)`；注解挂载的那条可以被手动注册替换掉，同时打一行 DEBUG 说明。这样既保留了原有的「重复注册内置函数会报错」保护（v1 就靠它抓到过一次双注册），又给了「注解只是兜底、手动注册优先」的表达力。

### 三-3 G43 没注解的方法不出现

`ScaffoldSelfTest.unannotatedProbe(String tag)` 是 `public static`、无注解：

```
$ curl -s http://127.0.0.1:25601/api/functions | grep unannotatedProbe   -> 无输出
客户端: G43 unannotatedProbe 出现: False
```

### 三-4 G44 非静态注解方法被拒绝

`ScaffoldSelfTest.annotatedInstanceProbe(String tag)` 带注解但**不是** static：

```
WARN ... com.yumo233.aiscaffold.ScaffoldSelfTest.annotatedInstanceProbe 不是 static，@ScaffoldExpose 拒绝非静态方法（不替你构造实例），已跳过
函数表: aiscaffold.annotatedInstanceProbe 出现: False
```

绝不 `new` 实例：`ExposeScanner` 里 `Modifier.isStatic(method.getModifiers())` 不满足就直接 WARN + 跳过。

### 三-5 G45 不回归

`./gradlew build` ✅、`./gradlew runData` ✅、G1–G44 全绿（G1–G31 见 `docs/reports/v1-implementation.md`，G32–G40 见 `docs/reports/v2-discovery.md`）。函数数：服务端 16（12 `mc.*` + 2 发现层 + 2 注解），客户端 28（14 `mc.*` + 12 `client.*` + 2 注解）。

---

## 四、实现要点（含踩过的坑）

新文件：

- `api/ScaffoldExpose.java`：`@Retention(RUNTIME) @Target(METHOD)`，成员 `name()`、`description()`、`side()`（嵌套 `enum Side { BOTH, SERVER, CLIENT }`，默认 `BOTH`）。
- `core/ExposeScanner.java`：启动期一次性扫描（`AtomicBoolean DONE`），被 `AiScaffoldMod` 的 `FMLLoadCompleteEvent` 调一次，`ScaffoldServer.startHttpIfNeeded()` 里再调一次兜底（幂等）。

关键实现点与 API 事实：

1. **数据源**：`ModList.get().getAllScanData()` → `ModFileScanData.getAnnotations()`（`ModFileScanData` 在 `net.neoforged.neoforgespi.language`，不是 `.locating`）。`AnnotationData` 是 record：`AnnotationData(Type annotationType, ElementType targetType, Type clazz, String memberName, Map<String,Object> annotationData)`；`annotationType().getClassName()` 是注解全名，与 `ScaffoldExpose.class.getName()` 字符串比对。
2. **`memberName()` 是方法描述符**，不是方法名：实测拿到的是 `exposeProbe(Ljava/lang/String;)Ljava/util/Map;`，必须先截到 `(` 之前。只看方法名会导致重载匹配错，`getDeclaredMethod(name)` 只匹配零参重载（这个坑让第一版「全部找不到」，日志写的是「不存在（可能编译产物过期）」）。
3. **`SecureJar` 在 21.x 没有 `getClassLoader()`**：拿不到每个模组独立的类加载器。归属改用 `IModFile.findResource(className.replace('.','/') + ".class")` + `Files.exists` 逐个模组问；类加载统一 `Class.forName(className, false, ExposeScanner.class.getClassLoader())`（NeoForge 所有模组共用 TransformingClassLoader，够用）。
4. **参数名要靠 `-parameters`**：`build.gradle` 的 `tasks.withType(JavaCompile).configureEach` 里加了 `options.compilerArgs << '-parameters'`，否则反射拿到的参数名全是 `arg0`，schema 就成了 `{"name":"arg0"}`，调用时必须传 `{"arg0":...}`。有了它，`ScaffoldSelfTest.exposeProbe(String tag)` 直接暴露成 `name:"tag"`。没开 `-parameters` 的第三方模组仍然走 `arg0/arg1` 兜底。
5. **参数白名单**：`int/long/double/float/boolean/String` 及其包装类、`List`、`Map`；`float` 归到 `ParamType.DOUBLE`，调用时再窄化。其它类型（自定义类、数组等）跳过并 WARN，不做深度序列化。
6. **取值按 schema 名，不按下标**：`args.get(params.get(i).name())`。按下标取 `arg0` 会在参数改名为 `tag` 后取不到值（第一版就这么错过）。
7. **线程与超时**：`Scope.SERVER` 且当前不在服务端线程时，包 `ScaffoldServer.callOnServerThread(callable, 5)`，超时返回 `{"ok":false,"error":"timeout"}`。`Callable.call()` 只能抛 `Exception` 而 `MethodHandle.invokeWithArguments` 抛 `Throwable`，所以用 `AtomicReference<Throwable>` 接着，回到本线程再 rethrow，否则编译报「未报告的异常错误 Throwable」。
8. **异常只回类名 + message**：`InvocationTargetException` 取 `cause.getClass().getName() + ": " + cause.getMessage()`，不吐栈。
9. **返回值 JSON 化**：Map / Iterable / 数组递归转 JSON，其它 `String.valueOf`；返回 `Map.of(...)` 时天然就是 JSON 对象。
10. **不缓存反射结果**：每次调用现查 `Method`，符合工单要求（v1 不追求那点性能）。
11. **不新增存储**：扫描结果直接进 `FunctionRegistry`，`exposed=true` 只是 record 里多一个分量，`/api/functions` 只在 `exposed` 为 true 时多输出一个 `"exposed":true` 字段——**其它函数的 JSON 一个字节都没变**（G40/G45 靠这个保证）。

### 本轮修的真问题

1. **G42 客户端 `no world loaded`**：`ScaffoldSelfTest.registerManualOverrides()` 原本用 4 参的 `ScaffoldApi.register(name, desc, params, lambda)`，而 lambda 的 `ScaffoldFunction.scope()` 默认是 `Scope.SERVER`，把注解挂载时的 `CLIENT` scope 覆盖掉了，于是客户端调用在无世界时被"必须服务端线程"挡下。改成 5 参重载 `ScaffoldApi.register(String,String,List<Param>,ScaffoldFunction,Scope)`，scope 取 `FMLEnvironment.dist.isClient() ? Scope.CLIENT : Scope.SERVER`。复测客户端返回 `{"ok":true,"result":{"from":"manual","tag":"c"}}`。
2. **`FunctionRegistry` 没有任何 logger**：加 `private static final Logger LOGGER = LoggerFactory.getLogger("AI Scaffold")`（与全模组的 logger 名一致）。
3. **`RegisteredFunction` 需要暴露标记**：record 从 7 个分量扩到 8 个（末位 `boolean exposed`），`registerExposed(...)` 独立入口写 `exposed=true`，`toMap()` 里 `if (exposed) map.put("exposed", true)`。

---

## 五、改动清单

新增：

- `src/main/java/com/yumo233/aiscaffold/api/ScaffoldExpose.java`
- `src/main/java/com/yumo233/aiscaffold/core/ExposeScanner.java`
- `src/main/java/com/yumo233/aiscaffold/ScaffoldSelfTest.java`（G41–G44 的探针：`exposeProbe`、`overrideProbe`、`unannotatedProbe`、`annotatedInstanceProbe`、`registerManualOverrides()`）

修改：

- `core/FunctionRegistry.java`：`RegisteredFunction` + `exposed`、`registerExposed(...)`、覆盖语义、logger
- `core/ScaffoldServer.java`：`hasWorld()` / `isServerThread()`；`startHttpIfNeeded()` 里 `ExposeScanner.scan()` 兜底
- `AiScaffoldMod.java`：`modEventBus.addListener(this::onLoadComplete)` → `ExposeScanner.scan(); ScaffoldSelfTest.registerManualOverrides();`
- `build.gradle`：`options.compilerArgs << '-parameters'`（未触碰 repositories 重定向块）
- `GATES.md`：追加 G41–G45