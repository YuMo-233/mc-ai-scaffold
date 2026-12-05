package com.yumo233.aiscaffold.http;

import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.concurrent.atomic.AtomicLong;

import static org.junit.jupiter.api.Assertions.assertDoesNotThrow;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertInstanceOf;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * {@link ActivityStamp} 的单测：不启动 MC，纯文件 + 假时钟。
 *
 * <p>覆盖 G-ACT-2：首次写、窗口内节流、读回、文件不存在读 0、目录不可写不抛；
 * 外加 G-ACT-3 的字段形状（{@code /api/health} 里就是这两个键）。
 */
class ActivityStampTest {

    @TempDir
    Path gameDir;

    private Path activityFile() {
        return gameDir.resolve(ActivityStamp.FILE_NAME);
    }

    @Test
    void firstTouchWritesEpochMillis() throws IOException {
        AtomicLong clock = new AtomicLong(1_700_000_000_123L);
        ActivityStamp stamp = new ActivityStamp(gameDir, clock::get);

        stamp.touch();

        assertTrue(Files.isRegularFile(activityFile()), "首次调用必须写出活动文件");
        String text = Files.readString(activityFile(), StandardCharsets.US_ASCII).trim();
        long parsed = Long.parseLong(text); // 内容必须是合法十进制 epoch 毫秒
        assertEquals(1_700_000_000_123L, parsed);
        assertEquals(clock.get(), stamp.lastRequestMs(), "读回的时间应等于刚写的时间");
    }

    @Test
    void secondTouchWithinWindowDoesNotRewrite() throws IOException {
        AtomicLong clock = new AtomicLong(10_000L);
        ActivityStamp stamp = new ActivityStamp(gameDir, clock::get);
        stamp.touch();

        // 手改文件内容：如果第二次调用真写了，内容会变回时钟值。
        Files.writeString(activityFile(), "123", StandardCharsets.US_ASCII);
        clock.set(10_000L + ActivityStamp.ACTIVITY_WRITE_INTERVAL_MS - 1);

        stamp.touch();

        assertEquals("123", Files.readString(activityFile(), StandardCharsets.US_ASCII),
                "5 秒窗口内不允许重写");
        assertEquals(123L, stamp.lastRequestMs());
    }

    @Test
    void touchAfterWindowWritesAgain() throws IOException {
        AtomicLong clock = new AtomicLong(10_000L);
        ActivityStamp stamp = new ActivityStamp(gameDir, clock::get);
        stamp.touch();

        clock.set(10_000L + ActivityStamp.ACTIVITY_WRITE_INTERVAL_MS);
        stamp.touch();

        assertEquals(clock.get(), stamp.lastRequestMs(), "窗口过后应重新写入当前时间");
        assertEquals(Long.toString(clock.get()),
                Files.readString(activityFile(), StandardCharsets.US_ASCII).trim());
    }

    @Test
    void missingFileReadsZero() {
        ActivityStamp stamp = new ActivityStamp(gameDir, () -> 42L);

        assertEquals(0L, stamp.lastRequestMs(), "文件不存在时读出 0");
        assertFalse(Files.exists(activityFile()));
    }

    @Test
    void unreadableContentReadsZero() throws IOException {
        Files.writeString(activityFile(), "not-a-number", StandardCharsets.US_ASCII);
        ActivityStamp stamp = new ActivityStamp(gameDir, () -> 42L);

        assertEquals(0L, stamp.lastRequestMs(), "内容坏掉按没有记录处理，不能抛");
    }

    @Test
    void unwritableDirectoryDoesNotThrow() throws IOException {
        // 把一个普通文件当成目录用：任何平台的写都会 IOException，
        // 比 chmod 只读更可靠（Windows 上 chmod 不生效）。
        Path blocker = gameDir.resolve("not-a-dir");
        Files.writeString(blocker, "x", StandardCharsets.US_ASCII);
        ActivityStamp stamp = new ActivityStamp(blocker, () -> 42L);

        assertDoesNotThrow(stamp::touch, "写失败只许告警，绝不能抛到请求路径上");
        assertDoesNotThrow(stamp::touch, "第二次也不能抛（告警只发一次）");
        assertEquals(0L, stamp.lastRequestMs());
    }

    @Test
    void reinstatedFileIsWrittenImmediately() throws IOException {
        AtomicLong clock = new AtomicLong(10_000L);
        ActivityStamp stamp = new ActivityStamp(gameDir, clock::get);
        stamp.touch();
        Files.delete(activityFile());

        // 窗口还没过，但文件被删了：要求「文件不存在时立刻写」。
        clock.set(10_001L);
        stamp.touch();

        assertTrue(Files.isRegularFile(activityFile()), "文件被删后下一次请求要立刻补写");
        assertEquals(10_001L, stamp.lastRequestMs());
    }

    @Test
    void healthFieldsHaveExpectedKeysAndTypes() {
        ActivityStamp stamp = new ActivityStamp(gameDir, () -> 777L);
        stamp.touch();
        Map<String, Object> health = new LinkedHashMap<>();

        stamp.putHealthFields(health);

        assertInstanceOf(Long.class, health.get("lastRequestMs"));
        assertEquals(777L, health.get("lastRequestMs"));
        assertInstanceOf(String.class, health.get("activityFile"));
        assertEquals(activityFile().toAbsolutePath().toString(), health.get("activityFile"));
    }
}