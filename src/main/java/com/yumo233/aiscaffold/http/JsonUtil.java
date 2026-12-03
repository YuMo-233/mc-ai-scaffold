package com.yumo233.aiscaffold.http;

import com.google.gson.Gson;
import com.google.gson.GsonBuilder;
import com.google.gson.JsonElement;
import com.google.gson.JsonParser;
import com.google.gson.JsonSyntaxException;

import java.io.IOException;
import java.io.StringReader;
import java.util.LinkedHashMap;
import java.util.Map;

/**
 * JSON 工具：Gson 实例 + {@code JsonElement → 普通 Java 对象} 的转换。
 *
 * <p>转换是<b>递归</b>的，{@code JsonObject→LinkedHashMap}、{@code JsonArray→ArrayList}，
 * 数字统一走 {@code long/double} —— 因为 {@link Param#coerceRaw} 只认这几种容器。
 */
public final class JsonUtil {

    private static final Gson GSON = new GsonBuilder()
            .disableHtmlEscaping()
            // 序列化 null：/api/screen/ui 里没界面时要输出 "screen": null，
            // 默认的 Gson 会把 null 字段整个吞掉，AI 就分不清「没这个字段」和「当前没界面」。
            .serializeNulls()
            .create();

    private JsonUtil() {
    }

    /** 把任意可 JSON 化的对象写成字符串。 */
    public static String toJson(Object value) {
        return GSON.toJson(value);
    }

    /** 解析一段 JSON，非法输入抛 {@link JsonSyntaxException}。 */
    public static JsonElement parse(String text) {
        return JsonParser.parseReader(new StringReader(text));
    }

    /**
     * 把任意 Java 对象递归转成 Gson 能直接吃的 {@link JsonElement}。
     * 供 {@link #normalize} 用：把响应体转成可 JSON 化的普通容器。
     */
    public static JsonElement toJsonElement(Object value) {
        return GSON.toJsonTree(value);
    }

    /** {@link JsonElement} → 普通 Java 对象（Map/List/Double/Boolean/String/null）。 */
    public static Object toPlainJava(JsonElement element) {
        if (element == null || element.isJsonNull()) {
            return null;
        }
        if (element.isJsonObject()) {
            Map<String, Object> map = new LinkedHashMap<>();
            element.getAsJsonObject().entrySet()
                    .forEach(e -> map.put(e.getKey(), toPlainJava(e.getValue())));
            return map;
        }
        if (element.isJsonArray()) {
            java.util.List<Object> list = new java.util.ArrayList<>();
            for (JsonElement e : element.getAsJsonArray()) {
                list.add(toPlainJava(e));
            }
            return list;
        }
        if (element.isJsonPrimitive()) {
            var primitive = element.getAsJsonPrimitive();
            if (primitive.isBoolean()) {
                return primitive.getAsBoolean();
            }
            if (primitive.isNumber()) {
                double d = primitive.getAsDouble();
                if (d == Math.rint(d) && !Double.isInfinite(d) && Math.abs(d) < 9.007199254740992E15) {
                    return (long) d;
                }
                return d;
            }
            return primitive.getAsString();
        }
        throw new IllegalArgumentException("unsupported JSON element: " + element);
    }

    /**
     * 解析请求体字符串，要求顶层是 JSON 对象，返回普通 Java Map。
     *
     * @throws JsonSyntaxException 非法 JSON
     * @throws IllegalArgumentException 顶层不是对象
     */
    @SuppressWarnings("unchecked")
    public static Map<String, Object> readObject(String body) {
        if (body == null || body.isBlank()) {
            throw new IllegalArgumentException("request body is empty");
        }
        JsonElement element = parse(body);
        if (!element.isJsonObject()) {
            throw new IllegalArgumentException("request body must be a JSON object");
        }
        Object plain = toPlainJava(element);
        return (Map<String, Object>) plain;
    }

    /** 解析请求体，顶层允许对象 / 数组 / 标量。 */
    public static Object readValue(String body) {
        if (body == null || body.isBlank()) {
            throw new IllegalArgumentException("request body is empty");
        }
        return toPlainJava(parse(body));
    }

    /**
     * 从请求体里抽出函数名 + 参数对象。
     * 支持三种写法（AI 和人写起来都顺手）：
     *
     * <pre>{@code
     * {"name":"mc.getBlock","args":{"x":0,"y":64,"z":0}}
     * {"function":"mc.getBlock","args":{...}}
     * {"name":"mc.getBlock","x":0,"y":64,"z":0}     // 参数平铺在顶层
     * mc.getBlock {"x":0,"y":64,"z":0}              // 函数名直接写在 body 开头
     * }</pre>
     */
    public static CallRequest readCallRequest(String body) {
        if (body == null || body.isBlank()) {
            throw new IllegalArgumentException("request body is empty");
        }
        String trimmed = body.trim();
        // 形如 `name {json}` 的裸写法
        int space = trimmed.indexOf(' ');
        if (space > 0 && !trimmed.startsWith("{") && !trimmed.startsWith("[")) {
            String head = trimmed.substring(0, space);
            String tail = trimmed.substring(space + 1).trim();
            Map<String, Object> map = readObject(tail);
            String name = firstNonBlank(head, (String) map.get("name"), (String) map.get("function"), (String) map.get("fn"));
            Object args = map.containsKey("args") ? map.get("args") : map.get("arguments");
            return new CallRequest(name, asArgs(args, map, name));
        }
        Map<String, Object> map = readObject(trimmed);
        String name = firstNonBlank((String) map.get("name"), (String) map.get("function"), (String) map.get("fn"));
        Object args = map.containsKey("args") ? map.get("args") : map.get("arguments");
        return new CallRequest(name, asArgs(args, map, name));
    }

    @SuppressWarnings("unchecked")
    private static Map<String, Object> asArgs(Object args, Map<String, Object> map, String name) {
        if (args == null) {
            return map;
        }
        if (args instanceof Map<?, ?> raw) {
            Map<String, Object> out = new LinkedHashMap<>();
            raw.forEach((k, v) -> out.put(String.valueOf(k), v));
            return out;
        }
        throw new IllegalArgumentException("args must be a JSON object, got " + (args == null ? "null" : args.getClass().getSimpleName()));
    }

    private static String firstNonBlank(String... candidates) {
        for (String c : candidates) {
            if (c != null && !c.isBlank()) {
                return c.trim();
            }
        }
        return null;
    }

    /** HTTP 调用请求的规范化形态。 */
    public record CallRequest(String name, Map<String, Object> args) {
    }

    /** 读 HTTP 请求体；空体返回空串而不是抛异常。 */
    public static String readBody(java.io.InputStream stream) throws IOException {
        if (stream == null) {
            return "";
        }
        return new String(stream.readAllBytes(), java.nio.charset.StandardCharsets.UTF_8);
    }
}
