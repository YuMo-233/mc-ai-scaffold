package com.yumo233.aiscaffold.client;

import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertArrayEquals;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * G-M3：mixin 里两条纯逻辑的单测。
 *
 * <p>被测的是 {@link MouseFocusRules}——它不 import 任何 {@code net.minecraft}
 * 类型，所以能在纯 JVM 里跑（客户端类加载器一个都用不上）。
 */
class MouseFocusRulesTest {

    // ------------------------------------------------------------------
    // AI 态判断：AI 态 + 不在注入期 才吞悬停提示
    // ------------------------------------------------------------------

    @Test
    @DisplayName("AI 态且不在注入期：吞掉悬停提示")
    void hidesHoverWhenAiAndNotInjecting() {
        assertTrue(MouseFocusRules.shouldHideHover(true, false));
    }

    @Test
    @DisplayName("AI 自己注入期间的悬停不吞（AI 截图要看得见自己的操作反馈）")
    void keepsHoverWhileInjecting() {
        assertFalse(MouseFocusRules.shouldHideHover(true, true));
    }

    @Test
    @DisplayName("HUMAN 态照常显示悬停提示")
    void keepsHoverForHuman() {
        assertFalse(MouseFocusRules.shouldHideHover(false, false));
        assertFalse(MouseFocusRules.shouldHideHover(false, true));
    }

    // ------------------------------------------------------------------
    // 光标坐标保留策略：抓/放指针之后放回哪里
    // ------------------------------------------------------------------

    @Test
    @DisplayName("记下过的坐标原样保留（不再回屏幕正中）")
    void keepsCursorInsideWindow() {
        assertArrayEquals(new double[]{300.0, 300.0},
                MouseFocusRules.preserved(true, 300.0, 300.0, 1280, 720));
        assertArrayEquals(new double[]{1.0, 1.0},
                MouseFocusRules.preserved(true, 1.0, 1.0, 1280, 720));
        // 只有一条边贴着 0 也算有效坐标（左上角不是「没有位置」）
        assertArrayEquals(new double[]{0.0, 300.0},
                MouseFocusRules.preserved(true, 0.0, 300.0, 1280, 720));
    }

    @Test
    @DisplayName("从没记过位置（刚开游戏）退回正中")
    void fallsBackWithoutSavedPosition() {
        assertArrayEquals(new double[]{640.0, 360.0},
                MouseFocusRules.preserved(false, 0.0, 0.0, 1280, 720));
        // 就算传了个像样的坐标，没记过就是没记过
        assertArrayEquals(new double[]{640.0, 360.0},
                MouseFocusRules.preserved(false, 300.0, 300.0, 1280, 720));
    }

    @Test
    @DisplayName("窗口外的旧坐标夹到最近的窗口边，不甩回正中")
    void clampsOutsideWindowToEdge() {
        assertArrayEquals(new double[]{1279.0, 300.0},
                MouseFocusRules.preserved(true, 2000.0, 300.0, 1280, 720));
        assertArrayEquals(new double[]{300.0, 719.0},
                MouseFocusRules.preserved(true, 300.0, 900.0, 1280, 720));
        assertArrayEquals(new double[]{0.0, 300.0},
                MouseFocusRules.preserved(true, -4.0, 300.0, 1280, 720));
    }

    @Test
    @DisplayName("非有限数退回正中")
    void fallsBackOnNonFinite() {
        assertArrayEquals(new double[]{640.0, 360.0},
                MouseFocusRules.preserved(true, Double.NaN, 300.0, 1280, 720));
        assertArrayEquals(new double[]{640.0, 360.0},
                MouseFocusRules.preserved(true, 300.0, Double.POSITIVE_INFINITY, 1280, 720));
    }

    @Test
    @DisplayName("窗口还没尺寸时给 (0,0)，不除零")
    void zeroSizedWindow() {
        assertArrayEquals(new double[]{0.0, 0.0},
                MouseFocusRules.preserved(true, 300.0, 300.0, 0, 0));
        assertArrayEquals(new double[]{0.0, 0.0},
                MouseFocusRules.preserved(true, 300.0, 300.0, -1, 720));
    }

    // ------------------------------------------------------------------
    // /api/input/move 的坐标夹取
    // ------------------------------------------------------------------

    @Test
    @DisplayName("move 坐标夹进窗口范围")
    void clampsMoveInsideWindow() {
        assertEquals(300, MouseFocusRules.clampToWindow(300, 1280));
        assertEquals(0, MouseFocusRules.clampToWindow(-10, 1280));
        // 右下角最后一像素是 width-1
        assertEquals(1279, MouseFocusRules.clampToWindow(1280, 1280));
        assertEquals(1279, MouseFocusRules.clampToWindow(9999, 1280));
        // 窗口尺寸未知（0）时不炸
        assertEquals(0, MouseFocusRules.clampToWindow(300, 0));
    }
}
