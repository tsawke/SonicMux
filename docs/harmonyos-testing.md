# 没有华为手机时的 HarmonyOS 测试方案

更新时间：2026-07-26

## 推荐组合

没有华为手机也能完成 UI、状态机、协议和大部分异常流程：

1. DevEco Studio Previewer 验证纯 UI 和动画。
2. Local Emulator + Python Hub 模拟器验证真实 TCP JSONL、SMX1 包和测试音回传；它不验证真实 4x4 PCM。
3. ArkTS 单元测试 + Python 测试验证协议合同和失败回滚。
4. AppGallery Connect 云调试/云测试补充设备兼容性。
5. BLE、系统播放捕获、真实音频路由和多蓝牙并发最终在真机与 Hub 上验收。

DevEco Studio 下载入口：[华为开发者联盟](https://developer.huawei.com/consumer/cn/deveco-studio/)；模拟器创建步骤以华为的[官方 Emulator 指南](https://developer.huawei.com/consumer/en/doc/harmonyos-guides/ide-emulator-create)为准。

## 第一次导入

1. 安装当前稳定版 DevEco Studio，首次启动时安装 HarmonyOS SDK、Native SDK 和 Emulator。
2. 选择 **Open Project**，打开：

```text
harmonyos\SonicMuxHarmony
```

3. 等待右下角 Sync 和 OHPM 安装完成。
4. 若提示 SDK 不存在，在 **Settings > SDK** 安装 API 12 兼容组件及 IDE 推荐的 API 21 目标组件。
5. 若要运行到设备，打开 **File > Project Structure > Signing Configs**，登录华为开发者账号并启用自动调试签名。

项目根 `build-profile.json5` 有意不保存证书密码和签名材料，因此命令行构建会产出 unsigned HAP；不要把个人 `.p12`、`.cer`、`.p7b` 或密码提交到仓库。

## Previewer

在 `entry/src/main/ets/pages/Index.ets` 打开预览，选择 Phone 设备。Previewer 使用 `src/mock/Libsonicmux_audio.mock.ets`，不会访问原生音频设备。

可验证：

- 360x800、430x932 纵屏布局和四页底部导航。
- 输出优先混音流程、场景切换、仪表和信号动画。
- 横屏或宽度不小于 620 vp 时出现完整动态矩阵。
- Diagnostics 中的“减少动态效果”开关。

不可验证：BLE、TCP 真连接、系统授权弹窗、NAPI 播放捕获、AudioRenderer 和后台行为。此时使用应用内 Simulation 模式即可；本地演示保持 App 在前台，连续后台音频任务必须另在真机验收。

Previewer 的 FakeUIAbility 可能在截图顶端或底端显示白色工具安全区，这不是页面背景。应用的 `EntryAbility` 已把真实窗口状态栏和导航栏配置为深色背景、浅色内容；最终外观仍需在 Emulator 或真机确认。

## Local Emulator

1. 打开 **Tools > Device Manager**。
2. 优先使用 DevEco Studio 6.1.0 Beta2 及以上在中国大陆提供的预配置 Emulator：从设备下拉框或 **Tools > Device Manager > Image** 下载。旧版或未显示预配置设备时，登录具备权限的华为账号，在 **Local Emulator > New Emulator** 下载 Phone 镜像并创建 HVD。建议选择 IDE 推荐的兼容镜像、至少 4 GB RAM；首次使用还需在 BIOS/UEFI 开启 CPU Virtualization，并按 DevEco 提示启用 Windows 虚拟化组件。
3. 启动模拟器，运行 `entry` 的 `default` 配置。
4. 在电脑的仓库根目录运行：

```powershell
python tools\hub_simulator.py
```

5. App 进入 **Devices**，Gateway host 保持 `10.0.2.2`，选择 **TCP**。

`10.0.2.2` 是本地模拟器访问宿主机的常用地址，优先配合模拟器默认的 `127.0.0.1` 监听测试。若该镜像不能转发宿主回环，运行 `python tools\hub_simulator.py --bind 0.0.0.0`，App 填 `ipconfig` 显示的电脑局域网 IPv4，并只允许 Windows 防火墙的专用网络访问。控制端口为 TCP `8765`。

可验证：动态 1–8 端口快照、JSONL 分帧、路由 ACK、场景、重连、日志和仪表。可用以下命令模拟弱链路：

```powershell
python tools\hub_simulator.py --ack-delay-ms 180 --drop-rate 0.25
```

模拟器不等价于真实蓝牙射频环境。不同 Emulator 镜像对 BLE、屏幕录制授权和音频设备支持不完整，因此这些结果不能作为真机验收。

若 Device Manager 的设备列表异常为空，先关闭 DevEco Studio，再按官方指南备份并清理 `%LOCALAPPDATA%\Huawei\DevEcoStudio<版本>` 缓存后重试；不要从非官方地址下载 HVD。

## PC 软件 Hub 分级验证

当前 `tools/hub_simulator.py` 只验证协议状态、SMX1 包、端点续租和 440 Hz 返回测试音。要让 PC 替代定制 Hub，必须另行完成真实音频后端，不能把当前模拟 meter 当作 PCM 混音证据。

建议分两级：

1. PC-A：PC 系统回环音频进入真实 4x4 mixer，两个不同输出总线分别写入两个 USB/有线音频端点，第三总线经 SMX1 返回 HarmonyOS 真机。
2. PC-B：在 PC-A 通过后，将独立端点逐步替换为经验证的蓝牙 Sink/Source，记录并发能力、延迟、漂移和断线恢复。

PC-A 可以证明软件音频矩阵成立，不要求先制作 PCB；PC-B 或专用硬件 Hub 才能证明普通蓝牙附件的完整目标。详细实现清单见 [`pc-software-hub.md`](pc-software-hub.md)。

## 自动测试

Python 协议测试：

```powershell
python tools\run_python_tests.py --report docs\test-evidence\python-tests-2026-07-26.json
```

无需 Emulator 的真实 socket 集成检查：

```powershell
python tools\e2e_protocol_check.py --report docs\test-evidence\host-e2e-2026-07-26.json
```

它启动临时 4x4 Hub，通过真实 TCP 验证分片握手、固定 3x3、独立路由、场景、拒绝语义、附件扫描/配对/稳定 ID 重连、12.5 Hz meter、断线快照和 <=200 ms 本机 ACK，再通过真实 UDP 先注册手机回传端点，再验证 SMX1 双向 5 ms PCM 包。PCM 内容是测试向量/测试音，未经过 PC 真实采集和 4x4 样本混音。它证明协议端点可互操作，但仍不等价于 HarmonyOS App 已在 Emulator 中连通或真实音频矩阵完成。

60 秒并发控制与 UDP 长稳检查：

```powershell
python tools\host_soak_check.py --duration 60 --workers 4 --report docs\test-evidence\host-soak-2026-07-26.json
```

该检查覆盖并发命令幂等、命令 ID 冲突、TCP 分片、坏帧恢复、反复重连、最终权威快照、每秒回传端点续租、连续 5 ms SMX1 上下行，以及压力结束后的 200 次控制反馈探针。它是主机稳定性证据，不替代真机 + Hub 的 30 分钟音频验收。

API 12 兼容基线：

```powershell
python tools\check_sdk_baseline.py --report docs\test-evidence\sdk-baseline-2026-07-26.json
```

该检查读取当前 DevEco SDK 的原生头文件与 ArkTS `.d.ts`，验证项目调用的 17 个关键声明最高从 API 12 可用。

ArkTS 单元测试可在 DevEco Studio 的测试目录右键运行，也可用工程自带 Hvigor：

```powershell
$env:DEVECO_SDK_HOME='C:\Program Files\Huawei\DevEco Studio\sdk'
$env:HOS_SDK_HOME='C:\Program Files\Huawei\DevEco Studio\sdk\default'
& 'C:\Program Files\Huawei\DevEco Studio\tools\node\node.exe' `
  'C:\Program Files\Huawei\DevEco Studio\tools\hvigor\bin\hvigorw.js' `
  --mode module -p product=default -p module=entry@default test --no-daemon
```

结果文件位于 `entry/.test/default/intermediates/test/coverage_data/test_result.txt`。Hvigor 任务退出码不能替代结果文件中的 Failure/Error 检查。

DevEco CodeLinter 完整检查：

```powershell
python tools\check_arkts_lint.py --report docs\test-evidence\arkts-lint-2026-07-26.json
```

脚本会使用 DevEco 安装目录的 `sdk` 父目录加载 OpenHarmony 与 HarmonyOS SDK，确认全部 16 个生产 ArkTS 文件被实际报告，并把结果绑定到源码 SHA-256。当前 ESLint 缺陷为 0；4 条页面根组件性能建议保留，因为这些组件各实例化一次且承担页面级类型与状态边界，不位于 `ForEach` 中。

DevEco PreviewBuild 完成后，可从仓库根目录自动启动原生 Preview Server、点击四页并重建手机/平板像素证据：

```powershell
& .\tools\previewer_pixel_audit.ps1
```

该工具只使用 DevEco 自带 Node 与 WebSocket 包，不安装 npm 依赖；它会清理自己启动的 Previewer 进程，不会结束 IDE 已有的 PreviewBuild watcher。

当前结果：ArkTS 35/35、Python 25/25、共用 C++ SMX1 核心 19/19，共 79 项自动测试；C++ 在 ASan/UBSan 下另完成 70,000 次包迭代。主机功能检查 10/10；60 秒长稳 10/10；CodeLinter 16/16、ESLint 0；SDK 基线 17/17。四页手机与 Tablet 的 Previewer 像素审计见 `docs/test-evidence/previewer-pixel-audit-2026-07-26.json`。

主机直接执行 HarmonyOS 网关共用的 SMX1 C++ 核心：

```powershell
python tools\run_native_protocol_tests.py --report docs\test-evidence\native-protocol-tests-2026-07-26.json
```

双 ABI NAPI/C++ 静态分析：

```powershell
python tools\check_native_static.py --report docs\test-evidence\native-static-2026-07-26.json
```

## 云端设备

没有本地模拟器时，可使用 AppGallery Connect 的 Cloud Debugging 和 Cloud Testing：

- Cloud Debugging：远程安装、操作和查看日志，适合屏幕适配、生命周期和权限外观检查。
- Cloud Testing：兼容性、稳定性、性能、功耗和安全测试，适合复赛材料。

入口与能力说明见 [AppGallery Connect](https://developer.huawei.com/consumer/cn/doc/overview/AppGallery-connect)。云测试上传的是已配置发布证书、以 release 模式构建的 HAP/APP；当前仓库内虽为 release HAP，但仍是 unsigned，不能直接作为云测试安装包。具体条件见华为[自定义测试指南](https://developer.huawei.com/consumer/cn/doc/doccenter-submission/agc-help-cloudtest-customizetest-0000002255036404)。

云端设备通常无法接入你桌面的 SonicMux Hub、USB 开发板或两副蓝牙耳机，因此不能替代 BLE 与真实音频链路验收。可用受控测试服务器时再启用 TCP Debug，切勿把无鉴权的 `8765` 端口直接暴露到互联网。

## 真机最终验收

真机必须验证：

- BLE 扫描、授权拒绝、重新授权、GATT MTU 分片、断线重连。
- 系统播放捕获授权，以及 DRM、私密和通话流不可捕获的提示。
- Hub 返回流经 AudioRenderer 播放到系统当前真实输出。
- 手机连接耳机后，App 只显示 AudioRoutingManager 观察到的路由，不承诺强制扬声器。
- Hub 的多路经典蓝牙、USB UAC2、DSP、ASRC、RF 共存和长时间稳定性。

最低真机网关组合是 1 台 HarmonyOS 手机和 1 台运行模拟器的 PC；它只能验证权限、TCP/UDP 与系统当前输出。PC 软件矩阵组合还需要两个可并发工作的独立音频输出端点。完整多蓝牙组合是 1 台 HarmonyOS 手机、1 台专用 Hub 或已补齐真实音频后端的 PC、所需蓝牙接口资源和 2 个蓝牙输出附件。完整用例见 `docs/acceptance-test.md`。
