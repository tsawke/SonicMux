# SonicMux v1 控制与音频协议

## 传输边界

- BLE GATT 和 TCP 只传控制、状态、端口清单和仪表。
- PCM 不经过 BLE。
- 开发 TCP 服务默认监听 `8765/tcp`。
- 手机到 Hub PCM 与回传注册使用 `49152/udp`，Hub 到手机默认使用 `49153/udp`。

## JSONL 信封

每条消息是单行 UTF-8 JSON，以 `\n` 结束：

```json
{"v":1,"id":"c-1720000000000-1","type":"route.set","payload":{"input":"pc-usb","output":"headset-a","enabled":true,"gain":0.82}}
```

字段：

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `v` | number | 协议版本，当前必须为 1 |
| `id` | string | 1–128 字符的消息唯一 ID；命令以 `c-` 开头，事件可用 `e-` |
| `type` | string | 1–80 字符的消息类型 |
| `payload` | object | 类型对应载荷 |

接收端必须支持消息被拆成任意块后再按换行重组。单行上限为 256 KiB；超过上限后必须丢弃到该行的换行符，不能把超长行尾部重新解释成命令。非法 JSON、字段越界或版本不符时返回 `error` 或忽略。

## App 到 Hub

| type | payload | 行为 |
| --- | --- | --- |
| `hello` | `app`, `transport`, `protocol` | 协商版本与能力 |
| `state.get` | `{}` | 请求权威全量快照 |
| `route.set` | `input`, `output`, `enabled`, `gain` | 开关矩阵交叉点 |
| `gain.set` | `input`, `output`, `gain`, `target=route` | 修改路由增益 |
| `output.level` | `port`, `value` | 输出主电平，0–1.2 |
| `mute.set` | `target=port`, `port`, `value` | 端口静音 |
| `scene.load` | `scene` | 原子加载场景 |
| `scene.save` | `scene` | 保存当前路由与输出状态 |
| `device.scan` | `scope=audio-accessories` | 扫描 Hub 可配对附件 |
| `device.pair` | `port`, `device` | 给物理槽位配对附件；`device` 是扫描得到的稳定 ID，`nearest` 为演示/近场配对选择器 |
| `device.connect` | `port`, `device` | 按已保存的稳定设备 ID 重连附件 |
| `port.rename` | `port`, `name` | 设置用户可读端口名 |

Hub 必须验证端口方向、ID、槽位能力和数值范围，不能仅依赖 App 校验。

## Hub 到 App

| type | payload | 行为 |
| --- | --- | --- |
| `hello.ok` | `hub`, `firmware`, `protocol` | 握手结果 |
| `ack` | `replyTo`, `ok`, `detail` | 命令结果 |
| `state.snapshot` | `snapshot` | 完整 Manifest、端口、路由和场景 |
| `meter` | `frame` | 端口电平及 jitter/loss/drift |
| `port.status` | `port` | 单端口连接状态更新 |
| `error` | `code`, `message`, `replyTo?` | 协议或硬件错误 |

`meter` 推荐 10–20 Hz，当前模拟器使用 12.5 Hz。每个新连接都必须独立完成握手：Hub 在成功处理 `hello` 前拒绝其他命令；App 收到协议兼容的 `hello.ok` 后才发送 `state.get`。

## ACK 与一致性

1. App 发送可变更命令并在本地乐观更新。
2. Hub 应尽快回 `ack.replyTo=<command.id>`。
3. 1 秒未收到 ACK，App 重发同一个 ID；最多重试两次。
4. Hub 必须按命令 ID 做短期去重，使重发具备幂等性。量产固件建议缓存最近 128 个 ID 至少 10 秒。
5. `ack.ok=false` 或三次发送均超时后，App 回滚界面。
6. 重连后用 `state.snapshot` 覆盖本地缓存。

App 对意外断线采用 0.5、1、2、4、8 秒封顶的退避重连；主动切换传输或退出时取消计时器。重连不是本地状态重放，必须重新 `hello` 和 `state.get`。

连接就绪分为两个独立的 1 秒门：先等待兼容的 `hello.ok(protocol=1)`，再等待本次 `state.get` 之后到达且通过完整校验的新 `state.snapshot`。只有两者都成功，App 才开放控制、meter 和增量状态；超时、畸形快照或版本不兼容均关闭控制并进入重连。来自已被替换传输的迟到事件必须按连接代次丢弃。

同一路由或同一端口一次只保留一个待确认变更；场景命令与其他变更互斥。待确认期间到达的全量快照或同端口 `port.status` 视为可能过期，命令结束后重新请求权威快照。滑块尚未提交便被页面隐藏、切换操作或场景命令打断时恢复到拖动前值。

当前 Python 模拟器已实现有界的进程内命令 ID 去重缓存：相同 ID 与相同载荷会重放原 ACK，不会重复应用；相同 ID 携带不同载荷会被拒绝。缓存会在模拟器重启后清空，量产固件仍需按资源、掉电语义和安全要求实现正式策略。

## 动态快照

`AudioPort` 关键字段包括：

```json
{
  "id":"headset-a",
  "name":"Headset A",
  "direction":"output",
  "kind":"bluetooth",
  "slot":1,
  "role":"A2DP Source",
  "codec":"AAC",
  "deviceId":"bt:A0:11:22:33:44:01",
  "deviceName":"Demo headphones",
  "state":"online",
  "gain":1.0,
  "level":0.78,
  "muted":false,
  "health":0.94,
  "latencyMs":128,
  "meter":0.42,
  "capabilities":["pair","rename","gain"]
}
```

App 接受 1–8 个输入及 1–8 个输出。Hub Manifest 用 `maxInputs`、`maxOutputs` 声明硬件上限；`ports` 只列出当前可用物理/逻辑槽位。权威快照最多包含 32 个场景，端口 ID、方向和同方向物理槽位必须唯一，槽位为 1–8，颜色必须是 `#RRGGBB`；路由必须恰好覆盖输入与输出的笛卡尔积，不能包含重复、未知端口或 `pending` 状态。场景内路由和输出状态同样按这些边界校验。

`id` 是 Hub 内部的逻辑端口 ID，`deviceId` 是附件的稳定、不可展示依赖的标识，`deviceName` 只是可读显示名，三者不得混用。用户重命名 `name` 或附件显示名变化时，`deviceId` 必须保持不变。已配对且处于 `online`、`connecting` 或 `degraded` 的附件端口必须返回非空 `deviceId`；未配对的 `offline` 槽位可返回空字符串。`device.connect` 必须校验其 `device` 与该槽位保存的 `deviceId` 一致，Hub 在 `device.pair` 成功后的 `port.status` 中返回规范化后的真实 `deviceId`。

## BLE GATT

| 项目 | UUID / 规则 |
| --- | --- |
| Service | `53f00001-3f7e-4c77-9b7a-736f6e69636d` |
| App -> Hub write | `53f00002-3f7e-4c77-9b7a-736f6e69636d` |
| Hub -> App notify | `53f00003-3f7e-4c77-9b7a-736f6e69636d` |

App 请求 MTU 512，但双方必须接受实际协商值。每次新连接先按 MTU 23 计算，收到有效协商回调后才扩展，断线后恢复为 23；每次写入最多使用 `MTU - 3` 字节。一个 JSONL 行可跨多个 write/notify，接收端持续缓存到 `\n`，Hub 通知同样需要按 MTU 分片，不能假设一条通知就是一条 JSON。App 必须串行发送特征写入，并在连接代次变化时停止旧队列，避免两个命令的分片交错。

## SMX1 UDP PCM

音频格式固定为 48 kHz、双声道、PCM16 little-endian。每包 240 帧，即 5 ms、960 字节 PCM。UDP 数据报由 38 字节大端头和 PCM 载荷组成：

| Offset | 字节 | 字段 |
| --- | ---: | --- |
| 0 | 4 | ASCII `SMX1` |
| 4 | 1 | version = 1 |
| 5 | 1 | stream ID |
| 6 | 2 | flags |
| 8 | 4 | sequence |
| 12 | 8 | timestamp ns |
| 20 | 2 | payload length |
| 22 | 16 | session token digest |
| 38 | N | PCM payload |

流定义：

| stream ID | 方向 | payload | 用途 |
| ---: | --- | --- | --- |
| `0` | 手机 -> Hub | ASCII `return.v1` | 回传端点注册/续租 |
| `1` | 手机 -> Hub | 960 字节 PCM | 手机允许捕获的本机播放音频 |
| `2` | Hub -> 手机 | 960 字节 PCM | 手机本地系统输出总线 |

手机启动回传 AudioRenderer 时，必须先把回放 socket 绑定到本地回传端口，再从同一个 socket 向 Hub `49152/udp` 立即发送 `stream ID=0` 注册包，并每 1 秒续租。Hub 通过该数据报的实际 UDP 源 IP 与源端口学习返回目标，因此“只开启 Phone return、不开启播放捕获”也能建立下行，且不依赖预先填写手机 IP。最后一次有效注册覆盖旧端点；量产 Hub 可在超过 3 秒未续租后停止发送。`--phone-host` 只作为模拟器的手工兼容后备。

会话令牌摘要用于误包隔离，不是密码学认证。真实产品必须在配对后协商随机令牌，并结合受保护的控制信道、密钥轮换和重放窗口；不要沿用演示令牌 `sonicmux-demo-session`。

接收端按 sequence 检测丢包/乱序，以 timestamp 做时钟与漂移估计。sequence 是无符号 32 位计数器，距离比较必须允许 `0xffffffff -> 0` 回卷；若序号出现超出前向窗口的跳变，持续静默 500 ms 后可按发送端重启处理并重置缓冲。手机返回播放器默认等待 30 ms 再开始消费，乱序窗口为 6 包，抖动目标最高 60 ms。超出缓冲能力时丢弃过期包，不无限增加延迟。

## 调试模拟器

```powershell
python tools\hub_simulator.py --inputs 4 --outputs 4
python tools\hub_simulator.py --ack-delay-ms 180 --drop-rate 0.25
python tools\hub_simulator.py --inputs 8 --outputs 8 --no-udp
```

模拟器默认只绑定 `127.0.0.1`。真机局域网联调时才显式增加 `--bind 0.0.0.0`，并限制在受信任专用网络。模拟器只用于协议联调，不模拟蓝牙编码器、真实 RF、ASRC 或 DSP 音质。
