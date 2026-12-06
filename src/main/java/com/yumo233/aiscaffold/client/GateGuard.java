package com.yumo233.aiscaffold.client;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.OffsetDateTime;
import java.time.ZoneId;
import java.time.ZonedDateTime;
import java.time.format.DateTimeParseException;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * 客户端启动护栏 A（工单 Item 112）：<b>没有窗口坑位就不许启动</b>。
 *
 * <p>背景：{@code bin/mcgate.ps1} 是「同机只许一个客户端」的闸门，而 {@code visual-1} 只有一个槽。
 * 有人直接 {@code gradlew runClient} 绕过 {@code mcadb} 时完全不经过闸门，于是同机出现第二个客户端。
 * 本类让客户端 mod 自己在启动早期自检槽位，占不到就拒绝进游戏。
 *
 * <p>判定依据完全复用 {@code mcgate} 已经在维护的文件：{@code <gateRoot>/visual-1/owner.txt}
 * （{@code bin/mcgate.ps1} 的 {@code Write-Owner} 写的就是这个）。
 * gateRoot 探测顺序与 {@code mcgate.ps1} 保持一致：
 * <ol>
 *   <li>系统属性 {@code -Dmcgate.root=...}（config 里的 {@code client.gateRoot} 可以整体覆盖它）</li>
 *   <li>环境变量 {@code MCGATE_ROOT}</li>
 *   <li>旧版写死的根 {@code C:\Users\Administrator\.mc-dev-gate}（存在才用，不丢已有现场）</li>
 *   <li>当前用户的 {@code %LOCALAPPDATA%\mc-dev-gate}（别人 clone 下来能直接用）</li>
 * </ol>
 *
 * <p>本类刻意做成<b>不依赖 Minecraft / NeoForge 的纯逻辑 + 一点点文件 IO</b>，
 * 方便 {@code src/test} 里的纯函数单测（路径规范化、大小写、斜杠、引号、父子目录容错、deadline、缺文件）。
 */
public final class GateGuard {

    private GateGuard() {
    }

    // ------------------------------------------------------------------ 常量

    /** 只有这个 kind 的槽才算「有一个窗口」。headless 槽不参与客户端自检。 */
    public static final String REQUIRED_KIND = "visual";
    /** 第一个窗口槽的目录名（mcgate --visual-slots 默认 1）。 */
    public static final String SLOT_DIR = "visual-1";
    /** 槽位信息文件名，和 mcgate.ps1 的 Write-Owner 一致。 */
    public static final String OWNER_FILE = "owner.txt";

    /** 日志里那一行 MARK，用来在几百行日志里一眼定位「这次是被护栏拦下的」。 */
    public static final String MARK = "MARK aiscaffold.gate_guard.denied";

    private static final String LEGACY_ROOT = "C:\\Users\\Administrator\\.mc-dev-gate";

    // ------------------------------------------------------------------ 数据结构

    /** owner.txt 的内容（{@code key=value} 每行一条，UTF-8，PowerShell 5.1 可能带 BOM）。 */
    public record SlotOwner(String holder, String kind, String pid, String start,
                            String deadline, String rundir, String clientpid, String idlecheck) {

        public static SlotOwner parse(String text) {
            if (text == null) {
                return null;
            }
            Map<String, String> map = new LinkedHashMap<>();
            for (String line : text.split("\\r?\\n")) {
                int i = line.indexOf('=');
                if (i <= 0) {
                    continue;
                }
                String key = stripBom(line.substring(0, i).trim()).trim();
                String value = line.substring(i + 1).trim();
                // `cmd //c "... --run-dir \"C:/x\""` 会把引号原样传进来（mcgate.ps1 也专门 strip 过一遍）
                value = stripQuotes(value).trim();
                if (!key.isEmpty()) {
                    map.put(key, value);
                }
            }
            if (map.isEmpty()) {
                return null;
            }
            return new SlotOwner(
                    map.getOrDefault("holder", ""),
                    map.getOrDefault("kind", ""),
                    map.getOrDefault("pid", ""),
                    map.getOrDefault("start", ""),
                    map.getOrDefault("deadline", ""),
                    map.getOrDefault("rundir", ""),
                    map.getOrDefault("clientpid", ""),
                    map.getOrDefault("idlecheck", ""));
        }
    }

    public enum Verdict {
        /** 放行。 */
        ALLOW,
        /** owner.txt 不存在。 */
        NO_OWNER_FILE,
        /** owner.txt 存在但是空/解析不出来。 */
        BAD_OWNER_FILE,
        /** kind 不是 visual（headless 槽不算窗口）。 */
        KIND_NOT_VISUAL,
        /** 本客户端的游戏目录和槽位里的 rundir 对不上。 */
        RUNDIR_MISMATCH,
        /** owner.txt 没写 deadline（没人看着这个槽）。 */
        NO_DEADLINE,
        /** deadline 已过。 */
        DEADLINE_PASSED,
        /** 读 owner.txt 出 IO 异常。 */
        IO_ERROR
    }

    /** 一次自检的结果。{@code matchedPath} 记录是 exact / parent / child 哪一种目录关系。 */
    public record Decision(Verdict verdict, String detail, String matchedPath, SlotOwner owner) {
        public boolean allowed() {
            return verdict == Verdict.ALLOW;
        }
    }

    // ------------------------------------------------------------------ 纯函数

    /**
     * 规范化路径，便于比较：去首尾空白与引号、反斜杠转正斜杠、收掉重复斜杠、去掉结尾斜杠，
     * 盘符统一大写。不碰大小写——比较时统一走 {@link #samePath}（Windows 文件系统大小写不敏感）。
     */
    public static String normalize(String raw) {
        if (raw == null) {
            return "";
        }
        String s = stripQuotes(raw.trim()).trim();
        if (s.isEmpty()) {
            return "";
        }
        s = s.replace('\\', '/');
        while (s.contains("//")) {
            s = s.replace("//", "/");
        }
        while (s.length() > 1 && s.endsWith("/")) {
            s = s.substring(0, s.length() - 1);
        }
        if (s.length() >= 2 && s.charAt(1) == ':') {
            s = Character.toUpperCase(s.charAt(0)) + s.substring(1);
        }
        return s;
    }

    /** 去掉 PowerShell 写文件可能带上的 UTF-8 BOM。 */
    private static String stripBom(String s) {
        return s.startsWith("\uFEFF") ? s.substring(1) : s;
    }

    /** 去掉成对的首尾双引号 / 单引号。 */
    public static String stripQuotes(String s) {
        if (s == null) {
            return "";
        }
        String t = s;
        if (t.length() >= 2 && t.charAt(0) == '"' && t.charAt(t.length() - 1) == '"') {
            t = t.substring(1, t.length() - 1);
        } else if (t.length() >= 2 && t.charAt(0) == '\'' && t.charAt(t.length() - 1) == '\'') {
            t = t.substring(1, t.length() - 1);
        }
        return t;
    }

    /** 两个路径是否指向同一个目录（大小写 / 斜杠 / 引号 / 结尾斜杠都不敏感）。 */
    public static boolean samePath(String a, String b) {
        String x = normalize(a);
        String y = normalize(b);
        return !x.isEmpty() && !y.isEmpty() && x.equalsIgnoreCase(y);
    }

    /**
     * {@code child} 是不是 {@code parent} 的直接子目录（中间只差一层）。
     * 用来给「rundir 和 gameDir 差一层」兜底：有些工作区 mcadb 记的 rundir 是 {@code <ws>}，
     * 客户端的 gameDir 是 {@code <ws>/run}。
     */
    public static boolean isDirectChild(String child, String parent) {
        String c = normalize(child);
        String p = normalize(parent);
        if (c.isEmpty() || p.isEmpty() || c.equalsIgnoreCase(p)) {
            return false;
        }
        String prefix = p + "/";
        return c.length() > prefix.length()
                && c.regionMatches(true, 0, prefix, 0, prefix.length())
                && c.indexOf('/', prefix.length()) < 0;
    }

    /**
     * 核心判定。纯函数，好测：
     * <ul>
     *   <li>owner 为空 → NO_OWNER_FILE</li>
     *   <li>kind 不是 visual → KIND_NOT_VISUAL</li>
     *   <li>rundir 和 gameDir 规范化后不相等（也不是直接父子）→ RUNDIR_MISMATCH</li>
     *   <li>rundir 缺 deadline → NO_DEADLINE</li>
     *   <li>deadline 已过期 → DEADLINE_PASSED</li>
     *   <li>其余 → ALLOW（{@code matchedPath} 写 exact / parent / child）</li>
     * </ul>
     */
    public static Decision evaluate(SlotOwner owner, String gameDir, Instant now) {
        if (owner == null) {
            return new Decision(Verdict.NO_OWNER_FILE, "owner.txt 不存在（= 没有任何窗口坑位被占下）", null, null);
        }
        String kind = owner.kind() == null ? "" : owner.kind().trim();
        if (!REQUIRED_KIND.equalsIgnoreCase(kind)) {
            return new Decision(Verdict.KIND_NOT_VISUAL,
                    "槽位 kind=" + kind + "，不是 " + REQUIRED_KIND + "（headless 槽不算窗口坑位）",
                    null, owner);
        }
        String game = normalize(gameDir);
        String rundir = normalize(owner.rundir());
        String match = null;
        if (samePath(game, rundir)) {
            match = "exact";
        } else if (isDirectChild(game, rundir)) {
            // owner 记的 rundir 是 <ws>，本客户端 gameDir 是 <ws>/run
            match = "parent";
        } else if (isDirectChild(rundir, game)) {
            // owner 记的 rundir 是 <ws>/run/xxx，本客户端 gameDir 是 <ws>/run
            match = "child";
        }
        if (match == null) {
            return new Decision(Verdict.RUNDIR_MISMATCH,
                    "槽位 rundir=" + (owner.rundir().isEmpty() ? "(空)" : owner.rundir())
                            + "，本客户端游戏目录=" + (gameDir == null ? "(空)" : gameDir)
                            + "，两者规范化后不是同一个目录（也不是直接父子）",
                    null, owner);
        }
        Instant deadline = parseInstant(owner.deadline());
        if (deadline == null) {
            return new Decision(Verdict.NO_DEADLINE, "owner.txt 没写 deadline，没人看着这个槽", null, owner);
        }
        if (!now.isBefore(deadline)) {
            Duration over = Duration.between(deadline, now);
            return new Decision(Verdict.DEADLINE_PASSED,
                    "deadline=" + owner.deadline() + " 已过期 " + over.toSeconds() + "s（" + over.toMinutes() + " 分钟）",
                    match, owner);
        }
        Duration left = Duration.between(now, deadline);
        return new Decision(Verdict.ALLOW,
                "窗口坑位 OK：holder=" + owner.holder()
                        + " clientpid=" + (owner.clientpid().isEmpty() ? owner.pid() : owner.clientpid())
                        + " 剩余 " + left.toSeconds() + "s",
                match, owner);
    }

    /** owner.txt 文本 + gameDir → Decision。{@code ownerText} 为 null 表示文件不存在。 */
    public static Decision evaluateText(String ownerText, String gameDir, Instant now) {
        SlotOwner owner = SlotOwner.parse(ownerText);
        if (owner == null) {
            return new Decision(ownerText == null ? Verdict.NO_OWNER_FILE : Verdict.BAD_OWNER_FILE,
                    ownerText == null ? "owner.txt 不存在（= 没有任何窗口坑位被占下）" : "owner.txt 存在但空/解析不出任何字段",
                    null, null);
        }
        return evaluate(owner, gameDir, now);
    }

    /** 解析 mcgate 写的 deadline（{@code ToString("o")}，可能是 UTC 的 Z，也可能带 +08:00 偏移）。 */
    public static Instant parseInstant(String raw) {
        if (raw == null) {
            return null;
        }
        String s = raw.trim();
        if (s.isEmpty()) {
            return null;
        }
        try {
            return Instant.parse(s);
        } catch (DateTimeParseException ignored) {
            // 往下试
        }
        try {
            return OffsetDateTime.parse(s).toInstant();
        } catch (DateTimeParseException ignored) {
            // 往下试
        }
        try {
            return ZonedDateTime.parse(s).toInstant();
        } catch (DateTimeParseException ignored) {
            // 往下试
        }
        try {
            // 只有日期时间没有时区：按本机时区解释（兜底，mcgate 不会写成这样）
            return LocalDateTime.parse(s).atZone(ZoneId.systemDefault()).toInstant();
        } catch (DateTimeParseException ignored) {
            return null;
        }
    }

    // ------------------------------------------------------------------ IO

    /** gateRoot 解析顺序见类注释；{@code configValue} 非空时优先（config 覆盖）。 */
    public static Path resolveRoot(String configValue) {
        if (configValue != null && !configValue.trim().isEmpty()) {
            return Paths.get(stripQuotes(configValue.trim()));
        }
        String prop = System.getProperty("mcgate.root");
        if (prop != null && !prop.trim().isEmpty()) {
            return Paths.get(stripQuotes(prop.trim()));
        }
        String env = System.getenv("MCGATE_ROOT");
        if (env != null && !env.trim().isEmpty()) {
            return Paths.get(stripQuotes(env.trim()));
        }
        Path legacy = Paths.get(LEGACY_ROOT);
        if (Files.isDirectory(legacy)) {
            return legacy;
        }
        String localAppData = System.getenv("LOCALAPPDATA");
        if (localAppData != null && !localAppData.trim().isEmpty()) {
            return Paths.get(localAppData.trim(), "mc-dev-gate");
        }
        return legacy;
    }

    /** owner.txt 的完整路径：{@code <gateRoot>/visual-1/owner.txt}。 */
    public static Path ownerFile(Path gateRoot) {
        return gateRoot.resolve(SLOT_DIR).resolve(OWNER_FILE);
    }

    /** 读 owner.txt 并判定。文件不存在 → NO_OWNER_FILE；读失败 → IO_ERROR。 */
    public static Decision check(Path gateRoot, String gameDir, Instant now) {
        Path file = ownerFile(gateRoot);
        if (!Files.isRegularFile(file)) {
            return new Decision(Verdict.NO_OWNER_FILE, "owner.txt 不存在：" + file, null, null);
        }
        try {
            String text = new String(Files.readAllBytes(file), StandardCharsets.UTF_8);
            return evaluateText(text, gameDir, now);
        } catch (IOException e) {
            return new Decision(Verdict.IO_ERROR, "读 " + file + " 失败：" + e, null, null);
        }
    }

    // ------------------------------------------------------------------ 日志 / 补救

    /** 给人类抄走的一条补救命令。 */
    public static String remedyCommand(String runDir) {
        return "mcgate acquire --holder ai-client --kind visual --run-dir \"" + runDir + "\" --hold 30";
    }

    /**
     * 拒绝时打的那一段日志（含 MARK）。返回文本方便单测断言「日志里一定有这条」。
     * {@code extra} 用来补逃生开关提示。
     */
    public static List<String> denialLog(Decision decision, Path gateRoot, String gameDir, String extra) {
        List<String> lines = new ArrayList<>();
        lines.add("==================================================================");
        lines.add("[aiscaffold] " + MARK);
        lines.add("[aiscaffold] 本客户端拒绝启动：没有可用的窗口坑位（mcgate visual-1）。");
        lines.add("[aiscaffold] reason   : " + decision.verdict() + " - " + decision.detail());
        lines.add("[aiscaffold] this dir : " + gameDir + "  (= FMLPaths.GAMEDIR / NeoForge 的 run/)");
        lines.add("[aiscaffold] gate root: " + gateRoot + " -> " + ownerFile(gateRoot));
        SlotOwner owner = decision.owner();
        if (owner != null) {
            lines.add("[aiscaffold] slot     : holder=" + owner.holder()
                    + " kind=" + owner.kind() + " pid=" + owner.pid() + " clientpid=" + owner.clientpid()
                    + " rundir=" + owner.rundir() + " deadline=" + owner.deadline());
        }
        lines.add("[aiscaffold] 补救命令（把本客户端的游戏目录占下来，再重新启动即可进游戏）：");
        lines.add("[aiscaffold]   " + remedyCommand(gameDir));
        lines.add("[aiscaffold] 临时让位：mcgate release --holder " + (owner == null ? "<holder>" : owner.holder()));
        if (extra != null && !extra.isEmpty()) {
            lines.add("[aiscaffold] 逃生开关 : " + extra);
        }
        lines.add("==================================================================");
        return lines;
    }

    /** 放行时打的那条 INFO。 */
    public static String allowLog(Decision decision, Path gateRoot) {
        return "[aiscaffold] 窗口坑位放行：slot=" + SLOT_DIR + " 路径匹配=" + decision.matchedPath()
                + " " + decision.detail() + " owner=" + ownerFile(gateRoot);
    }
}