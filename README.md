<div align="center">
  <img src="Documentation/Images/AppIcon.png" width="100" alt="Kazumi 暖霞琥珀图标">
  <h1>Kazumi for Mac</h1>
  <p>在 Mac 上整理番剧、导入本地视频，接着上次的进度看。</p>
  <p><strong>0.2.1 · macOS 26.0+ · Apple 芯片与 Intel · 简体中文</strong></p>
  <p><a href="https://github.com/styxyyc/Kazumi-Native/releases/download/macos-v0.2.1/Kazumi-macOS-0.2.1.dmg"><strong>下载 DMG</strong></a>　·　<a href="https://github.com/styxyyc/Kazumi-Native/releases/download/macos-v0.2.1/Kazumi-macOS-0.2.1.zip">下载 ZIP</a>　·　<a href="https://github.com/styxyyc/Kazumi-Native/releases/tag/macos-v0.2.1">版本与校验</a>　·　<a href="https://github.com/styxyyc/Kazumi-Native/tree/main">iPhone 和 iPad 版</a></p>
</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Documentation/Images/HomeDark.jpg">
  <img src="Documentation/Images/Home.jpg" alt="Mac 首页。左侧是资料库导航，右侧显示精选推荐和今日放送，工具栏可以直接打开视频。">
</picture>

[使用说明](使用说明.md) · [快捷键](使用说明.md#键盘与鼠标) · [隐私与联网](Documentation/Privacy.md) · [构建与复测](DEVELOPMENT.md) · [继续开发](HANDOFF.md)

## 第一次使用

1. 打开 DMG，把 **Kazumi** 拖进 **Applications**，再推出磁盘映像。ZIP 解压后得到同一款应用。
2. 从“应用程序”打开 Kazumi，选 **文件 → 播放测试片**。内置《暮色湖畔》为 40 秒原创静音片，不需要账号或规则。
3. 把自己的视频拖到窗口，或按 **⇧⌘O** 导入一整季。先核对集号和同名字幕，再开始播放。

> 本构建采用临时签名，尚未做 Developer ID 签名和 Apple 公证。macOS 可能提示无法验证开发者。请核对[校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/macos-v0.2.1/Kazumi-macOS-0.2.1-SHA256SUMS.txt)，也可按[开发指南](DEVELOPMENT.md)自行构建。无需关闭系统保护。

## 从片架到播放器

| 浏览与整理 | 播放与续看 |
| --- | --- |
| [![详情页保留渐变头图和多列选集](Documentation/Images/Detail.jpg)](Documentation/Images/Detail.jpg) | [![独立视频窗口播放暮色湖畔](Documentation/Images/Player.jpg)](Documentation/Images/Player.jpg) |
| 触控板横滑或悬停翻页。右键管理片单，媒体库可以切换到[可排序的表格](Documentation/Images/Table.jpg)。 | 主窗口继续浏览，视频单独播放。空格暂停，方向键跳转，F 全屏。点续看卡进详情，点播放图标直接续播。 |

沿用 Kazumi 的主视觉、海报片架和播放控件。桌面端使用 SwiftUI、AppKit、AVKit 和 AVFoundation，支持可调侧栏、系统菜单、访达导入和独立设置。安装后可独立运行。

公开目录提供作品信息。应用不附带番剧正片或第三方站点规则包。请只使用有权访问的媒体和服务。当前 Mac 媒体库与其他设备分开保存。

## 参与开发

```sh
git clone -b macos --single-branch https://github.com/styxyyc/Kazumi-Native.git
cd Kazumi-Native
bash Scripts/CheckMac.sh
```

`macos` 维护 Mac 端，`main` 维护移动端。后台检查会编译应用和宿主测试，运行离线核心用例并解码样片。它不会启动应用或操作键鼠。发布源码固定在 [macos-v0.2.1](https://github.com/styxyyc/Kazumi-Native/tree/macos-v0.2.1)。

[架构](ARCHITECTURE.md) · [设计规范](DESIGN_SYSTEM.md) · [功能范围](FEATURE_PARITY.md) · [验证记录](TEST_REPORT.md) · [版本变化](CHANGELOG.md)

项目为独立维护的非官方客户端，参考 [Kazumi](https://github.com/Predidit/Kazumi)。程序按 [GPL v3](LICENSE) 提供。详见[项目声明](NOTICE.md)和[素材归属](THIRD_PARTY_LICENSES.md)。截图来自 Mac 实测，目录中的作品与封面归各自权利人所有。
