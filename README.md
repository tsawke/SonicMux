# SonicMux

[English](README.en.md) | [设计文档](docs/README.md)

SonicMux 是一个多设备音频路由原型。HarmonyOS 应用负责发现设备、选择输入和输出，并将路由指令发送给音频中枢。例如，用户可以在手机上把一台电脑的输出切换到不同的播放设备。第一版设计提供四个输入和四个输出。

## 从模拟器开始

在 DevEco Studio 中打开 `harmonyos/SonicMuxHarmony`。先使用应用内的 Simulation 模式检查路由界面，再从仓库根目录启动控制协议模拟器。

```sh
python tools/hub_simulator.py --help
python tools/hub_simulator.py
```

模拟器默认监听本机。按[联调指南](docs/harmonyos-testing.md)连接模拟器并检查路由状态。涉及实际音频质量、设备配对和无线稳定性的测试需要对应硬件，详见[验收清单](docs/acceptance-test.md)。

[早期网页原型](archive/web-feasibility-2026-06-18/)记录了交互设计的演变。当前实现位于 [harmonyos](harmonyos/) 和 [tools](tools/)。
