# GATES.md — AI Scaffold 验收门禁

每条门禁都必须能原样复制执行。EXPECT 是判定标准，不是描述。

## 机器判（每次提交前必须全绿）

- [ ] G1: 编译打包通过
  - CHECK: `./gradlew build --console=plain`
  - EXPECT: 输出包含 `BUILD SUCCESSFUL`
  - CWD: .

- [ ] G2: jar 产物存在
  - CHECK: `ls build/libs/aiscaffold-*.jar`
  - EXPECT: 输出包含 `aiscaffold-1.0.0.jar`
  - CWD: .

- [ ] G3: 数据生成不崩
  - CHECK: `./gradlew runData --console=plain`
  - EXPECT: 输出包含 `BUILD SUCCESSFUL`
  - CWD: .

- [ ] G4: mod 元数据正确
  - CHECK: `unzip -p build/libs/aiscaffold-1.0.0.jar META-INF/neoforge.mods.toml`
  - EXPECT: 输出包含 `modId="aiscaffold"`
  - CWD: .

- [ ] G5: 无第三方依赖（v1 刻意保持零依赖）
  - CHECK: `unzip -l build/libs/aiscaffold-1.0.0.jar | grep -c "META-INF/jarjar/"`
  - EXPECT: 输出 `0`
  - CWD: .

## 半自动（能起服务器就能验）

- [ ] G6: 本地 HTTP 服务起来
  - CHECK: 先启动 `./gradlew runServer --console=plain`，等日志出现 `Done (`，另开终端执行 `curl -s http://127.0.0.1:25599/api/health`
  - EXPECT: 返回 JSON 包含 `"ok":true`
  - CWD: .

- [ ] G7: 函数列表可查
  - CHECK: `curl -s http://127.0.0.1:25599/api/functions`
  - EXPECT: 返回 JSON 包含 `mc.getBlock` 与 `mc.setBlock`
  - CWD: .

- [ ] G8: 调用内置函数能改世界
  - CHECK: `curl -s -X POST http://127.0.0.1:25599/api/call -H "Content-Type: application/json" -d '{"name":"mc.setBlock","args":{"x":0,"y":64,"z":0,"block":"minecraft:stone"}}'`
  - EXPECT: 返回 JSON 包含 `"ok":true`
  - CWD: .

## 只能人工看

- [ ] G9: 进游戏 `/scaffold list`、`/scaffold state` 能正常显示，不卡聊天。
- [ ] G10: 进游戏 `/scaffold call mc.getBlock {"x":0,"y":64,"z":0}` 能用。
- [ ] G11: 端口被占用时只打警告、游戏不崩。
