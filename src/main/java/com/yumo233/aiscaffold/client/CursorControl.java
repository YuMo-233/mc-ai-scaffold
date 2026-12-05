package com.yumo233.aiscaffold.client;

import net.minecraft.client.Minecraft;
import net.minecraft.client.MouseHandler;

import java.util.LinkedHashMap;
import java.util.Locale;
import java.util.Map;

/**
 * 光标查询与摆放：{@code GET /api/input/cursor} / {@code POST /api/input/move} 的实现。
 *
 * <p>这两个端点是本单（mouse-takeover）的验收辅助：
 * <ul>
 *   <li>{@link #snapshot()} 读出 {@code MouseHandler} 记的光标坐标、指针是否被抓、
 *       当前是不是 AI 态 —— 用来证明「开关背包之后光标没被 vanilla 挪到屏幕正中」；</li>
 *   <li>{@link #move(int, int)} 把光标摆到指定窗口坐标但不点击 —— 用来在背包里
 *       制造一个悬停位置，再截图对比 AI 态（无提示）/ HUMAN 态（有提示）。</li>
 * </ul>
 *
 * <p>和 {@code client.tap}/{@code client.swipe} 不同，<b>这两个不做 AI 态闸门</b>：
 * 它们是验证工具，HUMAN 态的对照组（G-M5）必须在人类控制下摆光标。
 * 别的模组在自己的业务里用到光标位置时请直接读 {@code MouseHandler}，别依赖这里。
 *
 * <p>坐标系与 {@code MouseHandler.xpos()/ypos()} 一致：窗口像素坐标（已经乘过 GUI 缩放的反向），
 * 不是 GUI 缩放后的坐标。{@code /api/input/tap} 那套是 GUI 缩放坐标，两套别混。
 */
public final class CursorControl {

    private CursorControl() {
    }

    /** 只读当前光标状态。 */
    public static Map<String, Object> snapshot() throws Exception {
        return ClientThread.callOnClient(CursorControl::read);
    }

    /**
     * 把光标摆到窗口坐标 {@code (x, y)}，越界自动夹进窗口。不产生点击，
     * 也不改控制权状态。
     */
    public static Map<String, Object> move(int x, int y) throws Exception {
        return ClientThread.callOnClient(() -> {
            Minecraft minecraft = Minecraft.getInstance();
            if (minecraft.mouseHandler == null || minecraft.getWindow() == null) {
                Map<String, Object> out = new LinkedHashMap<>();
                out.put("ok", false);
                out.put("error", "no_client_window");
                return out;
            }
            int targetX = MouseFocusRules.clampToWindow(x, minecraft.getWindow().getScreenWidth());
            int targetY = MouseFocusRules.clampToWindow(y, minecraft.getWindow().getScreenHeight());
            if (minecraft.mouseHandler instanceof MouseCursorTarget target) {
                target.aiscaffold$setCursorPosition(targetX, targetY);
            } else {
                // mixin 没生效（配置漏了 / 被别的模组挤掉）：直接报出来，别让人以为移动成功了
                Map<String, Object> out = new LinkedHashMap<>();
                out.put("ok", false);
                out.put("error", "cursor_mixin_not_applied");
                return out;
            }
            Map<String, Object> out = read();
            out.put("requestedX", x);
            out.put("requestedY", y);
            out.put("clamped", targetX != x || targetY != y);
            return out;
        });
    }

    /** 必须在客户端线程调用。 */
    private static Map<String, Object> read() {
        MouseHandler handler = Minecraft.getInstance().mouseHandler;
        Map<String, Object> out = new LinkedHashMap<>();
        if (handler == null) {
            out.put("ok", false);
            out.put("error", "no_client_window");
            return out;
        }
        out.put("ok", true);
        // 取整（截断）：坐标一定是正数，等价于向下取整
        out.put("x", (int) handler.xpos());
        out.put("y", (int) handler.ypos());
        out.put("grabbed", handler.isMouseGrabbed());
        out.put("ai", AiControl.isAi());
        out.put("state", AiControl.state().name().toLowerCase(Locale.ROOT));
        return out;
    }
}
