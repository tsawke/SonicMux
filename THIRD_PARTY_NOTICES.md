# SonicMux 第三方依赖声明

审计日期：2026-07-24

SonicMux 项目源码采用 [Apache License 2.0](LICENSE)。原型源码包不包含 `oh_modules/`、HarmonyOS SDK、DevEco Studio、系统镜像或其他构建缓存。

## 已登记依赖

| 名称 | 版本 | 用途 | 许可证 | 来源 |
| --- | --- | --- | --- | --- |
| `@ohos/hypium` | `1.0.28` | ArkTS 开发/单元测试依赖，不进入应用运行时业务逻辑 | Apache-2.0 | [OpenHarmony ArkXtest](https://gitee.com/openharmony/testfwk_arkxtest) |

锁定信息：

- Registry：`https://ohpm.openharmony.cn/ohpm/@ohos/hypium/-/hypium-1.0.28.har`
- Integrity：`sha512-ijwDrxKoV43IghpM+6GXm+WFoZG60icE0bRcf+fhdoiI1jOw/Y2WafdIQwsC95IuS8OHgVLqrmTGhkxVr0Hatg==`
- 声明位置：`harmonyos/SonicMuxHarmony/oh-package.json5`
- 锁文件：`harmonyos/SonicMuxHarmony/oh-package-lock.json5`

## 外部工具链

HarmonyOS SDK、Native SDK、DevEco Studio、Hvigor、OHPM、HVD 镜像及系统运行库由开发者环境另行安装，不在本仓库或原型源码 ZIP 中再分发，其使用受各自许可和平台条款约束。

当前界面图标由 ArkUI 文本/系统能力和项目自身代码构成；原型源码包未捆绑外部字体、照片、音频样本或第三方媒体素材。后续新增依赖或素材时，必须在此文件登记名称、版本、用途、来源和许可证后再发布。
