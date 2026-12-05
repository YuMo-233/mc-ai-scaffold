package com.yumo233.aiscaffold.http;

import net.neoforged.fml.loading.FMLPaths;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.AtomicMoveNotSupportedException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.StandardOpenOption;
import java.util.Map;
import java.util.Objects;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.function.LongSupplier;

/**
 * HTTP 活动时间戳：把「最近一次 HTTP 请求到达的时刻」写进
 * {@code <gameDir>/aiscaffold-activity.txt}（一行 epoch 毫秒，ASCII）。
 *
 * <p>用途：全机只有一个视觉槽，mcgate 靠这个文件判「窗口是不是占着没人用」——
 * {@code mcadb}、{@code vapi.sh}、工人脚本最终都打本地 HTTP 接口，
 * 接口被调用就说明这个实例还有人（或还有脚本）在使。
 *
 * <p>三条硬约束（都在请求处理路径上，必须守住）：
 * <ul>
 *   <li><b>节流</b>：{@link #ACTIVITY_WRITE_INTERVAL_MS} 窗口内最多写一次，
 *       避免脚本轮询把磁盘写穿；文件被人删了则立刻补写。</li>
 *   <li><b>不抛</b>：任何 {@link IOException}（只读盘、父目录没了）都只
 *       {@code LOGGER.warn} 一次，然后继续正常服务。</li>
 *   <li><b>不 fsync</b>：普通写，不强制落盘 —— 这个信号晚几毫秒无所谓，
 *       但不能让请求多等一次磁盘同步。</li>
 * </ul>
 *
 * <p>{@link #defaultStamp()} 用 {@link FMLPaths#GAMEDIR}（客户端和服务端都可用，
 * 显式不依赖 {@code Minecraft.getInstance()}）；单测可以直接 {@code new} 一个，
 * 传临时目录和可替换时钟。
 */
public final class ActivityStamp {

    private static final Logger LOGGER = LoggerFactory.getLogger("AI Scaffold");

    /** 活动文件名（放在游戏目录下，不是 config/）。 */
    public static final String FILE_NAME = "aiscaffold-activity.txt";

    /** 写节流窗口：同一窗口内最多写一次。 */
    public static final long ACTIVITY_WRITE_INTERVAL_MS = 5000L;

    /** 还没写过任何一次。 */
    private static final long NEVER = Long.MIN_VALUE;

    private static volatile ActivityStamp defaultStamp;

    private final Path file;
    private final LongSupplier clock;
    private final AtomicBoolean writeWarned = new AtomicBoolean();

    /** 最近一次尝试写的时刻（单调性不做保证，时钟回拨时按「到点」处理）。 */
    private volatile long lastWrittenMs = NEVER;

    /**
     * @param gameDir 游戏目录（生产环境是 {@code FMLPaths.GAMEDIR.get()}）
     * @param clock   取当前 epoch 毫秒；单测注入假时钟
     */
    public ActivityStamp(Path gameDir, LongSupplier clock) {
        Objects.requireNonNull(gameDir, "gameDir");
        this.file = gameDir.resolve(FILE_NAME).toAbsolutePath().normalize();
        this.clock = Objects.requireNonNull(clock, "clock");
    }

    /** 本进程共用的实例（游戏目录取自 FML）。 */
    public static ActivityStamp defaultStamp() {
        ActivityStamp stamp = defaultStamp;
        if (stamp == null) {
            synchronized (ActivityStamp.class) {
                stamp = defaultStamp;
                if (stamp == null) {
                    stamp = new ActivityStamp(gameDir(), System::currentTimeMillis);
                    defaultStamp = stamp;
                }
            }
        }
        return stamp;
    }

    /**
     * 游戏目录。FML 没初始化 / 类不在时退到当前目录 —— 宁可在奇怪的地方留个文件，
     * 也不能让 HTTP 服务起不来。
     */
    private static Path gameDir() {
        try {
            Path dir = FMLPaths.GAMEDIR.get();
            if (dir != null) {
                return dir;
            }
            LOGGER.warn("[AI Scaffold] FMLPaths.GAMEDIR 为 null，活动时间戳先写到当前目录。");
        } catch (Throwable t) {
            LOGGER.warn("[AI Scaffold] 取不到游戏目录（FMLPaths.GAMEDIR）：{}；活动时间戳先写到当前目录。",
                    t.toString());
        }
        return Path.of("").toAbsolutePath();
    }

    /** 活动文件绝对路径，给 {@code /api/health} 用。 */
    public Path file() {
        return file;
    }

    /**
     * 打一次活动戳。每个 HTTP 请求进来都调，绝不能抛异常、绝不能拖慢响应。
     *
     * <p>节流判断放在 {@code synchronized} 里：HTTP 线程池有 4 条线程，
     * 不加锁会在窗口边界同时写两次；写本身 5 秒最多一次，锁竞争可以忽略。
     */
    public void touch() {
        long now = clock.getAsLong();
        synchronized (this) {
            long last = lastWrittenMs;
            // 到点的三种情况：第一次、时钟回拨（不然会永远卡住）、窗口已过。
            boolean due = last == NEVER
                    || now < last
                    || now - last >= ACTIVITY_WRITE_INTERVAL_MS;
            if (!due && isRegularFile()) {
                return;
            }
            // 先记时刻再写：写失败（只读盘）时也不会变成「每个请求都重试」。
            lastWrittenMs = now;
        }
        // 写盘故意留在锁外：磁盘 I/O 不该占住锁，5 秒最多一次而已。
        // 极窄的窗口里（第一次写还没落盘、文件尚未出现）两个线程可能各写一次，
        // 内容都是合法 epoch 毫秒且走原子改名，谁覆盖谁都无所谓。
        writeQuietly(now);
    }

    /** 读回最近一次请求时间；文件不存在 / 内容坏掉一律给 0。 */
    public long lastRequestMs() {
        try {
            String text = Files.readString(file, StandardCharsets.US_ASCII).trim();
            if (text.isEmpty()) {
                return 0L;
            }
            long value = Long.parseLong(text);
            return Math.max(value, 0L);
        } catch (IOException | RuntimeException e) {
            // 读失败不算错：mcgate 看到 0 会按「没记录」处理，接口本身不能因此报错。
            return 0L;
        }
    }

    /** 把 {@code /api/health} 要的两个字段写进响应 Map。 */
    public void putHealthFields(Map<String, Object> target) {
        target.put("lastRequestMs", lastRequestMs());
        target.put("activityFile", file.toString());
    }

    private boolean isRegularFile() {
        try {
            return Files.isRegularFile(file);
        } catch (RuntimeException e) {
            return false;
        }
    }

    /**
     * 写一行 epoch 毫秒。先写同目录临时文件再原子改名：
     * 读的一方（mcgate / 人的 cat）永远看不到写了一半的空文件。
     */
    private void writeQuietly(long now) {
        try {
            Path tmp = file.resolveSibling(FILE_NAME + ".tmp");
            Files.writeString(tmp, Long.toString(now), StandardCharsets.US_ASCII,
                    StandardOpenOption.CREATE, StandardOpenOption.TRUNCATE_EXISTING, StandardOpenOption.WRITE);
            try {
                Files.move(tmp, file, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
            } catch (AtomicMoveNotSupportedException e) {
                // 极少数文件系统不支持原子改名：退化成普通覆盖，内容依旧完整。
                Files.move(tmp, file, StandardCopyOption.REPLACE_EXISTING);
            }
        } catch (IOException | RuntimeException e) {
            // 只告警一次，之后静默 —— 每次请求刷一条 WARN 会把日志淹掉。
            if (writeWarned.compareAndSet(false, true)) {
                LOGGER.warn("[AI Scaffold] 写 HTTP 活动时间戳失败（之后不再重复告警，服务照常运行）：{} — {}",
                        file, e.toString());
            }
        }
    }
}