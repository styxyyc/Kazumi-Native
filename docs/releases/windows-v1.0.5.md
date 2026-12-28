## Kazumi for Windows 1.0.5 预发行版

[下载 x64 安装包](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.5/Kazumi-1.0.5-win-x64.msi) · [MSI 校验值](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.5/Kazumi-1.0.5-win-x64.msi.sha256) · [便携 ZIP](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.5/Kazumi-1.0.5-win-x64.zip) · [ZIP 校验值](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.5/Kazumi-1.0.5-win-x64.zip.sha256)

首次使用推荐 MSI。两种文件任选其一，均包含 .NET 和 LibVLC，均未签名。下载后请先核对对应的 SHA-256。

### 点播放，先出画的来源先播

- 对已启用的来源自动匹配片名和集号。能解出画面就开始播放，不必等所有网站返回。手选线路、本地视频和已保存的个人直链仍优先保留。
- 「切换来源」只显示当前线路和已经试播出画的备选。可以比较尺寸与等待时间，选中后尽量保留进度和暂停状态。
- 手动搜索按来源分组。点片名后直接查找本集，编号不同再手动对应。更多操作收进「更多来源」。

[选源界面](https://github.com/styxyyc/Kazumi-Native/blob/windows-v1.0.5/docs/screenshots/windows-source-switch.png) · [使用说明与隐私](https://github.com/styxyyc/Kazumi-Native/blob/windows-v1.0.5/docs/SOURCES.md)

### 网页规则和清晰度

- 修复部分网页能找到剧集却一直拿不到媒体的问题。支持嵌套播放器、动态清单、受限的 POST 点播清单和 HTTPS 跳转。兼容部分站点改版后的详情与分集链接。遇到短暂连接故障，公开页面或媒体的读取请求在原有时限内重试一次。
- 区分网页验证、访问被拒绝和无结果。支持的站点可从手动搜索中打开临时验证页。请只使用可信且有权访问的来源。
- 「更多 → 画面与画质」显示可确认的实际尺寸和放大倍数。多档流可选「优先最高画质」，单档视频请换到更清晰的来源。

本次对照了官方索引中 14 条规则，并单独复测 mifun 和 DM84 两集。公开检查截至清单、响应头与必要的文件签名，未下载正片分段。实际解码、音量与换源由本地媒体回归覆盖。[逐条结果与限制](https://github.com/styxyyc/Kazumi-Native/blob/windows-v1.0.5/docs/RULE-COMPATIBILITY.md)

**流量提示**　自动匹配时默认并行静音试播，可能产生额外流量。可在「设置 → 视频源规则」关闭「优先播放最先出画的来源」。卡顿时自动换源仍单独控制。

### 安装与升级

首次使用可输入路径或点击「浏览…」选择目录。更新和修复时沿用原位置。安装版与便携版都可在「设置 → 软件更新」中检查新版本。

**已有安装想换盘**　请先退出 Kazumi，在 Windows「设置 → 应用」中卸载 Kazumi Native，再运行新版 MSI 选择新位置。卸载会保留媒体库、设置和视频。程序目录与数据目录 `%LOCALAPPDATA%\Kazumi.Native` 分开存放。

安装版请选择当前账户可写的本地空文件夹或新目录。浏览时如果选中磁盘根目录或普通的非空父目录，向导会建议使用其中的 `Kazumi Native` 子目录。请以输入框显示的位置为准。安装程序会检查可用空间和路径，防止覆盖便携版。

[浅色安装向导](https://github.com/styxyyc/Kazumi-Native/blob/windows-v1.0.5/docs/screenshots/installer-light.png) · [深色安装向导](https://github.com/styxyyc/Kazumi-Native/blob/windows-v1.0.5/docs/screenshots/installer-dark.png)

便携版请完整解压到可写目录后运行 `Kazumi.exe`。两种版本共用本机资料，请勿同时运行。

适用于 Windows 10 1809 或更高版本及 Windows 11 x64。当前实测为 Windows 10，Win11 的贴靠与材质、混合缩放多屏、实体触控、电视和部分账号服务仍待实机联调。网页解析需要 WebView2 Runtime，文字识别需要 x64 Visual C++ 运行库。

[安装和更新](https://github.com/styxyyc/Kazumi-Native/blob/windows-v1.0.5/docs/UPDATES.md) · [播放指南](https://github.com/styxyyc/Kazumi-Native/blob/windows-v1.0.5/docs/PLAYER.md) · [验收记录](https://github.com/styxyyc/Kazumi-Native/blob/windows-v1.0.5/docs/VERIFICATION.md) · [跨端差异](https://github.com/styxyyc/Kazumi-Native/blob/windows-v1.0.5/docs/WINDOWS11.md)
