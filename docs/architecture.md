# SonicMux 系统架构

## 产品定义

SonicMux 由 HarmonyOS 手机 App 和 SonicMux Hub 数据面组成。App 是控制面与可选手机音频网关，Hub 持有多路 PCM、执行 DSP 并驱动独立输出。

Hub 是逻辑角色，不限定首个原型必须使用定制 PCB。原型阶段可以由 PC 软件承担；产品阶段再迁移到集成多蓝牙、USB、DSP 和无线控制的专用硬件。“外置”表示数据面位于普通 HarmonyOS App 的系统音频策略之外。

```text
PC USB UAC2 -----------+
Remote phone A2DP -----+                         +--> Headset A A2DP
Phone playback --Wi-Fi +--> SonicMux Hub 4x4 --->+--> Headset B A2DP
Line / future input ---+     ASRC + DSP           +--> Phone return --Wi-Fi
                             ^                    +--> Line / future output
                             |
                    BLE GATT / TCP JSONL
                             |
                       HarmonyOS App
```

端点与 Hub 配对。App 显示和管理它们，但普通 HarmonyOS 应用不直接拥有多路经典蓝牙 PCM。

## 部署形态

| 形态 | 数据面 | 当前状态 | 能得出的结论 |
| --- | --- | --- | --- |
| App Simulation | HarmonyOS 内存状态 | 已实现 | UI、矩阵交互和场景可行 |
| Python Hub 模拟器 | PC 协议状态 + UDP 测试音 | 已实现 | TCP/JSONL、SMX1、故障恢复可互操作 |
| PC 软件 Hub | PC 真实采集、4x4 PCM、独立音频端点 | 待实现 | 无定制 PCB 时的真实软件音频矩阵 |
| 专用硬件 Hub | 多 A2DP 角色、USB、DSP、Wi-Fi/BLE | 待实现 | 便携产品与完整多蓝牙目标 |

当前 `tools/hub_simulator.py` 不采集 PC 系统声音、不执行样本级 4x4 混音，也不驱动两副真实耳机。它接收并校验手机上行 PCM，返回 440 Hz 测试总线，并模拟状态、meter 和故障。PC 软件 Hub 的完整边界与实现顺序见 [`pc-software-hub.md`](pc-software-hub.md)。

若所有输入和输出都运行配套网络发送端/接收端，可以形成不含专用盒子的分布式软件版本；这仍然需要外部数据面节点，且不能把普通蓝牙耳机直接视为主手机 App 可独立寻址的输出。

## 控制面

HarmonyOS App 负责：

- 获取 Hub 动态下发的 1–8 路输入和 1–8 路输出清单。
- 按输出选择输入组合、路由增益、输出电平和静音。
- 保存、加载场景，显示端口编解码器、延迟、健康度和电平。
- 扫描 Hub、分配物理槽位、发起配对/重连、重命名端口。
- 通过 BLE GATT 控制真机 Hub，或通过 TCP 连接开发模拟器/PC 软件 Hub。
- 对命令做乐观更新；ACK 被拒绝或三次发送无响应时恢复原状态。

代码位置：

- `model/SonicMuxModels.ets`：领域类型。
- `model/SonicMuxStore.ets`：动态端口、路由和场景纯逻辑。
- `service/SonicMuxController.ets`：状态一致性、超时、重连。
- `transport/`：Mock、TCP、BLE。
- `view/`：四个移动页面。

硬件模式下 Hub 的 `state.snapshot` 是权威状态。重连成功后 App 必须重新请求完整快照，不能只重放本地缓存。

## Hub 数据面

Hub 负责：

- 为每个并发 A2DP Sink/Source 提供独立经典蓝牙控制器或明确支持并发角色的资源。
- 把各输入解码为统一内部 PCM，经 ASRC 对齐到 DSP 时钟域。
- 执行 4x4 路由、逐路增益、静音、限幅、延迟和 mix-minus。
- 为每个输出独立编码或送入 USB/模拟/网络接口。
- 以 10–20 Hz 回报电平，不通过 BLE 传 PCM。

V1 固定 4x4，协议模型允许 1–8 x 1–8，便于未来硬件版本复用 App。

PC 软件 Hub 与专用硬件 Hub 必须实现同一协议和 PCM 语义，因此 App 不需要因数据面载体变化而重写。

## 手机音频网关

手机本机输入路径：

1. 用户在 App 中主动开启 Playback Capture。
2. 系统显示屏幕/音频捕获授权界面。
3. NAPI 调用 `OH_AVScreenCapture_AcquireAudioBuffer` 获取系统允许捕获的播放音频。
4. 音频转换/约束为 48 kHz、双声道、PCM16，每 5 ms 一个 SMX1 UDP 包发给 Hub。

以下内容不可承诺捕获：DRM、应用标记为私密的流、通话流、系统策略禁止的内容，以及用户拒绝授权后的任何播放音频。

手机本地输出路径：

1. App 从已绑定的回放 socket 向 Hub 发送 `return.v1` 注册包并每秒续租，Hub 从实际 UDP 源端点学习返回地址。
2. Hub 将一个输出总线以 SMX1 UDP 发回手机的实际注册端点，默认端口为 `49153/udp`。
3. App 先积累默认 30 ms 自适应抖动缓冲。
4. OHAudio AudioRenderer 播放到系统当前媒体输出。
5. 返回流标记为私密，避免再次进入播放捕获形成反馈。

App 观察 AudioRoutingManager 的真实系统路由。连接耳机后，系统可能改变输出；App 不承诺强制走手机扬声器。

## UI 信息架构

- Mixer：先选择目标输出，再控制它听到哪些输入；纵屏优先单手操作。
- Devices：Hub 传输、动态端口、附件槽位和手机网关。
- Scenes：保存、恢复整套路由及输出状态。
- Diagnostics：控制日志、丢包/抖动/漂移、系统输出与减少动态效果。

宽度小于 620 vp 使用紧凑信号图；横屏和平板显示可水平滚动的完整动态矩阵。电平按约 12.5 Hz 到达并通过短动画插值；页面进入后台或开启减少动态效果后停止装饰性刷新。

## 一致性与故障处理

- 每条控制消息有唯一 `id`。
- 路由、增益、静音、场景加载先乐观更新 UI，并标记 pending。
- 1 秒没有 ACK 则重发，最多重试两次，共三次发送。
- `ack.ok=false`、发送异常或三次超时均回滚到变更前状态。
- BLE/TCP 意外断开后以 0.5–8 秒退避自动重连；成功后发送 `hello` 和 `state.get`，以快照替换本地状态。
- 非法 JSON、版本不匹配和超过 256 KiB 的未完成 JSONL 缓冲被丢弃。

## 已验证与待验证

已在本仓库验证：ArkUI 动态 UI、1–8 端口模型、JSONL/BLE 分帧、ACK 回滚、自动重连快照、严格运行时校验、Python Hub 协议模拟、真实主机 TCP/UDP 回环、SMX1 包、440 Hz 测试回传，以及 NAPI/C++ 编译进入 HAP。

仍需实现或验证：PC 系统音频采集、样本级 4x4 混音、多个真实输出端点、ASRC 漂移、HarmonyOS 真机网关闭环、多路经典蓝牙并发、编解码器授权与质量、RF 共存、端到端延迟、两副耳机独立混音、30 分钟稳定播放和功耗。
