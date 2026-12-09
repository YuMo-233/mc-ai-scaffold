# 截图「首帧横条黑带」排查报告

结论：**根因未确认，修复未做。** 当前云端基线下复现不出工单描述的现象；截图路径确有一个时序疑点，但没有证据把它与黑带连起来，不能当作根因。

## 工单口径

HUD/panel 开关后第一张截图出现横条黑带，要求根因修在截图路径本身，不许只调场景重拍参数。

## 已核实的云端事实

| run | 分支 / scaffold | 场景 | 结果 |
| --- | --- | --- | --- |
| 47799967241（#11，本次新跑的基线） | master + visual-v1 | worldbox/three-cities | 15 张全部 `attempt=1`，最低 `nonblack=0.999876`，零重拍 |
| 47788762596（#6） | YuMo-233/visual-thin-shell | worldbox/three-cities | 同上：15 张全 `attempt=1`，png-stats 数值与 #11 完全一致 |
| 47782289870（#5） | temp/visual-thin-shell（当时场景产物目录名 g168） | 同断言序列 | 仅 `02-city-and-army-ortho-clean.png` 重拍一次，最终 `attempt=2`、`nonblack=0.999876` |

- 「15 张每张第一帧都带黑带」在任何一轮已查 run 的 `resample.tsv` 里都没有对应记录。
- 对 #6 全部 28 张 PNG 做了逐行像素统计：没有任何一条整行暗行（单像素行内暗像素占比最高 2.8%），未见横条黑带证据。
- #5 唯一一次重拍：失败首帧已被重拍覆盖，无法回看其黑带形状；该帧是「切正交机位 + hud/panel off 后」的第一张，其余机位同序列零重拍。

## 截图路径时序疑点（疑点，不是已证根因）

`src/main/java/com/yumo233/aiscaffold/client/ScreenshotCapture.java:77-101`：请求入队后在**下一个** `RenderFrameEvent.Post` 立即读主渲染目标。若请求在一帧渲染中途入队，返回的是「请求之前已经开始渲染的那一帧」，不保证是请求之后完整渲染的新帧。请求线程（flow 线程）与渲染线程之间没有帧对齐，也没等任何稳定帧。

已排除的候选解释：

- 「HIGHEST 优先级（`AiscaffoldClient.java:42`）抢在 vanilla/AUI 绘制前读半帧」——不成立。NeoForge 21.1.268 补丁里 `Post` 在完整 `GameRenderer.render(...)` 之后；AUI 1.3.2 的 HUD 绘制在更早的 `RenderGuiEvent.Post`（`Client.java:222`），两者都在截图前完成。
- worldbox 在帧末 `Post` 补画内容——源码树里没有发现 `RenderFrameEvent` 的使用。
- AUI `RenderService` 每 tick 的模板缓冲 reconcile 会清主渲染目标（其注释描述为「全屏黑闪」），与「横条带」形态不同，且发生在 tick 而非截图时刻，未证实相关。

## 若继续排查需要的输入

1. 报案人那边仍能复现的**具体 run id + 场景**，或黑带截图原图（哪一行到哪一行、横贯还是局部）。
2. 若只在本机出现：本机复现时的 run 目录与 `client.log`。

## 建议的修复方向（未实施）

请求在下一个 `RenderFrameEvent.Pre` 武装、再于该帧 `Post` 截图，保证返回帧完整开始于请求之后；保留超时与排队语义，不加黑像素重拍。此方向只消除「拿早一帧」的时序疑点，与黑带的因果未证实，故本轮不动代码。
