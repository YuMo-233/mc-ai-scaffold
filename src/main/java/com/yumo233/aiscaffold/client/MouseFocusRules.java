package com.yumo233.aiscaffold.client;

/**
 * 鼠标接管的两条纯逻辑（不碰 {@code Minecraft}，方便单测）。
 *
 * <p>真正落地在两处 mixin 里：{@code MouseHandlerMixin} 用 {@link #preserved}
 * 决定「抓/放指针之后把光标放回哪里」，{@code AbstractContainerScreenMixin}
 * 用 {@link #shouldHideHover} 决定「这一次悬停提示要不要画」。
 * 逻辑单独拎出来，是因为它们都能用几个 {@code double} / {@code boolean} 说清楚，
 * 没必要为了测它们起一个客户端。
 */
public final class MouseFocusRules {

    private MouseFocusRules() {
    }

    /**
     * AI 接管期间，人类造成的悬停反馈（tooltip / 槽位高亮）是不是该吞掉。
     *
     * <p>两个条件同时满足才吞：
     * <ul>
     *   <li>当前是 AI 态——HUMAN 态是人类的游戏，提示照常；</li>
     *   <li>不在注入期内——AI 自己点出来的悬停（{@code isInjecting()}）要看得见，
     *       否则 AI 截图自检时永远拿不到提示。</li>
     * </ul>
     *
     * @param ai        当前是否 AI 接管
     * @param injecting 当前是否有 AI 注入正在执行
     * @return {@code true} 表示这次悬停提示直接不画
     */
    public static boolean shouldHideHover(boolean ai, boolean injecting) {
        return ai && !injecting;
    }

    /**
     * 光标坐标保留策略：{@code grabMouse()}/{@code releaseMouse()} 里 vanilla 会把
     * {@code xpos/ypos} 写成屏幕正中，这里给出「应该放回哪里」。
     *
     * <p>能保留就保留（记下来的坐标夹进窗口内）；没有可用的旧坐标才退回正中，
     * 也就是 vanilla 老行为：
     * <ul>
     *   <li>窗口还没尺寸（{@code screenWidth/Height <= 0}），算不出中心，直接给 0；</li>
     *   <li>一次「看得见的光标位置」都还没记过（{@code hasSaved == false}，
     *       典型是刚开游戏、鼠标回调还没来过）——没有旧位置可还原；</li>
     *   <li>记下来的不是有限数（NaN / Infinity，理论上不该出现）；</li>
     *   <li>坐标跑到窗口外（抓指针期间 GLFW 报的是虚拟坐标、或者缩放/换分辨率之后
     *       留下的旧值），夹到最近的窗口边上，而不是甩回正中。</li>
     * </ul>
     *
     * @param hasSaved     是否记下过「看得见的光标位置」
     * @param savedX       记下的 x（窗口坐标）
     * @param savedY       记下的 y（窗口坐标）
     * @param screenWidth  窗口像素宽
     * @param screenHeight 窗口像素高
     * @return 长度 2 的数组：{@code [x, y]}
     */
    public static double[] preserved(boolean hasSaved, double savedX, double savedY,
                                     int screenWidth, int screenHeight) {
        if (screenWidth <= 0 || screenHeight <= 0) {
            return new double[]{0.0, 0.0};
        }
        double centerX = screenWidth / 2.0;
        double centerY = screenHeight / 2.0;
        if (!hasSaved || !Double.isFinite(savedX) || !Double.isFinite(savedY)) {
            return new double[]{centerX, centerY};
        }
        return new double[]{clamp(savedX, screenWidth), clamp(savedY, screenHeight)};
    }

    /** 把 {@code double} 坐标夹进 {@code [0, limit - 1]}（右上角那一像素是边界）。 */
    private static double clamp(double value, int limit) {
        double max = Math.max(0, limit - 1);
        if (value < 0.0) {
            return 0.0;
        }
        return Math.min(value, max);
    }

    /**
     * 把 {@code /api/input/move} 传来的坐标夹进窗口范围（右上角那一像素是边界）。
     *
     * @param value 请求的坐标
     * @param limit 窗口边长（像素）
     * @return {@code [0, max(0, limit - 1)]} 区间内的值
     */
    public static int clampToWindow(int value, int limit) {
        int max = Math.max(0, limit - 1);
        if (value < 0) {
            return 0;
        }
        return Math.min(value, max);
    }
}
