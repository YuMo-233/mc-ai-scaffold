# 云端拍图（visual-shot）

无显卡机器上拍 Minecraft 画面的 reusable workflow：ubuntu-latest + Xvfb + Mesa llvmpipe
起一个开发态客户端，通过本模组的 HTTP 接口摆场景、拍 PNG、出统计数字。
本机 visual 槽只留给人眼观感、手感调参、合并前真机终验。

## 调用方长什么样

```yaml
name: visual
on:
  workflow_dispatch:
    inputs:
      seed:
        type: string
        default: '20261206'

jobs:
  shot:
    uses: YuMo-233/mc-ai-scaffold/.github/workflows/visual-shot.yml@visual-v1
    with:
      scene: worldbox/g168
      scenario: ci/visual/scenario/worldbox/three-cities.sh
      prep_script: ci/visual/prep-yumoai.sh
      seed: ${{ inputs.seed }}
```

- 版本一律写 `@<tag>`（如 `visual-v1`），不写 `@main`；workflow 内部取工具脚本也用同一个 ref。
- 工具脚本只从 `ci-visual/` 引用，**不要拷进调用方仓库**（拷进去就会多份漂移）。
- 产物目录由 workflow 固定为 `ci-visual-out/<scene>/`，调用方只给 `scene`，不许自己指路径。

## 输入

| 输入 | 必填 | 默认 | 说明 |
|---|---|---|---|
| `scene` | 是 | — | 场景名，也是产物目录名 |
| `scenario` | 是 | — | 场景脚本（调用方仓库内），负责摆场景与拍照 |
| `prep_script` | 否 | 空 | 准备脚本：发布本地 Maven 工件、抄 `options.txt` 等 |
| `gate_script` | 否 | 空 | 判据脚本；非 0 退出即判本次失败 |
| `scenario_args` | 否 | 空 | 传给场景脚本的参数 |
| `seed` | 否 | 空 | 世界种子，透传为 `VB_WORLD_SEED` |
| `java_version` | 否 | `21` | JDK 大版本，换 MC 版本时由调用方指定 |
| `mc_major` | 否 | `1.21` | 决定 `headless.sh` 装哪套系统包 |
| `build_task` | 否 | `build` | 调用方项目的构建任务 |
| `run_client_task` | 否 | `runClient` | 起客户端的 gradle 任务 |
| `client_args` | 否 | 空 | 额外程序参数；**别传窗口尺寸**（MDG 的 `--args` 会覆盖入口参数） |
| `cold` | 否 | `false` | 跳过 Gradle 缓存恢复，量冷启动耗时 |
| `artifact_name` | 否 | `visual-<仓库名>-<run_number>` | 产物名 |
| `timeout_minutes` | 否 | `45` | job 超时 |
| `scaffold_ref` | 否 | `visual-v1` | 工具层版本（开发期可指分支） |

## 场景脚本可用的环境与函数

`lib.sh`（`ci-visual/.github/visual/lib.sh`）提供：

- 目录：`VB_OUT_DIR`、`VB_SHOT_DIR`、`VB_RUN_DIR`、`VB_TIMING_FILE`；
- HTTP：`vb_get` / `vb_post` / `vb_call` / `vb_cmd`（client.command）/ `vb_server_cmd`（`mc.runCommand`）/ `vb_shot <file>` / `vb_wait_client`；
- 计时：`vb_mark <name>`（`t0` / `env_end` / `build_start` / `build_end` / `client_start` / `client_ready` / `shoot_end` / `teardown_end`）。

服务端指令一律走 `vb_server_cmd`：`/api/clientcommand` 只在客户端指令表找不到时才转发服务端，
只要根节点在客户端也注册过（NeoForge 会把两张表并给补全），就永远到不了服务端。

## 拿产物

```sh
gh run download <run-id> -n visual-<仓库名>-<run-number> -D ci-visual-out
```

里面是 `shots/*.png`、`timing.txt`、`png-stats.txt`、`client.log`。
**图只存盘，不要用 Read 回看**（会话会被图片撑爆）；看数字。

## 新项目接入

1. 复制上面的薄壳 workflow，改 `uses` 的版本、`scene`、`scenario`。
2. 写自己的场景脚本；把本机 `run/options.txt` 抄一份（云端缺键会用内置默认值回填，像素一比就假红）。
3. 手动跑一次，artifact 里应有 PNG + `png-stats.txt` + `timing.txt`，把第一轮
   `unique_colors / nonblack_ratio / mean_brightness` 记成该项目基线。

同技术栈（NeoForge 1.21 + MDG）半天能出第一张云图；不同加载器或 MC 版本另做一次 spike。

## 边开发边接入

每加一个画面特性，同一个 PR 里加一条场景（固定种子 / 固定机位 / 干净帧 + 结构判据），跑一次出基线。
云端独有渲染差异设 30 分钟排查上限，超时就记「云端已知差异」改结构判据或留本机，
**不为软件渲染改产品渲染**。

## 云端与本机窗口槽的关系

reusable workflow 在 job 级设了 `JAVA_TOOL_OPTIONS=-Daiscaffold.gateGuard=off`：
mcgate 的 visual 槽是单机概念，云端 runner 上没有 owner.txt，aiscaffold 的 GateGuard
会让 mod 加载直接失败（后续连锁报 `Mod with id c2me_client_uncapvd not found in ModList`，
那是果不是因，先往前翻第一条 `Mod loading failures have occurred`）。本机调试不走这条
workflow，窗口槽纪律不变。

## 本机跑同一套脚本的两个坑（Windows / Git Bash）

1. **调 Windows python 必须 `cygpath -w` 转路径**。Git Bash 里脚本位置是 `/c/...` 形式，
   Windows 版 python 打不开，`frame_nonblack` 会恒返回 0——表现是「每张图都黑带、重拍 3 次
   仍失败」，重拍机制形同虚设。场景脚本已做处理（有 cygpath 就转，云端没有 cygpath 走原样），
   自己写新脚本时照这个做。
2. **本机要显式指 `VB_RUN_LOG`**（例如 `build/visual-client-local.log`）。不指的话脚本去读默认的
   `build/visual-client.log`，名牌诊断一行都看不到，「等名牌画稳定」会空等满 180 秒才继续。
   本机客户端 stdout 是 GBK，读中文日志先 `iconv -f GBK -t UTF-8`。
