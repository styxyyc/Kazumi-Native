## Kazumi for Windows 1.0.4 预发行版

[下载 x64 安装包](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.4/Kazumi-1.0.4-win-x64.msi) · [MSI 校验值](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.4/Kazumi-1.0.4-win-x64.msi.sha256) · [便携 ZIP](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.4/Kazumi-1.0.4-win-x64.zip) · [ZIP 校验值](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.4/Kazumi-1.0.4-win-x64.zip.sha256)

首次使用推荐 MSI。两种文件任选其一，均包含 .NET 和 LibVLC，均未签名。下载后请先核对对应的 SHA-256。

### 切换画质后声音正常

- 在「更多 → 画面与画质」更改播放上限，继续使用原有进度、音量和暂停状态。主动静音后换画质仍保持静音。
- 旧播放器退出、备用线路试播和时间线预览不会把正在播放的声音一起关掉。
- 修复部分 HLS 视频刚出画时，因时长尚未返回而误报「备选视频时长不同」的问题。多档自适应流无法确定当前分辨率时，菜单显示所选上限。

**升级后仍无声**　如果 Windows 保留了旧版的静音状态，播放器会提示你点击扬声器或按 M。此操作只恢复当前 Kazumi 进程的声音，不修改系统总音量或其他应用。

### Windows 透明图标

去掉白色底板，原图的橙色播放键和 K 形折影一起等比例放大。任务栏、开始菜单、主窗口、播放器和安装向导采用同一套图标。

[浅色与深色背景原尺寸对比](https://github.com/styxyyc/Kazumi-Native/blob/windows-v1.0.4/docs/screenshots/windows-taskbar.png)

### 安装与升级

首次使用可输入路径或点击「浏览…」选择目录。更新和修复时沿用原位置。安装版与便携版都可在「设置 → 软件更新」中检查新版本。

**已有安装想换盘**　请先退出 Kazumi，在 Windows「设置 → 应用」中卸载 Kazumi Native，再运行新版 MSI 选择新位置。卸载会保留媒体库、设置和视频。程序目录与数据目录 `%LOCALAPPDATA%\Kazumi.Native` 分开存放。

安装版请选择当前账户可写的本地空文件夹或新目录。浏览时如果选中磁盘根目录或普通的非空父目录，向导会建议使用其中的 `Kazumi Native` 子目录。请以输入框显示的位置为准。安装程序会检查可用空间和路径，防止覆盖便携版。

[浅色安装向导](https://github.com/styxyyc/Kazumi-Native/blob/windows-v1.0.4/docs/screenshots/installer-light.png) · [深色安装向导](https://github.com/styxyyc/Kazumi-Native/blob/windows-v1.0.4/docs/screenshots/installer-dark.png)

便携版请完整解压到可写目录后运行 `Kazumi.exe`。两种版本共用本机资料，请勿同时运行。

适用于 Windows 10 1809 或更高版本及 Windows 11 x64。当前实测为 Windows 10，Win11 的贴靠与材质、混合缩放多屏、实体触控、电视和部分账号服务仍待实机联调。网页解析需要 WebView2 Runtime，文字识别需要 x64 Visual C++ 运行库。

[安装和更新](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/UPDATES.md) · [播放指南](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/PLAYER.md) · [验收记录](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/VERIFICATION.md) · [跨端差异](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/WINDOWS11.md)
