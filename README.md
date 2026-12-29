<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Documentation/Brand/AppIconDark.png">
    <img src="Documentation/Brand/AppIcon.png" width="110" height="110" alt="Kazumi 暖霞琥珀应用图标">
  </picture>
</p>

<h1 align="center">Kazumi Native</h1>

<p align="center">
  <strong>为 iPhone、iPad 和 Mac 设计的原生番剧播放器</strong><br>
  基于 SwiftUI 构建 · 独立维护的非官方客户端
</p>

<p align="center">
  <a href="Documentation/Brand/AppleDevices.svg"><img src="Documentation/Brand/AppleDevices.svg" width="100%" alt="Kazumi Native 在 iPhone、iPad 和 Mac 上的界面"></a>
</p>

<p align="center">
  <a href="https://github.com/styxyyc/Kazumi-Native/releases/latest"><img src="Documentation/Brand/DownloadMobile.svg" width="210" alt="前往最新正式版，选择 iPhone / iPad 的 IPA"></a>
  <a href="https://github.com/styxyyc/Kazumi-Native/releases/latest"><img src="Documentation/Brand/DownloadMac.svg" width="210" alt="前往最新正式版，选择 Mac 的 DMG"></a>
</p>

<p align="center">
  两个按钮均打开最新正式版。展开 <strong>Assets</strong> 选择安装包，缺少对应平台时请查看<a href="https://github.com/styxyyc/Kazumi-Native/releases">全部版本</a>。<br>
  <a href="#安装到设备">安装与校验</a> · <a href="使用说明.md">使用说明</a> · <a href="KNOWN_ISSUES.md">已知问题</a> · <a href="CONTRIBUTING.md">参与开发</a>
</p>

## Apple 原生客户端

在时间表里找到今天更新的番剧，点「追番」加入媒体库。也可以导入自己的视频文件夹，核对集号后从上次的进度继续看。

- **[iPhone](Documentation/Screenshots/Phone-Detail.jpg)**　单列浏览分集简介。播放时双击画面两侧快退或快进 10 秒，长按临时加速。
- **[iPad](Documentation/Screenshots/Pad-Detail.jpg)**　横屏收起侧栏，两列并排选集。从[顶部导航](Documentation/Screenshots/Pad-HomeLandscape.jpg)打开时间表。
- **[Mac](Documentation/Screenshots/Mac-Library.jpg)**　按观看状态筛选媒体库。按 ⌘O 打开单个视频，按 ⇧⌘O 导入整季，在独立窗口播放。

[![Mac 上的葬送的芙莉莲，播放、追番和双列分集](Documentation/Screenshots/Mac-Detail.jpg)](Documentation/Screenshots/Mac-Detail.jpg)

[播放手势与键盘](使用说明.md#播放操作) · [跳过片头片尾](使用说明.md#续播和片头片尾) · [离线观看](使用说明.md#离线观看) · [清理缓存](使用说明.md#清理海报和缩略图)

## 安装到设备

在[最新正式版](https://github.com/styxyyc/Kazumi-Native/releases/latest)展开 **Assets**，按下表选择附件。各平台可能单独发布，若没有对应文件，请在[全部版本](https://github.com/styxyyc/Kazumi-Native/releases)中向前查找包含该平台的正式版。安装前核对同一发布页的 SHA-256。

| 设备 | 当前源码最低要求 | 选择附件 | 安装方式 |
| --- | --- | --- | --- |
| iPhone | iOS 27 · arm64 | `Unsigned.ipa` | 自行重签后侧载 |
| iPad | iPadOS 27 · arm64 | 与 iPhone 共用 IPA | 自行重签后侧载 |
| Mac | macOS 26 · Apple 芯片 | `.dmg` 或应用 `.zip` | 退出旧版，将应用拖入「应用程序」 |

Mac 整合版使用临时签名，未经 Apple 公证，系统可能阻止启动。[历史 Mac 0.2.4 发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.2.3)中的安装包另含未经实机验证的 Intel 架构。移动版 0.2.4 构建 8 已通过模拟器回归，真机重签待验证。其他版本请查阅对应发布说明与[测试记录](TEST_REPORT.md)。

[安装步骤](使用说明.md#安装到设备) · [安装与升级自查](使用说明.md#安装与升级自查) · [历史安装包与校验值](Documentation/Releases.md)

## 技术架构

- **界面与共享逻辑**　从[工程架构](ARCHITECTURE.md)了解 SwiftUI 界面与 Mac 窗口分工，再看[两个应用如何共用 KazumiCore](Documentation/AppleIntegration.md)。
- **媒体播放**　查看 [AVFoundation 在线播放流程](Documentation/RemotePlayback.md)和 [Matroska 解析与换封装限制](Documentation/Matroska.md)。
- **验证与发布**　按[播放检查清单](Documentation/PlaybackChecks.md)复现问题，提交前核对 [CI 检查](Documentation/CI.md)。

## 参与维护

[历史安装包、完整提交与 SHA-256](Documentation/Releases.md) · [版本和升级说明](Documentation/Releases.md#升级前后)

欢迎一起改进分集匹配、播放续接和窗口布局。[贡献指南](CONTRIBUTING.md)列出了统一工程的构建与测试入口。反馈问题请使用[本仓库 Issues](https://github.com/styxyyc/Kazumi-Native/issues)。

维护者已在 iPhone 和 iPad 真机试用，未反馈明显问题，未记录具体构建号。各版本的测试环境和覆盖范围见[三端验证记录](TEST_REPORT.md)和 [Mac 0.2.4 历史记录](https://github.com/styxyyc/Kazumi-Native/blob/macos-v0.2.4/TEST_REPORT.md)。

## 许可与声明

Kazumi Native 是参考 [Kazumi](https://github.com/Predidit/Kazumi) 独立开发的非官方客户端，与原团队没有隶属关系。原版请访问 [kazumi.app](https://kazumi.app/)。应用不提供番剧正片。截图中的作品、封面和资料归相应权利人所有，请仅使用获授权的内容。

程序采用 [GNU GPL 第 3 版](LICENSE)，独立的 KazumiRules 规则仓库采用 [MIT 许可](Licenses/KazumiRules-MIT.txt)。再分发前请阅读[项目声明](NOTICE.md)与[第三方归属](THIRD_PARTY_LICENSES.md)。反馈问题前请移除个人资料、媒体地址和凭据，详见[隐私与联网说明](Documentation/Privacy.md)。

[三端源码与测试](DEVELOPMENT.md) · [合并记录](Documentation/AppleIntegration.md)

[其他平台的实验版本](Documentation/OtherPlatforms.md)
