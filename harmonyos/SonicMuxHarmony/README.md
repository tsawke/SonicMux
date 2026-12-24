# SonicMux HarmonyOS 工程

这是 SonicMux 的 HarmonyOS 手机控制端，使用 ArkTS、ArkUI 和 NAPI/C++ 实现。

## 导入

使用 DevEco Studio 打开本目录，而不是仓库根目录：

```text
harmonyos\SonicMuxHarmony
```

等待 Sync 完成后，可使用 Previewer、Local Emulator 或真机运行。Local Emulator 还要求登录已获镜像权限的华为账号，并在 Device Manager 下载、创建和启动 HVD。调试签名由 DevEco Studio 自动配置；命令行生成的 `entry-default-unsigned.hap` 仅用于确认工程可编译。

## 运行模式

- Simulation：应用内 Mock Hub，最适合 Previewer 和 UI 演示。
- TCP：连接电脑上的 `tools/hub_simulator.py`，Local Emulator 默认主机为 `10.0.2.2:8765`。
- BLE：真机扫描 SonicMux 自定义 GATT 服务，PCM 不经过 BLE。

TCP/BLE 意外断开后会自动退避重连，并重新获取 Hub 全量快照。仓库根目录可先运行：

```powershell
& .\tools\check_harmony_env.ps1 -Require Build
python tools\e2e_protocol_check.py
```

## 工程结构

- `model/`：动态端口、路由、场景、快照和仪表类型。
- `protocol/`：JSONL v1 编解码、GATT UUID 与分帧。
- `transport/`：Mock、TCP Debug、BLE GATT。
- `service/`：控制器、权限和手机音频网关。
- `view/`：Mixer、Devices、Scenes、Diagnostics。
- `cpp/`：播放捕获、SMX1 UDP、抖动缓冲和 AudioRenderer。
- `src/test/`：ArkTS 合同测试。

## 关键边界

App 不直接承诺获取多路经典蓝牙 PCM，也不承诺让两副普通蓝牙耳机播放不同混音。真实端点连接 SonicMux Hub；Hub 执行 DSP 矩阵，App 负责控制。手机返回音频跟随系统实际选择的本地输出，不强制绕过已连接的音频附件。

详细步骤见仓库根目录的 `docs/runbook.md`。
