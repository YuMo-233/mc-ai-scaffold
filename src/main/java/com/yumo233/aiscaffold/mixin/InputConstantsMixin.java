package com.yumo233.aiscaffold.mixin;

import com.mojang.blaze3d.platform.InputConstants;
import com.yumo233.aiscaffold.client.AiControl;
import com.yumo233.aiscaffold.client.MouseFocusRules;
import org.lwjgl.glfw.GLFW;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;

/**
 * 系统光标零触碰的单点闸门。
 *
 * <p>vanilla 的 {@code InputConstants.grabOrReleaseMouse} 会先把光标摆到
 * {@code glfwSetCursorPos(x, y)} 再切 cursor mode；grab/release 两条路（开关界面、
 * 最小化恢复、原版正常流转）都会被它拽一次系统光标。AI 态在这里抠掉位置写入，
 * 只保留 mode 切换——所有走这条方法的 vanilla 路径一起生效，不需要逐处适配。
 */
@Mixin(InputConstants.class)
public class InputConstantsMixin {

    @Inject(method = "grabOrReleaseMouse", at = @At("HEAD"), cancellable = true)
    private static void aiscaffold$skipSystemCursorWarp(long window, int cursorValue, double xPos, double yPos,
                                                        CallbackInfo ci) {
        if (!MouseFocusRules.shouldBlockSystemCursorMove(AiControl.isAi())) {
            return;
        }
        // AI 态：绝不改系统光标位置；mode 本身照切（进界面 NORMAL / 回世界 DISABLED 的
        // 游戏语义保留），转视角与否由 MouseHandler 回调入口断流保证。
        GLFW.glfwSetInputMode(window, GLFW.GLFW_CURSOR, cursorValue);
        ci.cancel();
    }
}
