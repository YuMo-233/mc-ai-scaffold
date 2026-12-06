package com.yumo233.aiscaffold.client;

import com.yumo233.aiscaffold.config.ScaffoldConfig;
import net.minecraft.client.Minecraft;
import net.minecraft.client.gui.components.AbstractButton;
import net.minecraft.client.gui.screens.Screen;
import net.minecraft.network.chat.Component;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

import java.util.Locale;

/**
 * 启动护栏 B（工单 Item 119）：<b>原版「实验性存档」确认框自动点一次</b>。
 *
 * <p>背景：我们注册了 {@code worldbox:sandbox} 维度，存档 {@code level.dat} 里
 * {@code WasModded=1}、{@code confirmedExperimentalSettings=0}。原版每次打开这种世界都弹
 * 「Worlds using Experimental Settings are not supported」，无人值守的客户端就永远卡在选世界界面。
 *
 * <p>做法：mixin 挂在确认界面的 {@code init} 尾巴上，按标题判断是不是那个框，然后把「我知道我在做什么」按钮
 * 推迟一帧按下去。等价于人手点一次——原版那个按钮的回调自己会把 {@code confirmedExperimentalSettings}
 * 写成 1（NeoForge 的 {@code PrimaryLevelData#withConfirmedWarning}），所以第二次打开就不再弹了。
 *
 * <p>三条硬要求写在 {@link #pressButtonOnce} 里：
 * <ul>
 *   <li><b>只点一次</b>：mixin 侧每个界面实例一个 {@code @Unique} 开关；这里再核对「当前界面还是不是它」。</li>
 *   <li><b>在渲染线程</b>：走 {@link Minecraft#execute(Runnable)}，游戏下一次 tick 在主线程执行。</li>
 *   <li><b>不抢焦点、不抖动</b>：推迟一帧 + 界面已被换掉就放弃，绝不强行 {@code setScreen}。</li>
 * </ul>
 */
public final class AutoConfirm {

    private AutoConfirm() {
    }

    private static final Logger LOGGER = LoggerFactory.getLogger("AI Scaffold");

    /** 日志锚点，便于在几百行日志里 grep。 */
    public static final String MARK = "MARK aiscaffold.auto_confirm";

    /**
     * 在 {@code screen} 里找标题/按钮文案匹配的那颗按钮，并推迟一帧按一次。
     *
     * @param screen      刚 init 完的界面
     * @param titleKey    该界面标题的翻译键；只有标题对得上才动手（避免误点别的确认框）
     * @param buttonKey   要按的那颗按钮的翻译键
     * @param why         人话说明，写进日志
     * @return true 表示「已经安排好按一次」
     */
    public static boolean pressButtonOnce(Screen screen, String titleKey, String buttonKey, String why) {
        if (screen == null) {
            return false;
        }
        ScaffoldConfig.Snapshot config = ScaffoldConfig.snapshot();
        if (!config.clientAutoConfirmExperimentalWorld()) {
            LOGGER.info("[aiscaffold] 实验性存档自动确认已关闭（client.autoConfirmExperimentalWorld=false），{} 保持原样等人点。", why);
            return false;
        }
        String screenTitle = safeString(screen.getTitle());
        String wantTitle = safeString(Component.translatable(titleKey));
        if (!screenTitle.equals(wantTitle)) {
            return false;
        }
        AbstractButton button = findButton(screen, safeString(Component.translatable(buttonKey)));
        if (button == null) {
            LOGGER.warn("[aiscaffold] {} {}：界面标题对上了（{}）但没找到按钮 {}，保持原样。",
                    MARK, why, screenTitle, safeString(Component.translatable(buttonKey)));
            return false;
        }
        Minecraft minecraft = Minecraft.getInstance();
        if (minecraft == null) {
            return false;
        }
        // 推迟一帧：init() 里同步按会把 setScreen 套进当前 init 里，容易半初始化；
        // 而且推迟之后玩家/流程自己换了界面，我们就可以直接放手（不抢焦点）。
        minecraft.execute(() -> {
            if (minecraft.screen != screen) {
                LOGGER.info("[aiscaffold] {} {}：界面已经换掉，放弃自动确认（不抢焦点）。", MARK, why);
                return;
            }
            LOGGER.info("[aiscaffold] {} {}：自动按下「{}」，等价于人手点一次（会把 confirmedExperimentalSettings 写成 1）。",
                    MARK, why, safeString(button.getMessage()));
            button.onPress();
        });
        return true;
    }

    /** 按按钮文案找第一颗匹配的按钮。 */
    public static AbstractButton findButton(Screen screen, String label) {
        for (var child : screen.children()) {
            if (child instanceof AbstractButton button && label.equals(safeString(button.getMessage()))) {
                return button;
            }
        }
        return null;
    }

    private static String safeString(Component component) {
        if (component == null) {
            return "";
        }
        try {
            String s = component.getString();
            return s == null ? "" : s.trim().toLowerCase(Locale.ROOT);
        } catch (RuntimeException e) {
            return "";
        }
    }
}