package com.yumo233.aiscaffold.client;

/**
 * {@code MouseHandler} 上由 {@code MouseHandlerMixin} 补出来的「直接摆光标」能力。
 *
 * <p>接口故意放在 {@code client} 包里、而不是 {@code mixin} 包里：mixin 包里的类
 * 只在运行时被合并进 vanilla 类，普通代码引用它们会因为「编译期存在、运行时不在 classpath」
 * 出事；接口放在外面，mixin 类实现它，调用方只需要 {@code instanceof}。
 *
 * <p>与 {@code GLFW.glfwSetCursorPos} 的区别：GLFW 那个只动系统光标，{@code MouseHandler}
 * 的 {@code xpos/ypos} 要等下一次鼠标回调才更新（指针被 grab 时甚至收不到回调）；
 * 这里两个一起改，{@code /api/input/cursor} 读到的就是刚设的值。
 */
public interface MouseCursorTarget {

    /**
     * 把光标摆到窗口屏幕坐标 {@code (x, y)}（与 {@code MouseHandler.xpos()/ypos()} 同一套坐标）。
     *
     * @param x 窗口左边界起算的像素 X
     * @param y 窗口上边界起算的像素 Y
     */
    void aiscaffold$setCursorPosition(double x, double y);
}
