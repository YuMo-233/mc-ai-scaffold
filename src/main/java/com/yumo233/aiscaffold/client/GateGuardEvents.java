package com.yumo233.aiscaffold.client;

import com.yumo233.aiscaffold.AiScaffoldMod;
import com.yumo233.aiscaffold.config.ScaffoldConfig;
import net.minecraft.client.Minecraft;
import net.neoforged.api.distmarker.Dist;
import net.neoforged.bus.api.SubscribeEvent;
import net.neoforged.fml.common.EventBusSubscriber;
import net.neoforged.fml.event.lifecycle.FMLClientSetupEvent;
import net.neoforged.fml.loading.FMLPaths;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Instant;

/**
 * 启动护栏 A 的落点：在 {@link FMLClientSetupEvent} 里跑一次 {@link GateGuard} 自检。
 *
 * <p>为什么是这个事件：
 * <ul>
 *   <li>它由 {@code ClientModLoader.begin(...)} 在 {@code Minecraft.<init>} 内部触发，
 *       此时渲染线程已经就位、{@code gameDirectory} 已确定，但 <b>还没有任何界面</b>（连主菜单都没建）；
 *   <li>NeoForge 在 1.20.4+ 已经把这个事件做成「在客户端主线程同步执行」，所以这里可以直接读文件、打日志。
 * </ul>
 *
 * <p>拒绝的方式：先打一段人能看懂的中文日志（带 {@link GateGuard#MARK}），再抛
 * {@link IllegalStateException}。异常会从 {@code ClientModLoader.begin} 冒到 {@code Minecraft.<init>}
 * 之外，NeoForge 会把它包成一次性弹出的加载失败界面（{@link LoadingErrorScreen} 那条线），
 * 进程直接结束——既不会静默退出，也绝不会进主菜单。这是「最不容易被吞」的一档。
 */
@EventBusSubscriber(modid = AiScaffoldMod.MODID, bus = EventBusSubscriber.Bus.MOD, value = Dist.CLIENT)
public final class GateGuardEvents {

    private static final Logger LOGGER = LoggerFactory.getLogger("AI Scaffold");

    /** 系统属性名：`-Daiscaffold.gateGuard=off` 直接关掉护栏。 */
    public static final String BYPASS_PROPERTY = "aiscaffold.gateGuard";

    /** 只跑一次（事件理论上只来一次，但多个 mod 重复触发时别重复干活）。 */
    private static boolean checked;

    private GateGuardEvents() {
    }

    @SubscribeEvent
    public static void onClientSetup(FMLClientSetupEvent event) {
        if (checked) {
            return;
        }
        checked = true;
        // config 在这一步之前就已经由 NeoForge 加载好（ModConfigEvent 早于 common/client setup）
        runCheck(currentGameDir());
    }

    /** 拆出来方便单测/调试时直接调。 */
    public static void runCheck(Path gameDir) {
        String bypass = System.getProperty(BYPASS_PROPERTY);
        if (bypass != null && isFalsey(bypass)) {
            LOGGER.warn("[aiscaffold] gate guard DISABLED by -D{}=off (系统属性). 正常进游戏，不检查窗口坑位。",
                    BYPASS_PROPERTY, bypass);
            return;
        }
        ScaffoldConfig.Snapshot snapshot = ScaffoldConfig.snapshot();
        if (!snapshot.clientGateGuard()) {
            LOGGER.warn("[aiscaffold] gate guard DISABLED by config client.gateGuard=false. 正常进游戏，不检查窗口坑位。");
            return;
        }

        Path gateRoot = GateGuard.resolveRoot(snapshot.clientGateRoot());
        GateGuard.Decision decision = GateGuard.check(gateRoot, gameDir.toString(), Instant.now());
        if (decision.allowed()) {
            LOGGER.info(GateGuard.allowLog(decision, gateRoot));
            return;
        }

        // 拒绝：先把话说清楚，再让进程死透
        for (String line : GateGuard.denialLog(decision, gateRoot, gameDir.toString(), escapeHint(snapshot))) {
            LOGGER.error(line);
        }
        throw new IllegalStateException(
                "[aiscaffold] " + GateGuard.MARK + " - no window slot for this client ("
                        + decision.verdict() + "): " + decision.detail()
                        + " | fix: " + GateGuard.remedyCommand(gameDir.toString()));
    }

    /**
     * 本客户端的游戏目录。{@code Minecraft.getInstance().gameDirectory} 是实际生效的那个
     * （{@code --gameDir} 参数会改它）；取不到时退回 {@code FMLPaths.GAMEDIR}（NeoForge 开发环境下就是 {@code run/}）。
     */
    public static Path currentGameDir() {
        Minecraft mc = Minecraft.getInstance();
        if (mc != null && mc.gameDirectory != null) {
            return mc.gameDirectory.toPath().toAbsolutePath().normalize();
        }
        return FMLPaths.GAMEDIR.get().toAbsolutePath().normalize();
    }

    private static String escapeHint(ScaffoldConfig.Snapshot snapshot) {
        StringBuilder sb = new StringBuilder();
        sb.append("-D").append(BYPASS_PROPERTY).append("=off");
        Path toml = FMLPaths.CONFIGDIR.get().resolve("aiscaffold-common.toml");
        sb.append("，或改 ").append(toml);
        if (Files.isRegularFile(toml)) {
            sb.append("（在 [client] 段写 gateGuard = false）");
        }
        sb.append("，当前 config 值=").append(snapshot.clientGateGuard());
        return sb.toString();
    }

    private static boolean isFalsey(String v) {
        String s = v.trim();
        return s.equalsIgnoreCase("off") || s.equalsIgnoreCase("false") || s.equals("0") || s.equalsIgnoreCase("no");
    }
}
