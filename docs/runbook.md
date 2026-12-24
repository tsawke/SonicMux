# SonicMux 运行与联调手册

## 0. 环境

- Windows 10/11。
- Python 3.9 或更高，无第三方依赖。
- DevEco Studio 当前稳定版，安装 HarmonyOS SDK、Native SDK、CMake/Ninja 和 Emulator。
- 项目路径：`harmonyos\SonicMuxHarmony`。

先在仓库根目录运行环境诊断：

```powershell
& .\tools\check_harmony_env.ps1 -Require Build
```

`Build ready=True` 表示源码构建环境完整；`Emulator ready=True` 还要求已下载 HVD 镜像并有可见 HDC 目标；`Signed device ready=True` 还要求 DevEco 自动调试签名。三者不是同一结论。

## 1. 最快 UI 演示

1. DevEco Studio 打开 HarmonyOS 工程。
2. 打开 `entry/src/main/ets/pages/Index.ets`。
3. 启动 Previewer。
4. 在 Devices 页选择 Simulation。
5. 在 Mixer 依次选择 Headset A、Headset B、Phone output，检查各自输入组合。
6. 在 Scenes 加载 `Personal MUX`，切换场景后再恢复。

Previewer 中原生音频模块使用 mock，显示 unavailable 是正确降级，不是构建失败。

## 2. 启动 Hub 模拟器

在仓库根目录运行：

```powershell
python tools\hub_simulator.py
```

默认服务：

- TCP JSONL：`127.0.0.1:8765`
- 手机捕获接收：`127.0.0.1:49152/udp`
- 手机返回发送：目标 `49153/udp`
- 动态端口：4 输入、4 输出
- 会话 token：`sonicmux-demo-session`

重要边界：该命令启动的是 Hub 协议与音频网关模拟器。它不捕获 PC 当前播放内容、不执行真实 4x4 PCM 乘加，也不把不同混音送到两副耳机；返回手机的是 440 Hz 测试音。PC 替代实体 Hub 所需的完整能力见 [`docs/pc-software-hub.md`](pc-software-hub.md)。

按 `Ctrl+C` 停止。若端口占用：

```powershell
Get-NetTCPConnection -LocalPort 8765 -State Listen -ErrorAction SilentlyContinue
Get-NetUDPEndpoint -LocalPort 49152 -ErrorAction SilentlyContinue
```

默认只监听回环地址，避免把无鉴权调试协议暴露到局域网。真机或不能通过 `10.0.2.2` 转发宿主回环的 Emulator 需要局域网访问时，显式运行：

```powershell
python tools\hub_simulator.py --bind 0.0.0.0
```

此时 App 填电脑局域网 IPv4，只允许 Windows 防火墙的专用网络，不要映射到公网。

## 3. Local Emulator 联调

1. DevEco Studio 登录已获 Emulator 权限的华为账号，在 Device Manager 下载兼容 Phone 镜像、创建并启动 HVD。
2. 运行 `entry`。
3. App 打开 Devices，主机填写 `10.0.2.2`。
4. 点击 TCP，顶部状态应变为 `TCP CONNECTED`。
5. Diagnostics 应持续出现 `state.snapshot`、`ack` 和 meter 数据。

若连接失败：

- 确认 Python 窗口显示监听 `8765`。
- Windows 防火墙允许 Python 专用网络。
- 尝试把 `10.0.2.2` 换成 `ipconfig` 显示的电脑局域网 IPv4。
- 使用局域网 IPv4 时，Hub 模拟器必须显式增加 `--bind 0.0.0.0`。
- 确认电脑和设备网络可互访，未启用阻断局域网的 VPN。

## 4. 故障注入

延迟 ACK 180 ms，并随机丢弃 25% ACK：

```powershell
python tools\hub_simulator.py --ack-delay-ms 180 --drop-rate 0.25
```

全部丢弃 ACK，用于观察三次发送后回滚：

```powershell
python tools\hub_simulator.py --drop-rate 1
```

动态 8x8：

```powershell
python tools\hub_simulator.py --inputs 8 --outputs 8 --no-udp
```

App 的控制目标是正常网络下 200 ms 内反馈；1 秒超时属于异常恢复策略，不是正常交互延迟。

## 5. BLE Hub 联调

Hub 固件需广播 `SonicMux` 名称及自定义服务 UUID，提供 App->Hub write 和 Hub->App notify 两个特征，具体见 `docs/control-protocol.md`。

1. 真机打开蓝牙。
2. Devices 点击 BLE Scan，允许蓝牙权限。
3. 选择扫描到的 Hub。
4. 检查 `hello.ok` 和 `state.snapshot`。
5. 开关路由，确认 Hub 收到完整 JSONL，且跨 MTU 分片能重组。
6. 关闭 Hub 电源再打开，确认 App 重连后获取完整快照。

拒绝权限时 App 应保持可用并显示错误状态；用户可再次点击扫描重新触发授权流程。

## 6. 手机播放捕获

该功能建议仅在 HarmonyOS 真机测试：

1. 手机与运行模拟器/Hub 的电脑处于同一局域网。
2. Devices 的 Gateway host 填 Hub IP。
3. 开启 Phone playback capture。
4. 在系统授权界面明确允许屏幕/播放音频捕获。
5. Python 模拟器应打印收到的 SMX1 包，并自动记住手机来源 IP。

无法捕获 DRM、私密、通话或系统禁止的流是预期行为。App 不应把授权失败解释为 Hub 离线。

当前原型演示应保持 App 在前台。页面隐藏时应用会停止装饰动画、meter 推送到 UI 的轮询和路由观察轮询；持续后台采集/播放仍需按目标 HarmonyOS 版本配置连续任务并在真机验证，当前不得宣称已经支持锁屏或长期后台运行。

## 7. Hub 返回到手机

开启 Phone return 后，App 在 `49153/udp` 等待 SMX1 数据，默认 30 ms 缓冲后交给 AudioRenderer。App 会从这个已绑定 socket 向 Hub `49152/udp` 立即发送 `return.v1` 注册包并每秒续租，Python 模拟器据实际 UDP 源 IP/端口自动回送 440 Hz 私密测试音；不要求先开启手机捕获。

若目标网络屏蔽端点学习，可用下面的模拟器参数作为手工后备：

```powershell
python tools\hub_simulator.py --phone-host 192.0.2.1
```

声音走系统当前媒体输出。连接耳机时可能不从内置扬声器播放，这是系统真实路由，不是 App 强制选择错误。听到 440 Hz 只能证明回传链路工作，不能证明路由矩阵已经处理了 PC 或另一台手机的真实声音。

## 8. 构建 HAP

DevEco Studio 中使用 **Build > Build Hap(s)/APP(s) > Build Hap(s)**。命令行等价验证：

```powershell
$env:DEVECO_SDK_HOME='C:\Program Files\Huawei\DevEco Studio\sdk'
$env:HOS_SDK_HOME='C:\Program Files\Huawei\DevEco Studio\sdk\default'
& 'C:\Program Files\Huawei\DevEco Studio\tools\node\node.exe' `
  'C:\Program Files\Huawei\DevEco Studio\tools\hvigor\bin\hvigorw.js' `
  --mode module -p product=default -p module=entry@default -p buildMode=release `
  assembleHap --analyze=normal --parallel --no-incremental --no-daemon
```

未配置个人签名时输出：

```text
entry/build/default/outputs/default/entry-default-unsigned.hap
```

要安装到 Emulator/真机，在 Project Structure 配置自动调试签名后直接 Run。不要手工把空 `material` 写进 `build-profile.json5`；这会触发 `storeFile/storePassword/keyAlias` 等 Schema 错误。

## 9. 自动测试

```powershell
python tools\run_python_tests.py --report docs\test-evidence\python-tests-2026-07-26.json
python tools\run_native_protocol_tests.py --report docs\test-evidence\native-protocol-tests-2026-07-26.json
python tools\e2e_protocol_check.py --report docs\test-evidence\host-e2e-2026-07-26.json
python tools\host_soak_check.py --duration 60 --workers 4 --report docs\test-evidence\host-soak-2026-07-26.json
python tools\check_arkts_lint.py --report docs\test-evidence\arkts-lint-2026-07-26.json
python tools\check_sdk_baseline.py --report docs\test-evidence\sdk-baseline-2026-07-26.json
python tools\check_native_static.py --report docs\test-evidence\native-static-2026-07-26.json
& .\tools\previewer_pixel_audit.ps1
```

当前基线为 ArkTS 35/35、Python 25/25、共用 C++ SMX1 核心 19/19，共 79 项自动测试；C++ 在 ASan/UBSan 下另完成 70,000 次包迭代。主机 TCP/UDP 功能检查 10/10；60 秒并发长稳 10/10；CodeLinter 覆盖 16/16 且 ESLint 0 缺陷；SDK 基线 17/17；双 ABI clang-tidy 项目诊断为 0。ArkTS 测试命令见 `docs/harmonyos-testing.md`。验收时保存 `test_result.txt`、构建日志、模拟器截图和 Diagnostics 日志截图。

## 10. PC 软件 Hub 升级路径

当前仓库没有可运行的真实 PC 音频矩阵命令。升级时按以下顺序实施：

1. 枚举 PC 的采集与渲染端点，并保存稳定设备 ID。
2. 接入 PC 系统回环采集，确认真实 meter 来自 PCM 而非模拟函数。
3. 实现 4x4 float PCM 混音、增益 ramp、静音淡变和限幅。
4. 先向两个独立 USB/有线输出写入不同总线，同时把第三总线通过 SMX1 返回手机。
5. 接入另一台手机发送端或物理输入，再逐步替换为经验证的蓝牙 Sink/Source。

普通 PC 的内置蓝牙是否能同时暴露两个独立输出端点必须实测，不能仅凭“两个耳机均已配对”判断。
