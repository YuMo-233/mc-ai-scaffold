package com.yumo233.aiscaffold;

import org.slf4j.Logger;

import com.mojang.logging.LogUtils;

import net.neoforged.bus.api.IEventBus;
import net.neoforged.fml.ModContainer;
import net.neoforged.fml.common.Mod;

/**
 * AI Scaffold —— Minecraft 版 ADB（Android Debug Bridge）。
 *
 * <p>这个模组本身不做玩法，只提供一套「AI 可调用的函数注册表」给别的模组复用：
 * 任何模组都可以把自己的功能注册进来，AI（或人）通过本地 HTTP 接口或游戏内
 * {@code /scaffold} 指令查状态、调函数、定时触发。
 *
 * <p>mod id 必须是 {@code aiscaffold}，且与 neoforge.mods.toml 里的 modId 一致。
 */
@Mod(AiScaffoldMod.MODID)
public final class AiScaffoldMod {
    /** 模组 id。 */
    public static final String MODID = "aiscaffold";
    /** 日志。 */
    public static final Logger LOGGER = LogUtils.getLogger();

    public AiScaffoldMod(IEventBus modEventBus, ModContainer modContainer) {
        LOGGER.info("AI Scaffold 已加载");
    }
}
