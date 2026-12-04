# AI Scaffold（mc-ai-scaffold）

Minecraft 版 ADB（Android Debug Bridge）。一个 **可复用的 NeoForge 核心模组**：别的模组把功能注册进来，AI（或人）通过本地 HTTP 接口或游戏内 `/scaffold` 指令查状态、调函数、定时触发——像调试一个安卓应用一样调试 Minecraft 模组。

- **Minecraft** 1.21.1 / **NeoForge** 21.1.268 / **Java** 21
- mod id：`aiscaffold`
- 包名：`com.yumo233.aiscaffold`
- 作者：郁子酱社区（YuMo233）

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

## 许可证

本项目采用 **Business Source License 1.1**（BSL 1.1）。源码公开可见，但它**不是**一个开源许可证。

- **自动转开源**：每个版本的首次公开发布满 **四年** 后，该版本自动转为 **GPL-3.0-or-later**。
- **免费允许**：个人游玩（单人或在任何服务器上）、把本模组（原样或修改后）放进整合包／模组平台／公开服务器分发、以及为上述目的开发测试构建运行，全部免费，无需另外申请商业授权。整合包通过广告、捐赠、订阅或平台分成获得收入也不影响。
- **需要商业授权**：把本模组本身（或其修改版）作为单独的付费产品出售，或做成以本模组为主要价值的付费托管服务。

完整条款见 [LICENSE](LICENSE)。

## 状态

v1 骨架搭建中。
