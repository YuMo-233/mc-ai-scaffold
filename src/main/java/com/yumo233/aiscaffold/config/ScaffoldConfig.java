package com.yumo233.aiscaffold.config;

import net.neoforged.neoforge.common.ModConfigSpec;

/**
 * 模组配置（{@code config/aiscaffold.toml}）。
 *
 * <p>注意：NeoForge 在 {@code ModConfig} 真正加载完成前拿到的 {@code ConfigValue} 可能是
 * 未初始化状态，所以运行时统一走 {@link #snapshot()} —— 一份在
 * {@code ModConfigEvent.Loading/Reloading} 里缓存下来的不可变快照。
 */
public final class ScaffoldConfig {

    private ScaffoldConfig() {
    }

    // ------------------------------------------------------------------
    // 配置项定义
    // ------------------------------------------------------------------

    public static final ModConfigSpec SPEC;

    public static final ModConfigSpec.BooleanValue HTTP_ENABLED;
    public static final ModConfigSpec.IntValue HTTP_PORT;
    public static final ModConfigSpec.ConfigValue<String> HTTP_TOKEN;
    public static final ModConfigSpec.IntValue SCHEDULER_MAX_TASKS;
    public static final ModConfigSpec.BooleanValue CLIENT_FORCE_NO_PAUSE;
    public static final ModConfigSpec.BooleanValue CLIENT_SOUND_ENABLED;

    static {
        ModConfigSpec.Builder builder = new ModConfigSpec.Builder()
                .comment("AI Scaffold 配置。改完在游戏里执行 /reload 即可生效（端口需要重启服务端才会变）。");

        builder.push("http")
                .comment("本地 HTTP 调试接口");
        HTTP_ENABLED = builder
                .comment("是否启用本地 HTTP 服务。关掉后所有 /api/* 都会返回 503。")
                .define("enabled", true);
        HTTP_PORT = builder
                .comment("监听端口，<b>只绑定 127.0.0.1</b>，外部访问不了。",
                        "也可以用 JVM 参数 -Daiscaffold.port=xxxx 覆盖。",
                        "如果端口被占用，只会打一条警告日志，游戏照常运行。")
                .defineInRange("port", 25599, 1, 65535);
        HTTP_TOKEN = builder
                .comment("访问令牌，留空表示不做鉴权。",
                        "非空时所有请求都必须带请求头 X-Scaffold-Token: <token>，否则返回 403。")
                .define("token", "");
        builder.pop();

        builder.push("scheduler")
                .comment("定时任务");
        SCHEDULER_MAX_TASKS = builder
                .comment("同时存在的定时任务上限，超过就拒绝新的 schedule 请求。")
                .defineInRange("maxTasks", 1000, 1, 100_000);
        builder.pop();

        builder.push("client")
                .comment("客户端 AI 接管层（只在物理客户端生效）");
        CLIENT_FORCE_NO_PAUSE = builder
                .comment("强制关闭「窗口失焦自动暂停」，让 AI 在后台也能继续 tick。",
                        "对应 Minecraft.getInstance().options.pauseOnLostFocus = false。")
                .define("forceNoPause", true);
        CLIENT_SOUND_ENABLED = builder
                .comment("接管按钮的悬停 / 点击 / 状态切换提示音。关掉后一处都不播（调试静音用）。")
                .define("soundEnabled", true);
        builder.pop();

        SPEC = builder.build();
    }

    // ------------------------------------------------------------------
    // 运行时快照
    // ------------------------------------------------------------------

    /** 一份不可变配置快照。 */
    public record Snapshot(boolean httpEnabled, int httpPort, String httpToken, int schedulerMaxTasks,
                           boolean clientForceNoPause, boolean clientSoundEnabled) {
    }

    private static final Snapshot DEFAULT = new Snapshot(true, 25599, "", 1000, true, true);

    private static volatile Snapshot snapshot = DEFAULT;

    /** 当前生效的配置。配置还没加载时返回默认值。 */
    public static Snapshot snapshot() {
        return snapshot;
    }

    /** 由 {@code ModConfigEvent} 回调调用，把配置值缓存下来。 */
    public static void update(ModConfigSpec spec) {
        try {
            snapshot = new Snapshot(
                    HTTP_ENABLED.get(),
                    HTTP_PORT.get(),
                    HTTP_TOKEN.get() == null ? "" : HTTP_TOKEN.get().trim(),
                    SCHEDULER_MAX_TASKS.get(),
                    CLIENT_FORCE_NO_PAUSE.get(),
                    CLIENT_SOUND_ENABLED.get()
            );
        } catch (RuntimeException e) {
            // 配置还没加载 / 值未初始化时保持默认值，不能让游戏崩
            snapshot = DEFAULT;
        }
    }

    public static void reset() {
        snapshot = DEFAULT;
    }
}
