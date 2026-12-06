# 报告：AI 接管时的鼠标修复（mouse-takeover）

分支 `YuMo/mouse-takeover-fix`（PR #2），基线 `4aca8b2`（`main` 上 PR #1 合并后的 HEAD）。
验证实例：端口 25622，窗口槽 `visual-1`（`mcgate acquire --holder mouse-fix --kind visual --hold 40`）。

一句话：AI 接管时的两个鼠标毛病都是从原版内部用 mixin 修的，没改任何原版语义（抓指针/放指针、
`setScreen`、`missTime`、`ignoreFirstMove` 全按原样走），另外新增 `GET /api/input/cursor` 与
`POST /api/input/move` 两个调试端点。G-M1 ~ G-M9 全绿，原门禁 G1–G16 无回退。

## 1. 两条缺陷的根因

### 缺陷 1：光标跳屏幕正中央

原版 `net/minecraft/client/MouseHandler.java` 两条路径都把坐标写死成窗口正中：

```java
// MouseHandler.java:369 grabMouse()
if (minecraft.isWindowActive()) {
    if (!mouseGrabbed) {
        KeyMapping.setAll();
        mouseGrabbed = true;
        xpos = screenWidth / 2.0;      // 写死正中
        ypos = screenHeight / 2.0;
        InputConstants.grabOrReleaseMouse(window, 212995 /* GLFW_CURSOR_DISABLED */, xpos, ypos);
        minecraft.setScreen(null);
        missTime = 10000;
        ignoreFirstMove = true;
    }
}

// MouseHandler.java:387 releaseMouse()
if (mouseGrabbed) {
    mouseGrabbed = false;
    xpos = screenWidth / 2.0;          // 写死正中
    ypos = screenHeight / 2.0;
    InputConstants.grabOrReleaseMouse(window, 212993 /* GLFW_CURSOR_NORMAL */, xpos, ypos);
}
```

`InputConstants.grabOrReleaseMouse`（`InputConstants.java:203`）是**先** `glfwSetCursorPos(window, xPos, yPos)`
**再** `glfwSetInputMode(window, GLFW_CURSOR, cursorValue)`：

```java
GLFW.glfwSetCursorPos(window, xPos, yPos);
GLFW.glfwSetInputMode(window, 208897 /* GLFW_CURSOR */, cursorValue);
```

所以不光字段被改，**系统光标真的被挪到中间**再显示出来——这就是那一下闪烁。

`AiControl` 原来的 `releaseMouseIfGrabbed()` / `grabMouseIfIdle()` 直接调这两个方法，而 `onClientTick`
每 tick 又补一次，于是闪烁被放大成「一直在跳」。另外 NeoForge 21.1.268 的 `ScreenEvent` / `InputEvent`
**没有**任何能改写这两步的事件，只能进 mixin。

### 缺陷 2：AI 态下悬停 tooltip 赖着不走

`net/minecraft/client/gui/screens/inventory/AbstractContainerScreen.java`：

```java
// render() 里遍历槽位的循环
this.hoveredSlot = slot;                                        // :153
this.renderSlotHighlight(guiGraphics, slot, mouseX, mouseY, partialTick);  // :154

// :211 唯一调用点，只有一处
protected void renderSlotHighlight(GuiGraphics guiGraphics, Slot slot, int mouseX, int mouseY, float partialTick) {
    if (slot.isHighlightable()) {
        renderSlotHighlight(guiGraphics, slot.x, slot.y, 0, getSlotColor(slot.index));
    }
}

// :217
protected void renderTooltip(GuiGraphics guiGraphics, int x, int y) {
    if (this.menu.getCarried().isEmpty() && this.hoveredSlot != null && this.hoveredSlot.hasItem()) {
        ItemStack itemstack = this.hoveredSlot.getItem();
        guiGraphics.renderTooltip(this.font, this.getTooltipFromContainerItem(itemstack), ...);
    }
}
```

`ScreenEvent` / `InputEvent` 里既没有「鼠标移动」也没有「悬停」事件，原版这两步是每帧无条件画的，
所以同样只能 mixin。

创造模式物品栏里还有两处**不走** `AbstractContainerScreen.renderTooltip` 的提示，得单独拦：

```java
// CreativeModeInventoryScreen.java:786  悬停垃圾桶槽
guiGraphics.renderTooltip(this.font, TRASH_SLOT_TOOLTIP, mouseX, mouseY);
// CreativeModeInventoryScreen.java:907  checkTabHovering 里悬停页签
guiGraphics.renderTooltip(this.font, creativeModeTab.getDisplayName(), mouseX, mouseY);
```

两处都落到同一个重载 `GuiGraphics.renderTooltip(Font, Component, int, int)`（`GuiGraphics.java:1411`）。

## 2. 改法

| 文件 | 作用 |
| --- | --- |
| `src/main/resources/aiscaffold.mixins.json` | mixin 配置，`client` 段三个 mixin |
| `src/main/templates/META-INF/neoforge.mods.toml` | 加 `[[mixins]] config="aiscaffold.mixins.json"` |
| `build.gradle` | `compileOnly` 声明 sponge-mixin（见 §2.4） |
| `client/MouseFocusRules.java` | 纯逻辑：光标保留策略、AI 态判定、坐标夹取 |
| `client/MouseCursorTarget.java` | 普通接口，给 `/api/input/move` 用（不把 mixin 包暴露给业务代码） |
| `mixin/MouseHandlerMixin.java` | 缺陷 1：抓/放指针时保留光标位置 |
| `mixin/AbstractContainerScreenMixin.java` | 缺陷 2：吞 `renderTooltip` / `renderSlotHighlight` |
| `mixin/GuiGraphicsTooltipMixin.java` | 缺陷 2 补漏：创造模式页签名与垃圾桶提示 |
| `client/CursorControl.java` | 两个新端点的实现 |
| `client/ClientFunctions.java` | 注册 `client.cursor` / `client.move` |
| `http/HttpApiServer.java` | 注册 `/api/input/cursor`、`/api/input/move` |
| `src/test/java/.../client/MouseFocusRulesTest.java` | 9 个纯逻辑单测（G-M3） |
| `GATES.md`、`README.md` | 门禁与文档（G-M9） |

### 2.1 缺陷 1：不记「进方法时的坐标」，记「光标看得见时的最后坐标」

第一版实现是「`grabMouse`/`releaseMouse` 进方法时把 `xpos/ypos` 存起来，方法返回前放回去」。
**真机上不好使**（红线实测）：

- 抓指针期间 GLFW 报的是**以正中为原点的虚拟坐标**，`onMove` 每帧都在改 `xpos/ypos`，
  一路往正中方向跑；等 `releaseMouse` 去读，读到的已经是正中（`(427.0, 240.0)`，窗口 854×480）。
- 日志里 `releaseMouse 跑完，光标留在 (427.0, 240.0)` 就是这么来的——还原「成功」了，但还原的是正中。

所以改成单独维护一个「光标看得见时的最后位置」（`aiscaffold$visibleX/Y` + `aiscaffold$hasVisiblePosition`）：

```java
// onMove 返回时：指针没被抓着才算「看得见」
@Inject(method = "onMove", at = @At("RETURN"))
private void aiscaffold$trackVisiblePosition(long windowPointer, double movedX, double movedY, CallbackInfo ci) {
    if (this.mouseGrabbed) return;
    this.aiscaffold$rememberVisiblePosition(this.xpos, this.ypos);
}
```

`/api/input/move` 也走同一个记账（`MouseCursorTarget.aiscaffold$setCursorPosition`）。抓/放指针返回时：

```java
@Unique
private void aiscaffold$restoreVisiblePosition(String method) {
    Window window = this.minecraft.getWindow();
    double[] preserved = MouseFocusRules.preserved(this.aiscaffold$hasVisiblePosition,
            this.aiscaffold$visibleX, this.aiscaffold$visibleY,
            window == null ? 0 : window.getScreenWidth(),
            window == null ? 0 : window.getScreenHeight());
    this.xpos = preserved[0];
    this.ypos = preserved[1];
    boolean cursorVisible = aiscaffold$isCursorModeNormal(window);
    if (cursorVisible) {
        this.aiscaffold$applyGlfwCursor(preserved[0], preserved[1]);   // 系统光标一起摆回去
    }
    aiscaffold$logger.info("{} 跑完，光标留在 ({}, {})（{}；vanilla 原本会写正中）", method, preserved[0], preserved[1],
            cursorVisible ? "系统光标可见，已一并摆回" : "系统光标隐藏中，只还原坐标字段");
}
```

几个刻意的取舍：

- **不改 `mouseGrabbed` 的含义、不换掉 `grabOrReleaseMouse` 的调用**，只改坐标；`@At("RETURN")` 在
  原版整段逻辑跑完之后动手，等于「vanilla 照常写正中，我们再摆回来」。没有替换整个方法实现。
- 只在**系统光标可见**时才 `glfwSetCursorPos`：`releaseMouse` 的时候 `grabOrReleaseMouse` 已经把 mode
  切回 `GLFW_CURSOR_NORMAL`，摆得动；`grabMouse` 的时候光标已被隐藏，多调一次没意义（也可能被驱动忽略），
  字段还原仍然做了，这样 `xpos()/ypos()` 读出来是对的。
- **不会把视角带歪**：相机只吃 `accumulatedDX/DY`（相邻两次回调的差），不吃 `xpos/ypos` 绝对值；
  `grabMouse` 里 `ignoreFirstMove = true` 还会把抓取后的第一次回调吞掉。
- 窗口尺寸没拿到 / 从没记过位置 / 记的位置越界或非有限数时，一律回落到正中（`MouseFocusRules.preserved`），
  等于最坏情况退回原版行为。

### 2.2 真机踩到的坑：`grabMouse` 会递归

`MouseHandler.grabMouse()` 内部调 `Minecraft.setScreen(null)`，而 `Minecraft.setScreen(null)` 又调
`this.mouseHandler.grabMouse()`——递归第二趟进来时 `mouseGrabbed` 已经是 `true`，第一版实现用一个布尔
`wasGrabbed` 记状态，被第二趟覆盖成 `true`，外层 `RETURN` 于是 `if (wasGrabbed) return;` 整段跳过。

真机日志里「`grabMouse` 的还原日志一条都没有」就是这么回事。改成 **进栈深度 + 最外层快照**：

```java
@Inject(method = "grabMouse", at = @At("HEAD"))
private void aiscaffold$captureBeforeGrab(CallbackInfo ci) {
    if (this.aiscaffold$grabDepth == 0) {          // 只认最外层
        this.aiscaffold$grabWasGrabbed = this.mouseGrabbed;
    }
    this.aiscaffold$grabDepth++;
}

@Inject(method = "grabMouse", at = @At("RETURN"))
private void aiscaffold$restoreAfterGrab(CallbackInfo ci) {
    if (this.aiscaffold$grabDepth > 0) this.aiscaffold$grabDepth--;
    if (this.aiscaffold$grabDepth != 0 || this.aiscaffold$grabWasGrabbed) return;
    this.aiscaffold$restoreVisiblePosition("grabMouse");
}
```

`releaseMouse` 不会递归，但为了对称、也为了将来原版改动时不出事，用同构的深度计数器。
修完之后真机日志四条齐全（`run/log-mouse-fix6.txt`）。

### 2.3 缺陷 2：三个注入点

```java
@Mixin(AbstractContainerScreen.class)
public abstract class AbstractContainerScreenMixin {
    @Inject(method = "renderTooltip(Lnet/minecraft/client/gui/GuiGraphics;II)V", at = @At("HEAD"), cancellable = true)
    private void aiscaffold$hideTooltipWhileAi(GuiGraphics g, int x, int y, CallbackInfo ci) {
        if (MouseFocusRules.shouldHideHover(AiControl.isAi(), AiControl.isInjecting())) ci.cancel();
    }

    @Inject(method = "renderSlotHighlight(Lnet/minecraft/client/gui/GuiGraphics;Lnet/minecraft/world/inventory/Slot;IIF)V",
            at = @At("HEAD"), cancellable = true)
    private void aiscaffold$hideSlotHighlightWhileAi(GuiGraphics g, Slot slot, int mouseX, int mouseY, float partialTick,
                                                     CallbackInfo ci) {
        if (MouseFocusRules.shouldHideHover(AiControl.isAi(), AiControl.isInjecting())) ci.cancel();
    }
}
```

`renderSlotHighlight(GuiGraphics, Slot, int, int, float)` 是每帧唯一的高亮调用点（`render()` 里就一处），
拦它不影响任何别的绘制；槽位悬停的其它视觉反馈（按住时的描边之类）不在这个方法里，保持原样。

判据统一走 `MouseFocusRules.shouldHideHover(ai, injecting)` = `ai && !injecting`：

- **AI 态**：吞掉 —— 这是需求。
- **HUMAN 态**：照常 —— 人手玩不受影响。
- **AI 自己发起的注入操作期间**（`AiControl.isInjecting()`，`/api/input/tap` 那套）：不吞 —— 注入本来就是要
  模拟一次真实点击，这时候把提示吞了反而看不出点击效果（也保证既有 G24 那套「注入不夺权」的行为不变）。

补漏的第三个 mixin 只认容器界面里那两处旁路，并且加了 `screen instanceof AbstractContainerScreen` 限制，
不会把聊天栏、暂停菜单之类界面的 tooltip 一起吞掉：

```java
@Mixin(GuiGraphics.class)
public abstract class GuiGraphicsTooltipMixin {
    @Inject(method = "renderTooltip(Lnet/minecraft/client/gui/Font;Lnet/minecraft/network/chat/Component;II)V",
            at = @At("HEAD"), cancellable = true)
    private void aiscaffold$hideContainerTooltipWhileAi(Font font, Component text, int mouseX, int mouseY, CallbackInfo ci) {
        Minecraft minecraft = Minecraft.getInstance();
        if (minecraft == null || !(minecraft.screen instanceof AbstractContainerScreen)) return;
        if (MouseFocusRules.shouldHideHover(AiControl.isAi(), AiControl.isInjecting())) ci.cancel();
    }
}
```

### 2.4 mixin 基础设施

NeoForge 21.1.268 的 userdev 已经把 `net.fabricmc:sponge-mixin:0.16.4+mixin.0.8.7` 与
`io.github.llamalad7:mixinextras-neoforge:0.5.5` 挂在 `compileClasspath` 上（`./gradlew dependencies
--configuration compileClasspath` 可查），ModDevGradle 2.x 不需要额外插件、也不需要生成 refmap
（同仓库家族的 worldbox 同版本 MDG 打出的 jar 里就没有 refmap，MANIFEST 只有 `Manifest-Version: 1.0`）。
所以实际只需两件事：`src/main/resources/*.mixins.json` + `mods.toml` 的 `[[mixins]]`。

`build.gradle` 里仍然显式写了 `compileOnly "net.fabricmc:sponge-mixin:0.16.4+mixin.0.8.7"`（附注释说明
「本来就从 NeoForge userdev 传递进来，这里只是把编译期依赖写成明面上的」）。它不进 jar，
`unzip -l | grep -c META-INF/jarjar/` 仍是 `0`（G5 / G-ACT-6 不回退）。

`aiscaffold.mixins.json`：

```json
{
  "required": true,
  "minVersion": "0.8",
  "package": "com.yumo233.aiscaffold.mixin",
  "compatibilityLevel": "JAVA_21",
  "mixins": [],
  "client": ["MouseHandlerMixin", "AbstractContainerScreenMixin", "GuiGraphicsTooltipMixin"],
  "injectors": { "defaultRequire": 1 }
}
```

只有 `client` 段：专用服务器上这三个类一个都不会加载（`mods.toml` 里那段注释也写明了）。

### 2.5 新增端点

| 路由 | 函数名 | 方法 | 参数 | 说明 |
| --- | --- | --- | --- | --- |
| `/api/input/cursor` | `client.cursor` | GET | 无 | 读光标 |
| `/api/input/move` | `client.move` | POST | `x`,`y`（int，GUI 坐标） | 移光标，不点击 |

```bash
curl -s http://127.0.0.1:25622/api/input/cursor
# {"ok":true,"x":300,"y":300,"grabbed":false,"ai":true,"state":"ai"}

curl -s -X POST -H "Content-Type: application/json" -d '{"x":300,"y":300}' \
     http://127.0.0.1:25622/api/input/move
# {"ok":true,"x":300,"y":300,"grabbed":false,"ai":true,"state":"ai",
#  "requestedX":300,"requestedY":300,"clamped":false}
```

- `x`/`y` 是 `MouseHandler.xpos()/ypos()` 直接取整，也就是 GUI 坐标（窗口像素 ÷ GUI scale）。
- `move` 会把坐标夹进窗口（`MouseFocusRules.clampToWindow`），越界返回 `clamped:true` 和夹完的真实值。
- 两个端点**都不做 `requireAi` 闸门**：它们是验收/调试用的辅助端点，HUMAN 态也得能摆光标
  （G-M5 的人态对照组就靠它），而且真正夺权的还是游戏里那颗按钮，不是这两个接口。
- 如果玩的是没装上 mixin 的环境（理论上不会发生），`move` 返回 `{"ok":false,"error":"cursor_mixin_not_applied"}`。

## 3. 门禁结果（G-M1 ~ G-M9）

| 门禁 | 结果 | 关键读数 |
| --- | --- | --- |
| G-M1 构建 | 绿 | `BUILD SUCCESSFUL in 3s`，`build/libs/aiscaffold-1.0.0.jar` = 210 671 B |
| G-M2 jar 内 mixin 配置 | 绿 | jar 里 `aiscaffold.mixins.json`(298 B) + 三个 mixin `.class`；toml 第 45–46 行 `[[mixins]]` / `config="aiscaffold.mixins.json"`；启动日志 3 条 `Mixing ... from aiscaffold.mixins.json` |
| G-M3 单测 | 绿 | `MouseFocusRulesTest` `tests="9" failures="0" errors="0"`（`ActivityStampTest` 8 例同时全过） |
| G-M4 光标保留 | 绿 | 见下 |
| G-M5 tooltip 吞 | 绿 | 见下 |
| G-M6 接管按钮 | 绿 | 见下 |
| G-M7 人态正常 | 绿 | 见下 |
| G-M8 原门禁 | 绿 | G1/G2/G3/G4/G5 + G6/G7/G8 + G12/G13/G14/G15/G16 逐条实测 |
| G-M9 文档 | 绿 | `GATES.md` 新增本段；`README.md` 新增「鼠标与光标（AI 接管）」一节 |

CI：PR #2 的两条 `Build` 工作流都绿（run 47577142765 推送 / 47577089530 PR，各 52–68 秒），`./gradlew build` 含单测。

### G-M4（真机，端口 25622）

```
cursor 起始   {"ok":true,"x":268,"y":158,"grabbed":false,"ai":true,"state":"ai"}
move(300,300) {"ok":true,"x":300,"y":300,...,"requestedX":300,"requestedY":300,"clamped":false}
按 E 开背包   screen=CreativeModeInventoryScreen  mouse 150.0 150.0
按 ESC 关     screen=None  grabbed=False
再读 cursor   {"ok":true,"x":300,"y":300,"grabbed":false,"ai":true,"state":"ai"}   ← 不在正中
```

日志：

```
[06:22:12] grabMouse 跑完，光标留在 (300.0, 300.0)（系统光标隐藏中，只还原坐标字段；vanilla 原本会写正中）
[06:22:12] releaseMouse 跑完，光标留在 (300.0, 300.0)（系统光标可见，已一并摆回；vanilla 原本会写正中）
```

### G-M5（真机像素比对）

创造背包开着，光标停在 `slot.0`（Oak Log，fb 268,158）与空白点（fb 120,240）各截一张，两种控制态各一轮：

```
HUMAN 同位置稳定帧 (隔 2 秒)   >60 像素=0      maxdiff=38
AI   slot vs empty            >60 像素=0      maxdiff=41    ← tooltip 与槽位高亮都没了
HUMAN slot vs empty           >60 像素=2870   maxdiff=245   bbox=(252,126)-(377,170)
AI vs HUMAN 在空白点            >60 像素=0      maxdiff=39
AI vs HUMAN 在槽位上           >60 像素=2870   maxdiff=245   bbox 同上
```

创造模式**页签名字**（走 `GuiGraphicsTooltipMixin` 那条路）单独验了一轮：

```
HUMAN 页签悬停 vs 空白   >60 像素=3052  bbox=(274,42)-(435,71)   ← 提示出现在光标右侧
AI   页签悬停 vs 空白   >60 像素=0                              ← 吞掉
AI vs HUMAN 空白        >60 像素=0
```

（阈值 60 是为了压掉「背包背景透出会动的世界」造成的帧间噪声，实测噪声 maxdiff ≤ 41、tooltip maxdiff ≈ 245；
另外右上角的 toast 通知会在一段时间内污染画面，取证前先等它消失，否则会出现假的差异。）

### G-M6（真机点击接管按钮）

```
接管控件状态   {"state":"ai","hover":true,"label":"AI 操作中 · 点击接管"}
（真鼠标点击按钮中心，client 坐标 285,21）
点击后         {"state":"human","hover":false,"label":"未接管"}
cursor         {"ok":true,"x":427,"y":32,"grabbed":false,"ai":false,"state":"human"}
日志           [06:22:23] 控制权切换：AI -> HUMAN（人类点击接管按钮）
```

`client.tap` 注入点不到这颗按钮是既有设计（G24：注入本身就在 `isInjecting()` 里，接管要求 `!isInjecting()`），
所以这一步用的是真鼠标事件，不是 HTTP 注入。

### G-M7（真机人态）

```
真 E 关背包     screen=None  grabbed=True        ← 不卡背包、指针重新抓住
真鼠标连发 4 次 yaw 0.0 → 26.55  pitch 0.0        ← 视角照常
cursor          {"x":663,"y":240,"grabbed":true,...}   ← 抓取态虚拟坐标漂移，正常现象
人态开背包      tooltip 与槽位高亮都在（见 G-M5 的 HUMAN 两行）
```

### G-M8（原门禁不回退）

- G1 `./gradlew build --console=plain` → `BUILD SUCCESSFUL`
- G2 `build/libs/aiscaffold-1.0.0.jar` 在（210 671 B）
- G3 `./gradlew runData --console=plain` → `BUILD SUCCESSFUL in 18s`
- G4 `unzip -p jar META-INF/neoforge.mods.toml` 含 `modId="aiscaffold"`，且含 `[[mixins]]`
- G5 `unzip -l jar | grep -c META-INF/jarjar/` → `0`
- G6 服务器 `/api/health` → `"ok":true`（`side":"server"`，25599）
- G7 `/api/functions` 含 `mc.getBlock`、`mc.setBlock`（现在 30 个函数，多了 `client.cursor` / `client.move`）
- G8 `POST /api/call mc.setBlock {0,64,0,minecraft:stone}` → `{"ok":true,"previous":"minecraft:air"}`
- G12 `/api/screen/shot` → HTTP 200，`PNG image data, 854 x 480`
- G13 标题界面 `/api/screen/ui` 5 个 Button；创造背包 54 个 Slot
- G14 `client.tap`（213,102）→ screen 变 `SelectWorldScreen`
- G15 `client.key KEYCODE_E` → `CreativeModeInventoryScreen`，再按 → `None`
- G16 `client.text "scaffold hello"` + ENTER → 聊天区出现新行（截图像素比对：下方聊天带 913 个像素变化）

## 4. 已知例外与不做的事

1. **控件自带的悬停提示没吞**：比如生存背包右上角「配方书」按钮的提示。这类提示走
   `Screen.renderWithTooltip` 的延迟 tooltip 通道，是全游戏所有控件共用的，拦它等于拦所有界面的控件提示，
   风险和范围都超出本单。本单吞掉的是「物品 tooltip + 槽位高亮 + 创造模式页签名 + 垃圾桶槽位提示」。
2. **抓取态下 `xpos/ypos` 仍会被 GLFW 的虚拟光标回调改写**。抓指针期间光标本来就看不见，改它没有可观测
   影响（`ignoreFirstMove` 还会吞掉第一次回调，不会把视角带歪），所以不做额外对抗。
3. **不改 `onClientTick` 的调用频率**，也不改 `AiControl` 的抓/放节奏——那是原设计与既有门禁
   （G22/G24 那套）依赖的东西。
4. 本机验证时把 `run/options.txt` 的 `rawMouseInput` 临时改成 `false`（GLFW 原始输入会吞掉合成鼠标事件，
   人态视角那一步就验不了），验完已改回 `true`。这是验证环境的事，不在代码里。

## 5. 复现 / 验证步骤

```bash
# 机器判
./gradlew build --console=plain        # G-M1
./gradlew test --console=plain         # G-M3
./gradlew runData --console=plain      # G3
unzip -p build/libs/aiscaffold-1.0.0.jar META-INF/neoforge.mods.toml | grep -A1 '\[\[mixins\]\]'   # G-M2
unzip -l build/libs/aiscaffold-1.0.0.jar | grep -c aiscaffold.mixins.json                          # G-M2

# 真机（先拿窗口槽，拿不到就等）
mcgate acquire --holder "mouse-fix" --kind visual --hold 40 --run-dir <workspace>/run
./gradlew runClient --console=plain     # config/aiscaffold-common.toml 里 port = 25622
curl -s http://127.0.0.1:25622/api/health
```

真机四项（G-M4 ~ G-M7）的具体 curl 序列见 `GATES.md` 里本段各条的 CHECK。

## 6. 体积

`build/libs/aiscaffold-1.0.0.jar`：`main` 上 200 934 B / 72 class → 本分支 210 671 B / 78 class（+9 737 B）。
多出来的是三个 mixin 类、`MouseFocusRules` / `MouseCursorTarget` / `CursorControl` 三个业务类与一个测试类，
没有多任何第三方依赖（`META-INF/jarjar/` 仍是 0 条）。
