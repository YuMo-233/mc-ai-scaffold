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

## 客户端控制层（ADB 风格，需要客户端窗口）

- [ ] G12: 截图是 PNG 且尺寸对
  - CHECK: 先启动 `./gradlew runClient --console=plain`，进到世界里，另开终端执行 `curl -s -o shot.png -w "%{http_code}" http://127.0.0.1:25599/api/screen/shot`
  - EXPECT: 输出 `200`，且 `file shot.png` 是 PNG
  - CWD: .

- [ ] G13: 控件树能列出来
  - CHECK: 标题界面 `curl -s http://127.0.0.1:25599/api/screen/ui`，进背包后同上
  - EXPECT: 标题界面至少 1 个 `type=Button`；背包界面的 `screen` 含 `InventoryScreen` 且至少 1 个 `type=Slot`
  - CWD: .

- [ ] G14: 点按钮能跳界面
  - CHECK: `curl -s -X POST http://127.0.0.1:25599/api/input/tap -H "Content-Type: application/json" -d '{"x":640,"y":180}'` 后看 `/api/screen/ui` 的 screen
  - EXPECT: 标题界面点「单人游戏」后 `screen` 变为 `SelectWorldScreen`（坐标按实际按钮位置调）
  - CWD: .

- [ ] G15: 按 E 开/关背包
  - CHECK: `curl -s -X POST http://127.0.0.1:25599/api/input/key -H "Content-Type: application/json" -d '{"key":"KEYCODE_E"}'`
  - EXPECT: 世界内执行后 `/api/screen/ui` 的 `screen` 含 `InventoryScreen`，再按一次恢复为 `null`
  - CWD: .

- [ ] G16: 打字能发聊天
  - CHECK: `curl -s -X POST http://127.0.0.1:25599/api/input/text -H "Content-Type: application/json" -d '{"text":"scaffold hello"}'` 再 `curl -s -X POST http://127.0.0.1:25599/api/input/key -H "Content-Type: application/json" -d '{"key":"KEYCODE_ENTER"}'`
  - EXPECT: 游戏里出现「scaffold hello」这条聊天消息
  - CWD: .

- [ ] G17: 进存档 / 退世界
  - CHECK: `curl -s -X POST http://127.0.0.1:25599/api/game/create -H "Content-Type: application/json" -d '{"name":"scaffold测试"}'` 再 `curl -s http://127.0.0.1:25599/api/state`
  - EXPECT: `/api/state` 的 `player` 非 null；随后 `curl -s -X POST http://127.0.0.1:25599/api/game/leave` 能退回标题界面
  - CWD: .

## 只能人工看（客户端层）

- [ ] G18: 游戏窗口最小化或失焦时，tap 依然生效，且用户鼠标键盘没被抢。

## AI 接管层（失焦不暂停 + 接管按钮 + 人类输入拦截）

- [ ] G19: 失焦不暂停
  - CHECK: 进单人世界后，隔几秒两次 `curl -s http://127.0.0.1:25599/api/state` 比 `world.time`
  - EXPECT: 两次 `time` 不同（窗口失焦也不暂停）
  - CWD: .

- [ ] G20: AI 操作时人类点击/拖动不影响 AI
  - CHECK: 发一次 `POST /api/input/tap` 进入 AI 态后，人工在窗口里点几下/拖几把，再比 `/api/state` 的 `player.x/y/z` 与 `/api/screen/ui` 的 `screen`
  - EXPECT: 点击前后玩家位置与界面一致（人类输入被拦截）
  - CWD: .

- [ ] G21: 人点接管后 AI 不会自动抢回
  - CHECK: 人工点「接管」后 `curl -s http://127.0.0.1:25599/api/control` 的 `state`；再 `curl -s -X POST http://127.0.0.1:25599/api/input/tap -H "Content-Type: application/json" -d '{"x":640,"y":360}'` 看返回；随后 `curl -s -X POST http://127.0.0.1:25599/api/control -H "Content-Type: application/json" -d '{"state":"ai"}'` 再 tap
  - EXPECT: 接管后 `state=human` 且 tap 返回 `human_control`（AI 输入被拒）；显式 `state=ai` 后 tap 正常执行、按钮重新出现
  - CWD: .

- [ ] G22（关键）: 截图不含接管按钮
  - CHECK: AI 态下 `curl -s -o api.png http://127.0.0.1:25599/api/screen/shot`，取接管按钮矩形内像素；再用窗口截屏（BitBlt/系统截图）取同点像素
  - EXPECT: API 截图里按钮底色（navy）像素计数 = 0；窗口截图同点是按钮颜色；即 API 截图与窗口截图该点不同（按钮在截图图层之上，不进帧缓冲）
  - CWD: .

- [ ] G23: 接管按钮在屏幕顶部居中、文字清晰、AI 操作时始终可见，点一下即把控制权交回人类（人工看）。

- [ ] G24: AI 点不到接管按钮
  - CHECK: AI 态下 `POST /api/input/tap` 打接管按钮矩形中心（连打 3 次），每次后 `curl -s http://127.0.0.1:25599/api/control`
  - EXPECT: `state` 始终为 `ai`（AI 的自动化点击穿透到下面游戏内容，触发不了接管）；`/api/screen/ui` 里不含接管按钮节点
  - CWD: .

## 指令直通（不经过聊天框）

- [ ] G25: `/api/clientcommand` 能发服务端指令
  - CHECK: 在游戏内 `curl -s -X POST http://127.0.0.1:25599/api/clientcommand -H "Content-Type: application/json" -d '{"command":"/time set day"}'`，随后 `curl -s http://127.0.0.1:25599/api/state`
  - EXPECT: 返回 `{"ok":true,"executed":"server"}`；`/api/state` 的 `world.time` 落在 0–12000（白天）
  - CWD: .

- [ ] G26: `/api/clientcommand` 能发客户端指令
  - CHECK: `curl -s http://127.0.0.1:25599/api/screen/state` 记 `clientPingCount`，再 `curl -s -X POST http://127.0.0.1:25599/api/clientcommand -H "Content-Type: application/json" -d '{"command":"/aiscaffoldclient ping"}'`，最后再读一次
  - EXPECT: 返回 `{"ok":true,"executed":"client"}`；`clientPingCount` 比调用前多 1，聊天栏出现 `[aiscaffold] 客户端指令通道正常`
  - CWD: .

## 用户设置还原（不悄悄改玩家自己的选项）

- [ ] G31: 关掉失焦不暂停后能还原玩家原值
  - CHECK: 先确认 `run/options.txt` 里 `pauseOnLostFocus:true`，`./gradlew runClient` 起来后日志出现「已关闭失焦自动暂停」；正常关掉游戏窗口退出，再看退出日志与 `run/options.txt`；`git diff --stat` 确认 `AiscaffoldClient.java` 与 `AiControl.java` 都动过
  - EXPECT: `./gradlew build` 成功；退出日志出现「已还原「窗口失焦自动暂停」为玩家原值 pauseOnLostFocus=true（客户端退出）」；`options.txt` 里仍是 `pauseOnLostFocus:true`（玩家设置没被悄悄改掉）
  - CWD: .
