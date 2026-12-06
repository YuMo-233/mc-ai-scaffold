package com.yumo233.aiscaffold.client;

import com.yumo233.aiscaffold.client.GateGuard.Decision;
import com.yumo233.aiscaffold.client.GateGuard.SlotOwner;
import com.yumo233.aiscaffold.client.GateGuard.Verdict;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Instant;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * 启动护栏 A 的纯函数单测：坑位匹配逻辑。
 *
 * <p>被测的 {@link GateGuard} 不 import 任何 {@code net.minecraft} 类型，所以能在纯 JVM 里跑。
 * 覆盖：路径相等（大小写 / 斜杠 / 引号 / 结尾斜杠 / 盘符）、父子目录容错、
 * kind 不对、deadline 过期 / 缺失、owner.txt 缺失 / 空文件 / 读不了、补救命令、日志内容。
 */
class GateGuardTest {

    private static final String RUN = "C:/Users/Administrator/orca/workspaces/mc-ai-scaffold/client-guards/run";
    private static final Instant NOW = Instant.parse("2026-12-07T00:00:00Z");

    private static SlotOwner owner(String kind, String rundir, String deadline) {
        return new SlotOwner("ai-client", kind, "4242", "2026-12-06T23:00:00Z", deadline, rundir, "5150", "C:/x/run");
    }

    private static String ownerText(String kind, String rundir, String deadline) {
        return "holder=ai-client\nkind=" + kind + "\npid=4242\nstart=2026-12-06T23:00:00Z\n"
                + "deadline=" + deadline + "\nrundir=" + rundir + "\nclientpid=5150\nidlecheck=C:/x/run\n";
    }

    private static final String FUTURE = "2026-12-07T02:00:00Z";
    private static final String PAST = "2026-12-06T23:30:00Z";

    // ------------------------------------------------------------------
    // 路径规范化
    // ------------------------------------------------------------------

    @Test
    @DisplayName("normalize：反斜杠、重复斜杠、结尾斜杠、首尾引号、首尾空白都被抹平，盘符大写")
    void normalizesPath() {
        assertEquals("C:/Users/Administrator/x/run", GateGuard.normalize(" c:\\Users\\Administrator\\x\\run\\ "));
        assertEquals("C:/Users/Administrator/x/run", GateGuard.normalize("\"C:/Users//Administrator/x/run/\""));
        assertEquals("C:/Users/Administrator/x/run", GateGuard.normalize("'C:/Users/Administrator/x/run'"));
        assertEquals("", GateGuard.normalize(null));
        assertEquals("", GateGuard.normalize("   "));
    }

    @Test
    @DisplayName("samePath：大小写 / 斜杠方向 / 引号 / 结尾斜杠都不敏感")
    void samePathIsLenient() {
        assertTrue(GateGuard.samePath(RUN, RUN));
        assertTrue(GateGuard.samePath(RUN, RUN.toLowerCase()));
        assertTrue(GateGuard.samePath(RUN, RUN.replace('/', '\\')));
        assertTrue(GateGuard.samePath(RUN + "/", "\"" + RUN + "\""));
        assertTrue(GateGuard.samePath("c:/users/administrator/x", "C:\\Users\\Administrator\\x"));
        assertFalse(GateGuard.samePath(RUN, "C:/somewhere/else"));
        assertFalse(GateGuard.samePath(null, RUN));
    }

    // ------------------------------------------------------------------
    // 放行
    // ------------------------------------------------------------------

    @Test
    @DisplayName("rundir 与 gameDir 完全一致 + deadline 未到 → 放行")
    void allowsOnExactMatch() {
        Decision d = GateGuard.evaluate(owner("visual", RUN, FUTURE), RUN, NOW);
        assertTrue(d.allowed(), d.detail());
        assertEquals("exact", d.matchedPath());
        assertEquals(Verdict.ALLOW, d.verdict());
        assertTrue(d.detail().contains("holder=ai-client"), d.detail());
    }

    @Test
    @DisplayName("大小写不同也算同一个目录（Windows 文件系统不敏感）")
    void allowsCaseInsensitive() {
        Decision d = GateGuard.evaluate(owner("visual", RUN.toUpperCase(), FUTURE), RUN.toLowerCase(), NOW);
        assertTrue(d.allowed(), d.detail());
        assertEquals("exact", d.matchedPath());
    }

    @Test
    @DisplayName("斜杠方向 + 结尾斜杠不同也算同一个目录")
    void allowsSlashAndQuoteVariants() {
        Decision d = GateGuard.evaluateText(
                ownerText("visual", "\"" + RUN.replace('/', '\\') + "\\\\\"", FUTURE), RUN, NOW);
        assertTrue(d.allowed(), d.detail());
    }

    @Test
    @DisplayName("父子目录容错：owner 记 <ws>、客户端 gameDir 是 <ws>/run → parent")
    void allowsOwnerParentDirectory() {
        String ws = "C:/Users/Administrator/orca/workspaces/mc-ai-scaffold/client-guards";
        Decision d = GateGuard.evaluate(owner("visual", ws, FUTURE), ws + "/run", NOW);
        assertTrue(d.allowed(), d.detail());
        assertEquals("parent", d.matchedPath());
    }

    @Test
    @DisplayName("父子目录容错：owner 记 <ws>/run/子目录、客户端 gameDir 是 <ws>/run → child")
    void allowsOwnerChildDirectory() {
        String ws = "C:/Users/Administrator/orca/workspaces/mc-ai-scaffold/client-guards";
        Decision d = GateGuard.evaluate(owner("visual", ws + "/run/somewhere", FUTURE), ws + "/run", NOW);
        assertTrue(d.allowed(), d.detail());
        assertEquals("child", d.matchedPath());
    }

    @Test
    @DisplayName("deadline 刚好等于 now 也算过期（now 不早于 deadline）")
    void deadlineBoundaryIsExpired() {
        Decision d = GateGuard.evaluate(owner("visual", RUN, NOW.toString()), RUN, NOW);
        assertEquals(Verdict.DEADLINE_PASSED, d.verdict());
    }

    @Test
    @DisplayName("deadline 带 +08:00 偏移也能解析（mcgate 用 ToString(\"o\")，可能带偏移）")
    void parsesOffsetDeadline() {
        Decision d = GateGuard.evaluate(owner("visual", RUN, "2026-12-07T09:00:00+08:00"), RUN, NOW);
        assertTrue(d.allowed(), d.detail());
    }

    // ------------------------------------------------------------------
    // 拒绝
    // ------------------------------------------------------------------

    @Test
    @DisplayName("owner.txt 不存在 → NO_OWNER_FILE")
    void deniesWhenNoOwnerFile() {
        Decision d = GateGuard.evaluateText(null, RUN, NOW);
        assertEquals(Verdict.NO_OWNER_FILE, d.verdict());
        assertFalse(d.allowed());
    }

    @Test
    @DisplayName("owner.txt 空文件 / 全是垃圾 → BAD_OWNER_FILE")
    void deniesWhenOwnerFileGarbage() {
        assertEquals(Verdict.BAD_OWNER_FILE, GateGuard.evaluateText("", RUN, NOW).verdict());
        assertEquals(Verdict.BAD_OWNER_FILE, GateGuard.evaluateText("no equals signs here", RUN, NOW).verdict());
    }

    @Test
    @DisplayName("kind 是 headless → KIND_NOT_VISUAL（headless 槽不算窗口坑位）")
    void deniesHeadlessKind() {
        Decision d = GateGuard.evaluate(owner("headless", RUN, FUTURE), RUN, NOW);
        assertEquals(Verdict.KIND_NOT_VISUAL, d.verdict());
        assertFalse(d.allowed());
    }

    @Test
    @DisplayName("kind 大小写不敏感：VISUAL 也认")
    void kindIsCaseInsensitive() {
        assertTrue(GateGuard.evaluate(owner("VISUAL", RUN, FUTURE), RUN, NOW).allowed());
    }

    @Test
    @DisplayName("rundir 指向别人的 run → RUNDIR_MISMATCH")
    void deniesOtherRunDir() {
        Decision d = GateGuard.evaluate(owner("visual", "D:/app/小游戏mod/run", FUTURE), RUN, NOW);
        assertEquals(Verdict.RUNDIR_MISMATCH, d.verdict());
        assertFalse(d.allowed());
        assertEquals("D:/app/小游戏mod/run", d.owner().rundir());
    }

    @Test
    @DisplayName("只差更深一层（孙子目录）不算父子容错 → RUNDIR_MISMATCH")
    void deniesGrandChild() {
        String ws = "C:/Users/Administrator/orca/workspaces/mc-ai-scaffold/client-guards";
        Decision d = GateGuard.evaluate(owner("visual", ws + "/a/b", FUTURE), ws, NOW);
        assertEquals(Verdict.RUNDIR_MISMATCH, d.verdict());
    }

    @Test
    @DisplayName("deadline 已过期 → DEADLINE_PASSED")
    void deniesExpiredDeadline() {
        Decision d = GateGuard.evaluate(owner("visual", RUN, PAST), RUN, NOW);
        assertEquals(Verdict.DEADLINE_PASSED, d.verdict());
        assertTrue(d.detail().contains("过期"), d.detail());
    }

    @Test
    @DisplayName("deadline 缺失 / 解析不了 → NO_DEADLINE")
    void deniesMissingDeadline() {
        assertEquals(Verdict.NO_DEADLINE, GateGuard.evaluate(owner("visual", RUN, ""), RUN, NOW).verdict());
        assertEquals(Verdict.NO_DEADLINE, GateGuard.evaluate(owner("visual", RUN, "not-a-time"), RUN, NOW).verdict());
    }

    // ------------------------------------------------------------------
    // 文件 IO（临时目录里造真实的 owner.txt）
    // ------------------------------------------------------------------

    @Test
    @DisplayName("check：<root>/visual-1/owner.txt 不存在 → NO_OWNER_FILE")
    void checkMissingFile(@TempDir Path root) {
        Decision d = GateGuard.check(root, RUN, NOW);
        assertEquals(Verdict.NO_OWNER_FILE, d.verdict());
        assertTrue(GateGuard.ownerFile(root).toString().replace('\\', '/').endsWith("visual-1/owner.txt"));
    }

    @Test
    @DisplayName("check：读到真实文件（带 BOM、CRLF、带引号的 rundir）→ 放行")
    void checkRealFileWithBom(@TempDir Path root) throws IOException {
        Path slot = root.resolve("visual-1");
        Files.createDirectories(slot);
        String text = "\uFEFF" + ownerText("visual", "\"" + RUN + "\"", FUTURE).replace("\n", "\r\n");
        Files.write(slot.resolve("owner.txt"), text.getBytes(StandardCharsets.UTF_8));
        Decision d = GateGuard.check(root, RUN, NOW);
        assertTrue(d.allowed(), d.verdict() + " - " + d.detail());
    }

    @Test
    @DisplayName("check：文件在但 deadline 过期 → DEADLINE_PASSED")
    void checkExpiredFile(@TempDir Path root) throws IOException {
        Path slot = root.resolve("visual-1");
        Files.createDirectories(slot);
        Files.write(slot.resolve("owner.txt"), ownerText("visual", RUN, PAST).getBytes(StandardCharsets.UTF_8));
        assertEquals(Verdict.DEADLINE_PASSED, GateGuard.check(root, RUN, NOW).verdict());
    }

    // ------------------------------------------------------------------
    // owner.txt 解析
    // ------------------------------------------------------------------

    @Test
    @DisplayName("parse：mcgate 写出来的八个字段都能读到，值里的引号被剥掉")
    void parsesOwnerFields() {
        SlotOwner o = SlotOwner.parse(ownerText("visual", "\"C:/a b/run\"", FUTURE));
        assertNotNull(o);
        assertEquals("ai-client", o.holder());
        assertEquals("visual", o.kind());
        assertEquals("4242", o.pid());
        assertEquals("5150", o.clientpid());
        assertEquals("C:/a b/run", o.rundir());
        assertEquals(FUTURE, o.deadline());
    }

    @Test
    @DisplayName("parse：null / 空文本 → null")
    void parsesNullOrEmpty() {
        assertNull(SlotOwner.parse(null));
        assertNull(SlotOwner.parse(""));
    }

    @Test
    @DisplayName("parseInstant：Instant / 偏移 / 本地时间都能吃，垃圾返回 null")
    void parsesInstants() {
        assertEquals(NOW, GateGuard.parseInstant("2026-12-07T00:00:00Z"));
        assertEquals(NOW, GateGuard.parseInstant("2026-12-07T08:00:00+08:00"));
        assertNotNull(GateGuard.parseInstant("2026-12-07T00:00:00"));
        assertNull(GateGuard.parseInstant("garbage"));
        assertNull(GateGuard.parseInstant(""));
        assertNull(GateGuard.parseInstant(null));
    }

    // ------------------------------------------------------------------
    // 日志 / 补救命令
    // ------------------------------------------------------------------

    @Test
    @DisplayName("拒绝日志：带 MARK、带补救命令、带逃生开关提示")
    void denialLogIsActionable() {
        Decision d = GateGuard.evaluate(owner("visual", "D:/other/run", FUTURE), RUN, NOW);
        var lines = GateGuard.denialLog(d, Path.of("C:/gate"), RUN, "-Daiscaffold.gateGuard=off");
        String all = String.join("\n", lines);
        assertTrue(all.contains(GateGuard.MARK), all);
        assertTrue(all.contains("RUNDIR_MISMATCH"), all);
        assertTrue(all.contains("mcgate acquire --holder ai-client --kind visual --run-dir \"" + RUN + "\" --hold 30"), all);
        assertTrue(all.contains("-Daiscaffold.gateGuard=off"), all);
        assertTrue(all.contains("visual-1"), all);
    }

    @Test
    @DisplayName("放行日志：写明匹配方式和持有者")
    void allowLogMentionsHolder() {
        Decision d = GateGuard.evaluate(owner("visual", RUN, FUTURE), RUN, NOW);
        String log = GateGuard.allowLog(d, Path.of("C:/gate"));
        assertTrue(log.contains("放行"), log);
        assertTrue(log.contains("匹配=exact"), log);
        assertTrue(log.contains("holder=ai-client"), log);
    }

    @Test
    @DisplayName("remedyCommand：给的正是工单要的那条命令形状")
    void remedyCommandShape() {
        assertEquals("mcgate acquire --holder ai-client --kind visual --run-dir \"" + RUN + "\" --hold 30",
                GateGuard.remedyCommand(RUN));
    }

    // ------------------------------------------------------------------
    // gateRoot 探测
    // ------------------------------------------------------------------

    @Test
    @DisplayName("resolveRoot：config 非空时优先于系统属性")
    void configValueWins() {
        Path p = GateGuard.resolveRoot("C:/custom/gate");
        assertEquals("C:/custom/gate", p.toString().replace('\\', '/'));
    }

    @Test
    @DisplayName("resolveRoot：config 空时读系统属性 -Dmcgate.root")
    void systemPropertyUsed() {
        String old = System.getProperty("mcgate.root");
        try {
            System.setProperty("mcgate.root", "C:/from/prop");
            assertEquals("C:/from/prop", GateGuard.resolveRoot("  ").toString().replace('\\', '/'));
        } finally {
            if (old == null) {
                System.clearProperty("mcgate.root");
            } else {
                System.setProperty("mcgate.root", old);
            }
        }
    }

    @Test
    @DisplayName("ownerFile：拼出来是 <root>/visual-1/owner.txt")
    void ownerFilePath() {
        String s = GateGuard.ownerFile(Path.of("C:/gate")).toString().replace('\\', '/');
        assertEquals("C:/gate/visual-1/owner.txt", s);
    }
}