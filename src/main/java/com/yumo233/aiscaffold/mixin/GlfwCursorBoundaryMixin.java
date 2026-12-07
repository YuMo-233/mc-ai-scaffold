package com.yumo233.aiscaffold.mixin;

import com.yumo233.aiscaffold.client.AiControl;
import com.yumo233.aiscaffold.client.MouseFocusRules;

import org.lwjgl.glfw.GLFW;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;

/**
 * 系统光标的最后出口闸门（MO-GRAB-1）。
 *
 * <p>{@link InputConstantsMixin} 只拦 vanilla 的 {@code InputConstants.grabOrReleaseMouse}
 * 这一条路；第三方 mod（例如 worldbox 的沙盘近景段每帧 {@code MouseHandler.grabMouse()}）
 * 虽然现在也走这条路，但任何 mod 都可以绕开它直接调
 * {@code GLFW.glfwSetInputMode(window, GLFW_CURSOR, ...)} 或
 * {@code GLFW.glfwSetCursorPos(...)}。光标模式/位置真正落到操作系统的唯一出口就是
 * 这两个 LWJGL 静态方法，所以在出口按 {@link MouseFocusRules#cursorModeAtGlfwBoundary}
 * 再校一次：AI 态下无论谁请求抓光标、挪光标，系统光标都保持可见、自由、不被捕获。
 *
 * <p>拦截方式是「改写后重发」而不是单纯 cancel：如果之前已经被某条路写成 DISABLED，
 * cancel 只会让错误模式一直留着；改写成 NORMAL 下发才能真正释放。
 * 重发时 value 已是 NORMAL，不会再进这条拦截，无递归。
 */
@Mixin(value = GLFW.class, remap = false)
public abstract class GlfwCursorBoundaryMixin {

    @Inject(method = "glfwSetInputMode(JII)V", at = @At("HEAD"), cancellable = true)
    private static void aiscaffold$enforceCursorOwnership(long window, int mode, int value,
                                                          CallbackInfo ci) {
        // 只管光标模式这一档；RAW_MOUSE_MOTION 等其它 input mode 原样放行。
        if (mode != GLFW.GLFW_CURSOR || value == MouseFocusRules.GLFW_CURSOR_NORMAL) {
            return;
        }
        // 与 InputConstantsMixin 同一个理由：Minecraft.isWindowActive() 的字段在
        // 后台首启时可能陈旧，直接问操作系统这个句柄现在有没有焦点。
        boolean focused = window != 0L
                && GLFW.glfwGetWindowAttrib(window, GLFW.GLFW_FOCUSED) == GLFW.GLFW_TRUE;
        int enforced = MouseFocusRules.cursorModeAtGlfwBoundary(AiControl.isAi(), focused, value);
        if (enforced == value) {
            return;
        }
        GLFW.glfwSetInputMode(window, mode, enforced);
        ci.cancel();
    }

    @Inject(method = "glfwSetCursorPos(JDD)V", at = @At("HEAD"), cancellable = true)
    private static void aiscaffold$blockSystemCursorWarp(long window, double xPos, double yPos,
                                                         CallbackInfo ci) {
        if (MouseFocusRules.shouldBlockSystemCursorMove(AiControl.isAi())) {
            ci.cancel();
        }
    }
}
