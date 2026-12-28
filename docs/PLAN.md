# Kazumi Windows 路线

以用户的 [Kazumi Native](https://github.com/styxyyc/Kazumi-Native) 四入口与 [Mac 计划](https://github.com/styxyyc/Kazumi-Native/blob/main/Documentation/MacPlan.md) 为基线。首页优先续看，首次打开保留自制片。以 [Infuse](https://firecore.com/infuse) 的片架和媒体库为参考，以 [Mac 界面设计约定](https://github.com/styxyyc/Kazumi-Native/blob/macos/DESIGN_SYSTEM.md) 统一两端的精选图、侧栏、片架、选集、播放器与设置，保留 Windows 系统窗口操作。

1. **本机可用**　独立 x64 工程，离线片、文件和单季目录导入，播放、切集、快进、字幕、全屏、断点保存。验证跳集保护和重启续播。
2. **浏览与绑定**　公开条目、日历、独立本地检索、追番、详情和换源。用户手动指定 HTTPS 或导入兼容的 JSON 规则。验证无网回退和缓存。
3. **后续迭代**　对照 [iOS / iPadOS](https://github.com/styxyyc/Kazumi-Native/tree/main) 与 [macOS](https://github.com/styxyyc/Kazumi-Native/tree/macos) 实现，按下表推进。签名和安装器独立验收。

| 版本 | 目标 | 核心验收 |
| --- | --- | --- |
| 0.1.0 | Windows 桌面预览 | 本机播放、公开资料、追番与续播 |
| 0.2.0 | 媒体数据与来源 | 旧库升级、多规则、自动匹配、线路与单集绑定 |
| 0.2.1 | 桌面视觉对齐 | 参考 macOS 的浅深色、侧栏、首页、详情、设置、播放器及 GitHub 更新 |
| 0.3.0 | 播放器 | 弹幕、字幕、片头片尾、画中画和窗口控制 |
| 0.4.0 | 浏览与片库 | 首页、搜索、详情、追番分类与媒体管理 |
| 0.5.0 | 离线与同步 | 下载队列、Bangumi 账号、WebDAV、跨端备份 |
| 0.6.0 | 进阶播放与体验 | 画面增强、投屏、一起看、外观与性能 |
| 0.6.1 | 跟进 Apple 0.2.2 的交互调整 | 片架翻页、各入口独立浏览、进度保存和 HLS 卡顿恢复 |
| 0.7.0 | Windows 11 原生窗口 | 外角、最大化按钮命中与侧栏材质回退 |
| 0.7.1 | 显示器与输入 | 高 DPI、多屏、播放手势、集中命令与键盘 |
| 0.8.0 | 播放一致性 | 续播点试播、指定来源保护、迷你窗、后台音频 |
| 0.9.0 | 媒体与设备 | 本地副本和重连、后台下载、本机视频投送 |
| 1.0.0 | 发行验收 | 稳定性、性能、安装和签名，另做实机验收 |
| 1.0.1 | 自定义安装 | 目录选择、安装向导、升级和修复保留原路径 |
| 1.0.2 | 首页与设置 | 片架滚轮、主窗口内设置、返回路径、滚动位置和系统阴影 |
| 1.0.3 | 直连与播放 | 三条可选规则、选源超时、封面与人物头像、缩放闪烁修复 |
| 1.0.4 | 画质与声音 | 控制单个播放器音量、旧版静音恢复、有声切换与断流测试、透明应用图标 |

每版更新 README、版本记录和实测结果。以 Git 提交为版本边界，在 `windows` 分支同步。0.2.1 起发布独立 Windows 预发行 ZIP，1.0.0 起同时发布自包含 MSI 和两份 SHA-256 校验文件，使用 `windows-v` 标签。私有运行数据、下载目录、账号凭据和编译产物不入库。

## 下一阶段

[Windows 11 适配、跨端差异与验收清单](WINDOWS11.md)

## 当前进度

0.1.0 至 1.0.4 已按顺序推进。当前预发行版提供独立的当前用户安装包、自选目录、安装回滚和签名验证脚本。正式签名、Windows 11 实机与跨设备验证仍未完成。查看[逐项对照](STATUS.md)、[进阶功能](ADVANCED.md)与[验证范围](VERIFICATION.md)。后续优先实机互通、低功耗设备性能、Windows 11 与发布签名，保留独立 Windows 发行渠道。

## 工程决策

- 首先面向 Windows 10 1809 及以上的 x64 设备。用 .NET 10、[WPF](https://learn.microsoft.com/dotnet/desktop/wpf/overview/) 和 Windows 窗口合成，系统文件选择器、DPI 感知、拖放和键盘优先。WinUI 3 也适用，当前阶段自绘片架不依赖额外的 Windows App SDK，WPF 可直接接入已有视频控件。
- 解码、音轨、字幕、HLS 交给 [LibVLC](https://docs.videolan.me/libvlcsharp/docs/getting_started.html)。C# 服务库独立于 UI，Rust 会增加构建、互操作和分发成本，等实测大规模索引或独立跨平台模块需要再决定。
- 本地媒体默认保存引用。0.9.0 增加可选副本、文件归属检查与重新定位。将本地条目、公开元数据、来源和播放进度区分保存。首版用原子替换的 JSON 和上一版备份，大规模媒体库再用压力测试评估 SQLite。0.5.0 开始提供可选账号与手动同步。
