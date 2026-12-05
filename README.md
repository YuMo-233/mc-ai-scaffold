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
- **游戏内指令**：`/scaffold list | call | state | schedule | cancel`，人在游戏里也能手动试。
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

AI 接管时鼠标有两处很烦的问题，这个模组用 mixin 从原版内部修掉了：

- **光标跳屏幕中央**：原版 `MouseHandler` 在抓/放指针时会把坐标写成窗口正中。接管时每帧都在抓了又放，
  于是光标一直在中央闪。现在抓放时会把坐标原样留住（连系统光标一起摆回去），人类自己开关背包也不跳。
- **AI 态背包里悬停提示赖着不走**：AI 把光标停在物品上，tooltip 和槽位高亮会一直亮着、挡住 AI 看界面。
  AI 态下这两样都不画，HUMAN 态（以及 AI 自己发起的注入操作期间）照旧。

配套两个调试接口，用来摆光标 / 读光标（**不做** AI 态限制 —— 人态也要能用，方便对照）：

```bash
# 读当前光标（GUI 坐标，已取整）、是否被窗口抓住、当前控制态
curl -s http://127.0.0.1:25599/api/input/cursor
# -> {"ok":true,"x":300,"y":300,"grabbed":false,"ai":true,"state":"ai"}

# 把光标移到 (300,300)，只移动、不点击；越界会被夹回窗口内
curl -s -X POST -H "Content-Type: application/json" \
     -d '{"x":300,"y":300}' http://127.0.0.1:25599/api/input/move
# -> {"ok":true,"x":300,"y":300,"grabbed":false,"ai":true,"state":"ai",
#     "requestedX":300,"requestedY":300,"clamped":false}
```

对应的函数名是 `client.cursor`（无参）与 `client.move`（参数 `x`、`y`），也能走 `/api/call` 调。
注意 `POST /api/input/move` 只管光标位置，要真的点一下请用 `/api/input/tap`。

## 许可证

本项目采用 **Apache License 2.0**，作者：郁子酱 (YuMo233)。完整条款见仓库根目录的 [`LICENSE`](LICENSE)。

- 可以自由使用、修改、再分发，包括商用，无需另行申请授权。
- 分发修改后的版本时，须保留许可证与版权声明，并注明你做了哪些改动（Apache 2.0 第 4 条）。
- 许可证不授予商标使用权，模组名称与标识不随代码一起授权。


## 状态

v1 骨架搭建中。
