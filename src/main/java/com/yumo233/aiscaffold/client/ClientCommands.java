package com.yumo233.aiscaffold.client;

import net.minecraft.commands.CommandSourceStack;
import net.minecraft.commands.Commands;
import net.minecraft.network.chat.Component;
import net.neoforged.neoforge.client.ClientCommandHandler;
import net.neoforged.neoforge.client.event.RegisterClientCommandsEvent;
import net.neoforged.neoforge.common.NeoForge;

import java.util.LinkedHashMap;
import java.util.Map;

/**
 * 指令直通（spec §4.4）。
 * <p>
 * {@code POST /api/clientcommand} → {@link #run(String)}：
 * 先尝试客户端指令（{@code ClientCommandHandler.runCommand}），返回 true 表示被客户端
 * 指令处理，记 {@code executed=client}；否则交给服务端（{@code sendCommand}）记
 * {@code executed=server}。{@code ok} 只表示「派发完成」，不代表服务端执行成功
 * （服务端结果是异步回来的）。
 * <p>
 * 这里刻意不用 {@code player.chat("/...")}：那会把内容写进聊天历史并触发聊天事件，
 * 而且服务端会把它当成普通文本再打回来。
 */
public final class ClientCommands {

    private ClientCommands() {
    }

    /** 注册内置客户端指令（{@code RegisterClientCommandsEvent}，挂在主事件总线）。 */
    public static void register() {
        // RegisterClientCommandsEvent 继承的是 net.neoforged.bus.api.Event，
        // 不是 IModBusEvent，只能挂 NeoForge.EVENT_BUS（挂在 mod 总线会直接崩）。
        NeoForge.EVENT_BUS.addListener(ClientCommands::onRegisterClientCommands);
    }

    private static void onRegisterClientCommands(RegisterClientCommandsEvent event) {
        event.getDispatcher().register(
                Commands.literal("aiscaffoldclient")
                        .then(Commands.literal("ping").executes(ctx -> ping(ctx.getSource())))
                        .then(Commands.literal("status").executes(ctx -> status(ctx.getSource()))));
    }

    private static int ping(CommandSourceStack source) {
        int count = ClientDebugState.incrementPing();
        source.sendSuccess(() -> Component.literal("[aiscaffold] 客户端指令通道正常"), false);
        com.yumo233.aiscaffold.core.ScaffoldServer.LOGGER.info("[AI Scaffold] 客户端指令执行成功：/aiscaffoldclient ping（第 {} 次）", count);
        return count;
    }

    private static int status(CommandSourceStack source) {
        source.sendSuccess(() -> Component.literal(
                "[aiscaffold] 客户端指令通道正常，state=" + AiControl.snapshot().get("state")), false);
        return 0;
    }

    /**
     * 执行一条指令（可带前导 {@code /}）。
     *
     * @return {@code {ok:true, executed:"client"|"server", command:"..."}}；
     *         不在世界内返回 {@code {ok:false, error:"not_in_game"}}。
     */
    public static Map<String, Object> run(String rawCommand) {
        net.minecraft.client.Minecraft minecraft = net.minecraft.client.Minecraft.getInstance();
        String command = rawCommand == null ? "" : rawCommand.trim();
        while (command.startsWith("/")) {
            command = command.substring(1).trim();
        }
        if (command.isEmpty()) {
            return error("empty command");
        }
        // 不在世界里时连客户端指令的 SourceStack 都建不出来（getSource() 取 Minecraft.player）
        if (minecraft.getConnection() == null) {
            return error("not_in_game");
        }
        boolean handledByClient;
        try {
            handledByClient = ClientCommandHandler.runCommand(command);
        } catch (RuntimeException e) {
            // 客户端指令语法错误：交还服务端，不让调用方拿到 500
            com.yumo233.aiscaffold.core.ScaffoldServer.LOGGER.debug("[AI Scaffold] 客户端指令执行异常，尝试交给服务端：{}", e.getMessage());
            handledByClient = false;
        }
        Map<String, Object> out = new LinkedHashMap<>();
        out.put("ok", true);
        if (handledByClient) {
            out.put("executed", "client");
        } else {
            try {
                minecraft.getConnection().sendCommand(command);
            } catch (RuntimeException e) {
                return error("send failed: " + com.yumo233.aiscaffold.core.FunctionRegistry.errorMessage(e));
            }
            out.put("executed", "server");
        }
        out.put("command", command);
        return out;
    }

    private static Map<String, Object> error(String message) {
        Map<String, Object> out = new LinkedHashMap<>();
        out.put("ok", false);
        out.put("error", message);
        return out;
    }
}
