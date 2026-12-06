package com.yumo233.aiscaffold.mixin;

import com.mojang.blaze3d.platform.Window;
import com.yumo233.aiscaffold.client.MouseCursorTarget;
import com.yumo233.aiscaffold.client.MouseFocusRules;
import net.minecraft.client.Minecraft;
import net.minecraft.client.MouseHandler;
import org.lwjgl.glfw.GLFW;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.spongepowered.asm.mixin.Final;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.Shadow;
import org.spongepowered.asm.mixin.Unique;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;

/**
 * 缺陷 1：AI 接管时（以及人类开关背包时）光标会短暂跳到屏幕正中央。
 *
 * <p>根因在 vanilla 自己身上，两条路径都<b>写死</b>把坐标改成窗口正中：
 * <pre>
 * MouseHandler.grabMouse()    : xpos = screenWidth/2;  ypos = screenHeight/2;  grabOrReleaseMouse(window, GLFW_CURSOR_DISABLED, …)
 * MouseHandler.releaseMouse() : xpos = screenWidth/2;  ypos = screenHeight/2;  grabOrReleaseMouse(window, GLFW_CURSOR_NORMAL,   …)
 * </pre>
 * 而 {@code InputConstants.grabOrReleaseMouse} 是「先 {@code glfwSetCursorPos}，再切 cursor mode」，
 * 所以系统光标真的会被挪到中间再显示出来——这就是那一下闪烁。
 *
 * <p>光「进方法记下 xpos/ypos，出来再放回去」<b>不够</b>：抓指针期间 GLFW 报的是
 * 以正中为原点的虚拟坐标，{@code onMove} 会把 {@code xpos/ypos} 一路改回正中附近，
 * 等到 {@code releaseMouse} 再去读它们，读到的已经是正中了（红线实测就是这样）。
 * 所以这里单独追踪一个「光标看得见时的最后位置」：
 * <ul>
 *   <li>{@code onMove} 回调里，指针没被抓着（{@code !mouseGrabbed}）时更新它；</li>
 *   <li>{@code /api/input/move}（{@link MouseCursorTarget}）也算更新；</li>
 *   <li>{@code grabMouse}/{@code releaseMouse} 跑完，把 {@code xpos/ypos} 还原成这个位置，
 *       释放时（cursor mode 已回到 NORMAL）连系统光标一起摆回去。</li>
 * </ul>
 *
 * <p>抓/放指针的语义（{@code mouseGrabbed}、cursor mode、{@code setScreen(null)}、
 * {@code missTime}、{@code ignoreFirstMove}）一个都不碰。
 *
 * <p>一个真机实测踩到的坑：{@code grabMouse} 内部会调 {@code Minecraft.setScreen(null)}，
 * 而 {@code setScreen} 又把 {@code grabMouse} 调回第二趟——递归那趟看到
 * {@code mouseGrabbed} 已是 true，会把「这次要抓」的标志盖掉，外层 RETURN 于是整段还原被跳过。
 * 所以 grab 侧用进栈深度计数器只认最外层一次（见类内注释）。
 *
 * <p>为什么放回旧坐标不会把视角带歪：相机只吃 {@code accumulatedDX/DY}（相邻两次回调的差值），
 * 不吃 {@code xpos/ypos} 的绝对值。
 */
@Mixin(MouseHandler.class)
public abstract class MouseHandlerMixin implements MouseCursorTarget {

    @Unique
    private static final Logger aiscaffold$logger = LoggerFactory.getLogger("AI Scaffold");

    @Shadow
    @Final
    private Minecraft minecraft;

    @Shadow
    private double xpos;

    @Shadow
    private double ypos;

    @Shadow
    private boolean mouseGrabbed;

    /** 是否记下过「光标看得见时的位置」。字段初值是 0,0，那不算位置。 */
    @Unique
    private boolean aiscaffold$hasVisiblePosition;

    /** 光标看得见时的最后 x（窗口坐标）。 */
    @Unique
    private double aiscaffold$visibleX;

    /** 光标看得见时的最后 y（窗口坐标）。 */
    @Unique
    private double aiscaffold$visibleY;

    /**
     * 进入 grabMouse / releaseMouse 之前的抓取状态（已抓住/已放手时 vanilla 什么都不做）。
     * grabMouse 那条路径额外配一个深度计数器，原因见下方注入处注释。
     */
    @Unique
    private boolean aiscaffold$grabWasGrabbed;

    @Unique
    private boolean aiscaffold$releaseWasGrabbed;

    @Unique
    private int aiscaffold$grabDepth;

    @Unique
    private int aiscaffold$releaseDepth;

    // ------------------------------------------------------------------
    // grabMouse：关背包 / 回到游戏时调用
    // ------------------------------------------------------------------

    @Inject(method = "grabMouse", at = @At("HEAD"))
    private void aiscaffold$captureBeforeGrab(CallbackInfo ci) {
        // grabMouse 内部会调 Minecraft.setScreen(null)，而 setScreen 又调回 grabMouse（递归第二趟）。
        // 第二趟进来时 mouseGrabbed 已经是 true，会把「这次真的要抓」的标志盖掉，
        // 于是外层 RETURN 直接 return，还原整段被跳过（真机日志里 grabMouse 没有一条还原记录就是这么来的）。
        // 所以只认最外层：进栈深度为 0 时才记抓取状态。
        if (this.aiscaffold$grabDepth == 0) {
            this.aiscaffold$grabWasGrabbed = this.mouseGrabbed;
            aiscaffold$logger.debug("grabMouse 最外层进入，原本 mouseGrabbed={}", this.mouseGrabbed);
        } else {
            aiscaffold$logger.debug("grabMouse 递归进入（setScreen 调回），原本 mouseGrabbed={}", this.mouseGrabbed);
        }
        this.aiscaffold$grabDepth++;
    }

    @Inject(method = "grabMouse", at = @At("RETURN"))
    private void aiscaffold$restoreAfterGrab(CallbackInfo ci) {
        if (this.aiscaffold$grabDepth > 0) {
            this.aiscaffold$grabDepth--;
        }
        // 最外层、且之前就没抓着：vanilla 这次真的写了一次正中
        if (this.aiscaffold$grabDepth != 0 || this.aiscaffold$grabWasGrabbed) {
            return;
        }
        this.aiscaffold$restoreVisiblePosition("grabMouse");
    }

    // ------------------------------------------------------------------
    // releaseMouse：开背包 / AI 接管时调用（不递归，计数器留着对称）
    // ------------------------------------------------------------------

    @Inject(method = "releaseMouse", at = @At("HEAD"))
    private void aiscaffold$captureBeforeRelease(CallbackInfo ci) {
        if (this.aiscaffold$releaseDepth == 0) {
            this.aiscaffold$releaseWasGrabbed = this.mouseGrabbed;
            aiscaffold$logger.debug("releaseMouse 最外层进入，原本 mouseGrabbed={}", this.mouseGrabbed);
        }
        this.aiscaffold$releaseDepth++;
    }

    @Inject(method = "releaseMouse", at = @At("RETURN"))
    private void aiscaffold$restoreAfterRelease(CallbackInfo ci) {
        if (this.aiscaffold$releaseDepth > 0) {
            this.aiscaffold$releaseDepth--;
        }
        // 最外层、且之前确实抓着：vanilla 这次真的写了一次正中
        if (this.aiscaffold$releaseDepth != 0 || !this.aiscaffold$releaseWasGrabbed) {
            return;
        }
        this.aiscaffold$restoreVisiblePosition("releaseMouse");
    }

    // ------------------------------------------------------------------
    // 光标看得见的时候，把位置记下来（抓指针期间 GLFW 报的是虚拟坐标，不能记）
    // ------------------------------------------------------------------

    @Inject(method = "onMove", at = @At("RETURN"))
    private void aiscaffold$trackVisiblePosition(long windowPointer, double movedX, double movedY,
                                                 CallbackInfo ci) {
        if (this.mouseGrabbed) {
            return;
        }
        this.aiscaffold$rememberVisiblePosition(this.xpos, this.ypos);
    }

    // ------------------------------------------------------------------
    // /api/input/move 的实现（走 MouseCursorTarget 接口，不额外开 mixin）
    // ------------------------------------------------------------------

    @Override
    public void aiscaffold$setCursorPosition(double x, double y) {
        this.xpos = x;
        this.ypos = y;
        if (!this.mouseGrabbed) {
            this.aiscaffold$rememberVisiblePosition(x, y);
        }
        this.aiscaffold$applyGlfwCursor(x, y);
    }

    // ------------------------------------------------------------------
    // 内部
    // ------------------------------------------------------------------

    @Unique
    private void aiscaffold$rememberVisiblePosition(double x, double y) {
        this.aiscaffold$visibleX = x;
        this.aiscaffold$visibleY = y;
        this.aiscaffold$hasVisiblePosition = true;
    }

    @Unique
    private void aiscaffold$restoreVisiblePosition(String method) {
        Window window = this.minecraft.getWindow();
        int screenWidth = window == null ? 0 : window.getScreenWidth();
        int screenHeight = window == null ? 0 : window.getScreenHeight();
        double[] preserved = MouseFocusRules.preserved(this.aiscaffold$hasVisiblePosition,
                this.aiscaffold$visibleX, this.aiscaffold$visibleY, screenWidth, screenHeight);
        this.xpos = preserved[0];
        this.ypos = preserved[1];
        boolean cursorVisible = aiscaffold$isCursorModeNormal(window);
        if (cursorVisible) {
            this.aiscaffold$applyGlfwCursor(preserved[0], preserved[1]);
        }
        aiscaffold$logger.info("{} 跑完，光标留在 ({}, {})（{}；vanilla 原本会写正中）",
                method, preserved[0], preserved[1], cursorVisible ? "系统光标可见，已一并摆回" : "系统光标隐藏中，只还原坐标字段");
    }

    /** 当前 cursor mode 是不是 {@code GLFW_CURSOR_NORMAL}；拿不到就当隐藏处理。 */
    @Unique
    private static boolean aiscaffold$isCursorModeNormal(Window window) {
        if (window == null) {
            return false;
        }
        try {
            return GLFW.glfwGetInputMode(window.getWindow(), GLFW.GLFW_CURSOR) == GLFW.GLFW_CURSOR_NORMAL;
        } catch (Throwable throwable) {
            return false;
        }
    }

    /**
     * 把系统光标摆到 {@code (x, y)}。窗口还没建好、或 GLFW 正在关闭时会抛，
     * 这里吞掉——位置字段已经改好了，最坏情况等于 vanilla 行为。
     */
    @Unique
    private void aiscaffold$applyGlfwCursor(double x, double y) {
        if (this.minecraft.getWindow() == null) {
            return;
        }
        try {
            GLFW.glfwSetCursorPos(this.minecraft.getWindow().getWindow(), x, y);
        } catch (Throwable throwable) {
            aiscaffold$logger.debug("放置系统光标 ({}, {}) 失败：{}", x, y, throwable.toString());
        }
    }
}