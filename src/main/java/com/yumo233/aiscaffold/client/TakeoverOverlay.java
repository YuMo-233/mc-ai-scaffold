package com.yumo233.aiscaffold.client;

import com.mojang.blaze3d.systems.RenderSystem;
import com.mojang.blaze3d.vertex.VertexSorting;
import net.minecraft.client.Minecraft;
import net.minecraft.client.gui.GuiGraphics;
import net.neoforged.neoforge.client.ClientHooks;
import net.neoforged.neoforge.client.event.RenderFrameEvent;
import org.joml.Matrix4f;
import org.joml.Matrix4fStack;

/**
 * AI 接管按钮（spec §13.3）。
 *
 * <p>画在 {@link RenderFrameEvent.Post} 里、订阅优先级
 * {@code EventPriority.LOWEST}（最后画，盖在所有界面之上）；截图钩子在
 * 同一个事件上但优先级是 {@code HIGHEST}（先抓），所以
 * {@code /api/screen/shot} 拿到的帧缓冲里**没有**这个按钮（G22）。
 *
 * <p>它只是一个纯绘制层：不是任何 {@code Screen} 的 widget，不进
 * {@code /api/screen/ui} 的控件树，也不接收任何游戏事件（G24 结构隔离）。
 * 按钮矩形常量集中在 {@link #WIDTH}/{@link #HEIGHT}/{@link #TOP_MARGIN}，
 * 绘制和点击命中都用 {@link #isInside}，保证两处一致。
 */
public final class TakeoverOverlay {

    /** 按钮宽度（GUI 坐标）。 */
    public static final int WIDTH = 180;
    /** 按钮高度（GUI 坐标）。 */
    public static final int HEIGHT = 20;
    /** 距离屏幕顶部的边距（GUI 坐标）。 */
    public static final int TOP_MARGIN = 6;
    /** 按钮文字。 */
    public static final String LABEL = "AI 操作中 · 点击接管";

    /** 外描边（含 alpha 的黑）。 */
    private static final int COLOR_OUTLINE = 0xE0080C14;
    /** 按钮主体：半透明深蓝。 */
    private static final int COLOR_BODY = 0xD0122036;
    /** 顶部 1px 高光。 */
    private static final int COLOR_ACCENT = 0xFF4DA6FF;
    /** 正文。 */
    private static final int COLOR_TEXT = 0xFFF0F6FF;
    /** 文字带的底色（保证任何背景上都看得清）。 */
    private static final int COLOR_TEXT_BAND = 0xB0000000;

    private TakeoverOverlay() {
    }

    /** 按钮左边界。 */
    public static int left(int guiWidth) {
        return (guiWidth - WIDTH) / 2;
    }

    /** 按钮上边界。 */
    public static int top() {
        return TOP_MARGIN;
    }

    /** 按钮中心 X（G22/G24 用同一个点判定）。 */
    public static double centerX(int guiWidth) {
        return left(guiWidth) + WIDTH / 2.0;
    }

    /** 按钮中心 Y。 */
    public static double centerY() {
        return TOP_MARGIN + HEIGHT / 2.0;
    }

    /** 点是否落在按钮矩形内（GUI 缩放后的坐标）。 */
    public static boolean isInside(double guiX, double guiY, int guiWidth) {
        int x0 = left(guiWidth);
        int y0 = top();
        return guiX >= x0 && guiX <= x0 + WIDTH && guiY >= y0 && guiY <= y0 + HEIGHT;
    }

    /** 每帧末尾（渲染线程）调用；只在 AI 状态下画。 */
    public static void onRenderFrame(RenderFrameEvent.Post event) {
        if (!AiControl.overlayVisible()) {
            return;
        }
        Minecraft minecraft = Minecraft.getInstance();
        if (minecraft.getWindow() == null || minecraft.font == null || minecraft.level == null && minecraft.screen == null) {
            // 窗口还没建好 / 还在加载（getOverlay 遮罩阶段）：不画，避免读到未初始化的投影
            return;
        }
        // RenderFrameEvent.Post 时投影矩阵还是 GUI 正交投影，但 model-view 已经被
        // GameRenderer.render 弹回关卡相机矩阵，所以这里自己重建一次 GUI 变换，
        // 保证 fill 用的是 GUI 缩放坐标（和 /api/screen/shot 的坐标同一套）。
        setupGuiTransform(minecraft);
        try {
            GuiGraphics graphics = new GuiGraphics(minecraft, minecraft.renderBuffers().bufferSource());
            draw(graphics, minecraft);
            graphics.flush();
        } finally {
            restoreTransform();
        }
    }

    private static void setupGuiTransform(Minecraft minecraft) {
        float farPlane = ClientHooks.getGuiFarPlane();
        Matrix4f projection = new Matrix4f().setOrtho(
                0.0F,
                (float) minecraft.getWindow().getGuiScaledWidth(),
                (float) minecraft.getWindow().getGuiScaledHeight(),
                0.0F,
                1000.0F,
                farPlane);
        RenderSystem.setProjectionMatrix(projection, VertexSorting.ORTHOGRAPHIC_Z);
        Matrix4fStack stack = RenderSystem.getModelViewStack();
        stack.pushMatrix();
        stack.translation(0.0F, 0.0F, 10000.0F - farPlane);
        RenderSystem.applyModelViewMatrix();
        RenderSystem.disableDepthTest();
    }

    private static void restoreTransform() {
        Matrix4fStack stack = RenderSystem.getModelViewStack();
        stack.popMatrix();
        RenderSystem.applyModelViewMatrix();
    }

    private static void draw(GuiGraphics graphics, Minecraft minecraft) {
        int guiWidth = minecraft.getWindow().getGuiScaledWidth();
        int x0 = left(guiWidth);
        int y0 = top();
        int x1 = x0 + WIDTH;
        int y1 = y0 + HEIGHT;

        // 外描边 → 主体 → 顶部高光
        graphics.fill(x0 - 1, y0 - 1, x1 + 1, y1 + 1, COLOR_OUTLINE);
        graphics.fill(x0, y0, x1, y1, COLOR_BODY);
        graphics.fill(x0, y0, x1, y0 + 1, COLOR_ACCENT);

        int textWidth = minecraft.font.width(LABEL);
        int textX = x0 + (WIDTH - textWidth) / 2;
        int textY = y0 + (HEIGHT - minecraft.font.lineHeight) / 2 + 1;
        // 文字后面垫一条深色带，白字在任何背景上都清晰（G23「文字清晰」）
        graphics.fill(textX - 2, textY - 1, textX + textWidth + 2, textY + minecraft.font.lineHeight - 1, COLOR_TEXT_BAND);
        graphics.drawString(minecraft.font, LABEL, textX, textY, COLOR_TEXT, true);
    }
}