package com.yumo233.aiscaffold.client;

import com.yumo233.aiscaffold.config.ScaffoldConfig;
import net.minecraft.client.KeyMapping;
import net.minecraft.client.Minecraft;
import net.minecraft.client.gui.screens.PauseScreen;
import net.neoforged.neoforge.client.event.ClientTickEvent;
import net.neoforged.neoforge.client.event.InputEvent;
import net.neoforged.neoforge.client.event.ScreenEvent;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

import java.util.LinkedHashMap;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * AI 接管状态机（aiscaffold-client-v1 spec §13.2）。
 *
 * <h3>三态</h3>
 * <ul>
 *   <li><b>IDLE</b>：初始状态，AI 还没用过。任意 {@code /api/input/*}、
 *       {@code /api/game/*}（含 {@code /api/call client.xxx}、调度器、
 *       游戏内 {@code /scaffold call}）第一次调用会自动切到 AI。</li>
 *   <li><b>AI</b>：接管按钮显示在屏幕顶部；人类的一切键鼠输入被吞掉，
 *       AI 的注入输入照常工作。</li>
 *   <li><b>HUMAN</b>：人类点接管按钮后。AI 调用直接返回
 *       {@code {"ok":false,"error":"human_control"}}，不会自己抢回；
 *       必须显式 {@code POST /api/control {"state":"ai"}} 才回到 AI。</li>
 * </ul>
 *
 * <h3>线程约定</h3>
 * 状态读写都在客户端渲染线程（setScreen / 输入 / tick / 渲染都在那）。
 * HTTP / 调度 / 指令线程通过 {@link ClientThread#callOnClient} 跳过来，
 * 所以 STATE 用 volatile 即可；注入计数是进程级 AtomicInteger。
 */
public final class AiControl {

    private static final Logger LOGGER = LoggerFactory.getLogger("AI Scaffold");

    public enum State {
        IDLE, AI, HUMAN
    }

    private static volatile State STATE = State.IDLE;
    /** 有 AI 注入正在客户端线程上执行（>0 表示正在注入）。 */
    private static final AtomicInteger INJECTING = new AtomicInteger();
    /**
     * 玩家自己原本的 {@code options.pauseOnLostFocus}（进游戏时记一次，{@code null} 表示还没记到）。
     * <p>我们只是<b>临时</b>把它压成 {@code false} 让 AI 在后台能继续 tick，
     * 退出游戏或配置 {@code client.forceNoPause} 改回 {@code false} 时必须还原，
     * 不能悄悄改掉玩家自己的设置。还原一次后置回 {@code null}，
     * 下次需要压 {@code forceNoPause} 时重新记录当前值。
     */
    private static volatile Boolean originalPauseOnLostFocus;

    private AiControl() {
    }

    // ==================================================================
    // 状态查询 / 设置
    // ==================================================================

    public static State state() {
        return STATE;
    }

    public static boolean isAi() {
        return STATE == State.AI;
    }

    public static boolean isHuman() {
        return STATE == State.HUMAN;
    }

    /** 接管按钮只有 AI 态才画。 */
    public static boolean overlayVisible() {
        return STATE == State.AI;
    }

    /** 是否允许 AI 输入（HUMAN 下一律拒绝，且不会自动抢回）。 */
    public static void requireAi(String action) {
        if (STATE == State.HUMAN) {
            throw new HumanControlException();
        }
        if (STATE == State.IDLE) {
            enterAi(action);
        }
    }

    /**
     * 显式设置控制权状态（{@code POST /api/control}、游戏内
     * {@code /scaffold call client.control {"state":"human"}} 用）。
     *
     * @param requested {@code ai} / {@code human}，null 表示只读
     * @return 切换后的状态
     */
    public static State set(String requested) {
        if (requested == null || requested.isBlank()) {
            return STATE;
        }
        State target;
        try {
            target = State.valueOf(requested.trim().toUpperCase(Locale.ROOT));
        } catch (IllegalArgumentException e) {
            throw new IllegalStateException(
                    "unknown control state: " + requested + "（可选 ai / human）");
        }
        if (target == STATE) {
            return STATE;
        }
        if (target == State.AI) {
            ClientThread.runOnClient(AiControl::releaseMouseIfGrabbed);
        } else {
            ClientThread.runOnClient(AiControl::grabMouseIfIdle);
        }
        logSwitch(target, "外部请求切换控制权");
        return STATE;
    }

    private static void enterAi(String action) {
        ClientThread.runOnClient(AiControl::releaseMouseIfGrabbed);
        logSwitch(State.AI, "首次 AI 调用(" + action + ")自动接管");
    }

    private static synchronized void logSwitch(State next, String reason) {
        State previous = STATE;
        if (previous == next) {
            return;
        }
        STATE = next;
        LOGGER.info("控制权切换：{} -> {}（{}）", previous, next, reason);
    }

    /** 释放指针（AI 态：人类移动鼠标不转视角、不点到界面）。 */
    private static void releaseMouseIfGrabbed() {
        Minecraft mc = Minecraft.getInstance();
        if (mc.mouseHandler != null && mc.mouseHandler.isMouseGrabbed()) {
            mc.mouseHandler.releaseMouse();
        }
    }

    /** 锁定指针（HUMAN 态回到正常游戏体验）。 */
    private static void grabMouseIfIdle() {
        Minecraft mc = Minecraft.getInstance();
        if (mc.mouseHandler != null && mc.screen != null && mc.getOverlay() == null
                && !mc.mouseHandler.isMouseGrabbed()) {
            mc.mouseHandler.grabMouse();
        }
    }

    // ==================================================================
    // 注入标记：AI 正在替人类操作，此时不拦截、也不允许接管
    // ==================================================================

    public static void beginInjection() {
        INJECTING.incrementAndGet();
    }

    public static void endInjection() {
        INJECTING.updateAndGet(v -> v > 0 ? v - 1 : 0);
    }

    /** 当前是不是 AI 自己在动键鼠。 */
    public static boolean isInjecting() {
        return INJECTING.get() > 0;
    }

    // ==================================================================
    // 人类输入拦截：AI 态下一切 OS 级输入一律吞掉
    // ==================================================================

    /**
     * 人类按下鼠标：AI 态取消事件（点击不生效、不会开背包/不会点界面按钮），
     * 只有落在接管按钮上才算「点击接管」。AI 注入期间不触发（G24）。
     */
    public static void onMouseButtonPre(InputEvent.MouseButton.Pre event) {
        if (!isAi() || isInjecting()) {
            return;
        }
        event.setCanceled(true);
        if (event.getAction() == 1 /* GLFW_PRESS */) {
            tryTakeover();
        }
    }

    public static void onMouseScroll(InputEvent.MouseScrollingEvent event) {
        if (!isAi() || isInjecting()) {
            return;
        }
        event.setCanceled(true);
    }

    /**
     * NeoForge 21.1 的 {@link InputEvent.Key} <b>不可取消</b>（没有 Key.Pre，
     * 见报告里的 API 差异说明），而且它在 {@code KeyboardHandler.keyPress}
     * 的最后才触发——人类按下的键已经进了 KeyMapping。所以在事件里把按键
     * 状态复位：{@code KeyMapping.releaseAll()} 会清掉所有 isDown 和 clickCount，
     * 让这次按键对游戏没有任何效果（WASD 不移动、E 不开背包、T 不开聊天、
     * ESC 不打开暂停菜单）。长按的 GLFW 重复事件每次都会被复位。
     */
    public static void onKey(InputEvent.Key event) {
        if (!isAi() || isInjecting()) {
            return;
        }
        KeyMapping.releaseAll();
    }

    public static void onScreenKeyPressed(ScreenEvent.KeyPressed.Pre event) {
        if (isAi() && !isInjecting()) {
            event.setCanceled(true);
        }
    }

    public static void onScreenKeyReleased(ScreenEvent.KeyReleased.Pre event) {
        if (isAi() && !isInjecting()) {
            event.setCanceled(true);
        }
    }

    public static void onScreenCharTyped(ScreenEvent.CharacterTyped.Pre event) {
        if (isAi() && !isInjecting()) {
            event.setCanceled(true);
        }
    }

    public static void onScreenMouseButtonPressed(ScreenEvent.MouseButtonPressed.Pre event) {
        if (isAi() && !isInjecting()) {
            event.setCanceled(true);
        }
    }

    public static void onScreenMouseButtonReleased(ScreenEvent.MouseButtonReleased.Pre event) {
        if (isAi() && !isInjecting()) {
            event.setCanceled(true);
        }
        KeyMapping.releaseAll();
    }

    public static void onScreenMouseDragged(ScreenEvent.MouseDragged.Pre event) {
        if (isAi() && !isInjecting()) {
            event.setCanceled(true);
        }
    }

    public static void onScreenMouseScrolled(ScreenEvent.MouseScrolled.Pre event) {
        if (isAi() && !isInjecting()) {
            event.setCanceled(true);
        }
    }

    /**
     * 人类点接管按钮 → 把控制权交回人类，并放行这一次的点击。
     * AI 注入期间永远返回 false（G24：AI 自己点按钮不会把控制权交出去）。
     */
    public static boolean tryTakeover() {
        if (isInjecting()) {
            return false;
        }
        if (STATE != State.AI) {
            return false;
        }
        Minecraft mc = Minecraft.getInstance();
        if (!hitTest(mc)) {
            return false;
        }
        ClientThread.runOnClient(AiControl::grabMouseIfIdle);
        logSwitch(State.HUMAN, "人类点击接管按钮");
        return true;
    }

    /** 人类当前鼠标位置（GUI 缩放坐标）是否落在接管按钮上。 */
    public static boolean hitTest(Minecraft mc) {
        if (mc.getWindow() == null || mc.mouseHandler == null) {
            return false;
        }
        double scaleX = (double) mc.getWindow().getGuiScaledWidth() / mc.getWindow().getScreenWidth();
        double scaleY = (double) mc.getWindow().getGuiScaledHeight() / mc.getWindow().getScreenHeight();
        double guiX = mc.mouseHandler.xpos() * scaleX;
        double guiY = mc.mouseHandler.ypos() * scaleY;
        return TakeoverOverlay.isInside(guiX, guiY, mc.getWindow().getGuiScaledWidth());
    }

    /**
     * 人类按 ESC 会走 {@code KeyboardHandler.keyPress} 里的
     * {@code minecraft.pauseGame(...)} → {@code setScreen(PauseScreen)}。
     * 在 {@link ScreenEvent.Opening} 上取消这次开屏：人类 ESC 打不开暂停菜单，
     * AI 注入自己开屏（isInjecting()==true）不受影响。
     */
    public static void onScreenOpening(ScreenEvent.Opening event) {
        if (!isAi() || isInjecting()) {
            return;
        }
        if (event.getNewScreen() instanceof PauseScreen) {
            event.setCanceled(true);
            KeyMapping.releaseAll();
            // pauseGame 在 setScreen 之后还会调 soundManager.pause()，这里补回来
            Minecraft mc = Minecraft.getInstance();
            if (mc.getSoundManager() != null) {
                mc.getSoundManager().resume();
            }
        }
    }

    // ==================================================================
    // 每 tick 收尾：AI 态保证指针已释放，HUMAN 态保证指针已锁定
    // ==================================================================

    public static void onClientTick(ClientTickEvent.Post event) {
        Minecraft mc = Minecraft.getInstance();
        if (mc.mouseHandler == null) {
            return;
        }
        if (STATE == State.AI) {
            if (mc.mouseHandler.isMouseGrabbed()) {
                mc.mouseHandler.releaseMouse();
            }
        } else if (STATE == State.HUMAN) {
            if (mc.screen == null && mc.getOverlay() == null && !mc.mouseHandler.isMouseGrabbed()) {
                mc.mouseHandler.grabMouse();
            }
        }
    }

    // ==================================================================
    // 配置：失焦不自动暂停（G19）
    // ==================================================================

    /**
     * 每 tick 调一次（只是几个布尔比较，很轻）：{@code client.forceNoPause=true}
     * 时把 {@code options.pauseOnLostFocus} 压成 false，让失焦的集成服务器照常跑。
     * <p><b>不悄悄改玩家设置</b>：动手之前先把玩家原值记进
     * {@link #originalPauseOnLostFocus}；配置被改回 {@code false} 时立刻还原一次
     * （不用等退出游戏）。
     */
    public static void enforceNoPauseOnLostFocus() {
        Minecraft mc = Minecraft.getInstance();
        // runData / 数据生成也跑在 Dist.CLIENT 上，但此时根本没有 Minecraft 实例，
        // 这里必须双重判空，否则模组构造阶段 NPE 直接让 runData 挂掉（G3）。
        if (mc == null || mc.options == null) {
            return;
        }
        if (!ScaffoldConfig.snapshot().clientForceNoPause()) {
            // 配置改回 false：立刻把玩家的原值还原回去，不等退出
            restorePauseOnLostFocus(mc, "client.forceNoPause 已改为 false");
            return;
        }
        rememberPauseOnLostFocus(mc);
        if (mc.options.pauseOnLostFocus) {
            mc.options.pauseOnLostFocus = false;
            LOGGER.info("已关闭失焦自动暂停（client.forceNoPause=true），窗口失焦时游戏照常 tick");
        }
    }

    /**
     * 在<b>改动之前</b>记下玩家自己的 {@code pauseOnLostFocus}
     * （{@code AiscaffoldClient.init()} 里先调一次，拿不到 Minecraft 实例时
     * 由 {@link #enforceNoPauseOnLostFocus()} 在第一次 tick 补记）。
     * 已记录过就保持第一次记到的值，不会被我们自己的 false 覆盖。
     */
    public static void rememberPauseOnLostFocus(Minecraft mc) {
        if (mc == null || mc.options == null || originalPauseOnLostFocus != null) {
            return;
        }
        originalPauseOnLostFocus = mc.options.pauseOnLostFocus;
        LOGGER.debug("已记录玩家原设置 pauseOnLostFocus={}，退出时或关闭 forceNoPause 时还原",
                originalPauseOnLostFocus);
    }

    /**
     * 把 {@code pauseOnLostFocus} 还原成玩家原值。只还原一次（还原后清掉记录）。
     * <p>玩家在会话里改过别的设置时原版会顺手 {@code options.save()}，
     * 那样我们临时压下去的 false 已经写进 {@code options.txt} 了，
     * 所以这里改完内存值还补一次 save，保证文件也回到原值。
     *
     * @return 真的改了东西才返回 {@code true}
     */
    public static boolean restorePauseOnLostFocus(Minecraft mc, String reason) {
        Boolean original = originalPauseOnLostFocus;
        if (original == null || mc == null || mc.options == null) {
            return false;
        }
        originalPauseOnLostFocus = null;
        if (mc.options.pauseOnLostFocus == original) {
            // 本来就是这个值（玩家原本就是 false）：不动它
            return false;
        }
        mc.options.pauseOnLostFocus = original;
        try {
            mc.options.save();
        } catch (RuntimeException e) {
            LOGGER.warn("还原 pauseOnLostFocus 后写回 options.txt 失败（内存值已还原）：{}", e.toString());
        }
        LOGGER.info("已还原「窗口失焦自动暂停」为玩家原值 pauseOnLostFocus={}（{}）", original, reason);
        return true;
    }

    /** 客户端退出时由 {@code GameShuttingDownEvent} 调用。 */
    public static void restorePauseOnLostFocusOnExit() {
        if (!ScaffoldConfig.snapshot().clientForceNoPause()) {
            return;
        }
        restorePauseOnLostFocus(Minecraft.getInstance(), "客户端退出");
    }

    /** 当前记录的玩家原值（{@code null} 表示没有需要还原的东西），给 {@code /api/control} 用。 */
    public static Boolean originalPauseOnLostFocus() {
        return originalPauseOnLostFocus;
    }

    // ==================================================================
    // 控制端点
    // ==================================================================

    /**
     * {@code client.control} / {@code /api/control} 的实现。
     * <ul>
     *   <li>{GET /api/control}：不传参数，只读当前状态。</li>
     *   <li>{POST /api/control {"state":"human"}}：交回控制权。</li>
     *   <li>{POST /api/control {"state":"ai"}}：AI 重新接管（人类点接管之后想交回来）。</li>
     * </ul>
     */
    public static Map<String, Object> snapshot() {
        Map<String, Object> out = new LinkedHashMap<>();
        out.put("state", STATE.name().toLowerCase(Locale.ROOT));
        out.put("forceNoPause", ScaffoldConfig.snapshot().clientForceNoPause());
        // 还没到该还原的时候是 null；退出/关配置时会被还原并清空
        out.put("originalPauseOnLostFocus", originalPauseOnLostFocus);
        out.put("label", overlayVisible() ? TakeoverOverlay.LABEL : "未接管");
        out.put("injected", isInjecting());
        return out;
    }

    /** 人类控制权被抢走时抛的异常，HTTP 会翻成 {@code {"ok":false,"error":"human_control"}}。 */
    public static final class HumanControlException extends RuntimeException {
        private static final long serialVersionUID = 1L;

        public HumanControlException() {
            super("human_control");
        }
    }
}
