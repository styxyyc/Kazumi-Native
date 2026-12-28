<div align="center">
  <img src="Documentation/Images/AppIcon.png" width="100" alt="Kazumi 暖霞琥珀图标">
  <h1>Kazumi for Mac</h1>
  <p>在 Mac 上整理番剧、导入本地视频，接着上次的进度看。</p>
  <p><strong>macOS 0.2.4 · 构建 7 · macOS 26.0+ · Apple 芯片与 Intel</strong></p>
  <p><a href="https://github.com/styxyyc/Kazumi-Native/releases/download/v0.2.3/Kazumi-macOS-0.2.4.dmg"><strong>下载 DMG</strong></a>　·　<a href="https://github.com/styxyyc/Kazumi-Native/releases/download/v0.2.3/Kazumi-macOS-0.2.4.zip">应用 ZIP</a>　·　<a href="https://github.com/styxyyc/Kazumi-Native/releases/download/v0.2.3/Kazumi-macOS-0.2.4-SHA256SUMS.txt">SHA-256</a>　·　<a href="https://github.com/styxyyc/Kazumi-Native/releases/download/v0.2.3/Kazumi-macOS-0.2.4-Source.zip">源码与文档</a></p>
  <p><a href="https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.2.3">统一发布页</a>　·　<a href="https://github.com/styxyyc/Kazumi-Native/tree/v0.2.3">iOS / iPadOS 0.2.3</a></p>
</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Documentation/Images/HomeDark.jpg">
  <img src="Documentation/Images/Home.jpg" alt="Mac 首页。左侧是资料库导航，右侧显示精选推荐和今日放送，工具栏可以直接打开视频。">
</picture>

[使用说明](使用说明.md) · [快捷键](使用说明.md#键盘与鼠标) · [隐私与联网](Documentation/Privacy.md) · [构建与复测](DEVELOPMENT.md) · [继续开发](HANDOFF.md)

## 0.2.4 的新功能

- 在「设置 → Bangumi」按账号启用[双向追番](使用说明.md#跨设备同步追番)。可选择同步普通集的已看标记，旧的本机追番单独勾选上传。新收藏默认私密。
- 在「自定义首页」拖动手柄、栏目名称或用上下箭头排序。最新动画移到前面时，以横向片架显示，点标题可以继续浏览。
- [卡顿换线](使用说明.md#试播比较和卡顿换源)和开播前试播有独立开关。自动匹配时可保留当前进度，确认备用源出画后再切换。
- 冷启动只显示折纸前景。K 形从左侧折痕向外展开，浅色用柔影，深色用辉光。首页在下方同时加载。

## 连续浏览和规则安装

- 首页保留精选和横向片架。向下滚动到「最新动画」可按首播日期浏览，点「热门动画」或「高分佳作」的「查看全部」可连续向下翻。窗口宽度决定何时加载下一页。
- 在侧栏或「设置 → 视频源规则」点[一键安装规则](使用说明.md#一键安装规则)，只补齐当前仓库中尚未安装的规则。
- 选择[逐条安装规则](使用说明.md#逐条安装与直连备选)可按行添加，也能在 GitHub 不可用时离线安装四条直连备选。选用前可检测当前网络下的搜索与分集。
- 在「设置 → 通用」选择[应用图标](使用说明.md#应用图标和启动动画)。启动动画和运行中的程序坞使用同一款图标。

## 鼠标、键盘和续播

- 用触控板滑动或鼠标翻页。最后一页即使只有几张海报，也可以回到刚才那一页。详情里的选集会根据右侧可用空间重排。
- 在播放器中按 ⌘← 或 ⌘→ 切集。在资料库或设置中编辑文字时，组合键留给当前窗口。暂停、换集和关窗时保存进度。
- 在“设置 → 视频源规则”可以启用开播前的[试播比较](使用说明.md#试播比较和卡顿换源)。默认关闭，不影响本机文件播放。

## 第一次使用

1. 打开 DMG，将 **Kazumi** 拖进 **Applications**，再推出磁盘映像。也可解压 ZIP 后把应用移入“应用程序”。
2. 从“应用程序”打开 Kazumi，选 **文件 → 播放测试片**。内置《暮色湖畔》为 40 秒原创静音片，不需要账号或规则。
3. 把自己的视频拖到窗口，或按 **⇧⌘O** 导入一整季。先核对集号和同名字幕，再开始播放。

> 本构建采用临时签名，尚未做 Developer ID 签名和 Apple 公证。macOS 可能提示无法验证开发者。请核对[0.2.4 校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.2.3/Kazumi-macOS-0.2.4-SHA256SUMS.txt)，也可按[开发指南](DEVELOPMENT.md)自行构建。无需关闭系统保护。

## 从片架到播放器

| 浏览与整理 | 播放与续看 |
| --- | --- |
| [![详情页保留渐变头图和多列选集](Documentation/Images/Detail.jpg)](Documentation/Images/Detail.jpg) | [![独立视频窗口播放暮色湖畔](Documentation/Images/Player.jpg)](Documentation/Images/Player.jpg) |
| 触控板横滑或悬停翻页。右键管理片单，媒体库可以切换到[可排序的表格](Documentation/Images/Table.jpg)。 | 主窗口继续浏览，视频单独播放。空格暂停，方向键跳转，F 全屏。点续看卡进详情，点播放图标直接续播。 |

沿用 Kazumi 的主视觉、海报片架和播放控件。桌面端使用 SwiftUI、AppKit、AVKit 和 AVFoundation，支持可调侧栏、系统菜单、访达导入和独立设置。安装后可独立运行。

公开目录提供作品信息。本版附带四条可选的 [MIT 社区规则](KazumiMac/MacRulePicks-MIT.txt)，初始未安装，不附带番剧正片或用户资料。请只使用有权访问的媒体和服务。媒体库保存在本机。开启双向追番后，仅在支持的客户端间同步所选范围内的追番状态和普通分集已看标记。iOS / iPadOS 0.2.3 可手动交换收藏状态。

## 参与开发

在本源码目录中打开终端，执行下面的检查。

```sh
bash Scripts/CheckMac.sh
```

`macos` 维护 Mac 端，`main` 维护移动端和各平台的下载入口。后台检查会编译应用和宿主测试，运行离线核心用例和无窗口播放检查。它不会启动应用或操作键鼠。

Mac 0.2.4 和 iOS / iPadOS 0.2.3 共用[同一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.2.3)。GitHub 自动生成的 Source code 对应移动版。开发 Mac 版请下载 [Kazumi-macOS-0.2.4-Source.zip](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.2.3/Kazumi-macOS-0.2.4-Source.zip)，或检出 [macos-v0.2.4](https://github.com/styxyyc/Kazumi-Native/tree/macos-v0.2.4)。

[架构](ARCHITECTURE.md) · [设计规范](DESIGN_SYSTEM.md) · [功能范围](FEATURE_PARITY.md) · [验证记录](TEST_REPORT.md) · [版本变化](CHANGELOG.md)

项目为独立维护的非官方客户端，参考 [Kazumi](https://github.com/Predidit/Kazumi)。程序按 [GPL v3](LICENSE) 提供。详见[项目声明](NOTICE.md)和[素材归属](THIRD_PARTY_LICENSES.md)。首页和播放器实窗图沿用此前 Mac 版本，目录中的作品与封面归各自权利人所有。
