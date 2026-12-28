## Kazumi for Windows 1.0.1 预发行版

[下载 x64 安装包](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.1/Kazumi-1.0.1-win-x64.msi) · [MSI 校验值](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.1/Kazumi-1.0.1-win-x64.msi.sha256) · [便携 ZIP](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.1/Kazumi-1.0.1-win-x64.zip) · [ZIP 校验值](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.1/Kazumi-1.0.1-win-x64.zip.sha256)

首次使用推荐 MSI。两种文件任选其一，均包含 .NET 和 LibVLC，均未签名。下载后请先核对对应的 SHA-256。

### 自选安装位置

- 首次安装时可直接输入路径，例如 `D:\Apps\Kazumi Native`，或点「浏览…」选择文件夹。「恢复默认」可回到当前用户的程序目录。
- 安装向导使用应用图标、纯色背景和与主程序一致的青色按钮，跟随 Windows 浅色、深色外观。安装完成后可直接打开 Kazumi。
- 更新和修复会沿用原位置。打开「设置 → 软件更新」可在资源管理器中查看当前程序目录。

**已有安装想换盘**　请先退出 Kazumi，在 Windows「设置 → 应用」中卸载 Kazumi Native，再运行新版 MSI 选择新位置。卸载会保留媒体库、设置和视频。程序目录与数据目录 `%LOCALAPPDATA%\Kazumi.Native` 分开存放。

安装版请选择当前账户可写的本地空文件夹或新目录。浏览时如果选中磁盘根目录或普通的非空父目录，向导会建议使用其中的 `Kazumi Native` 子目录。请以输入框显示的位置为准。安装程序会检查可用空间和路径，防止覆盖便携版。

[浅色安装向导](https://github.com/styxyyc/Kazumi-Native/blob/windows-v1.0.1/docs/screenshots/installer-light.png) · [深色安装向导](https://github.com/styxyyc/Kazumi-Native/blob/windows-v1.0.1/docs/screenshots/installer-dark.png)

便携版请完整解压到可写目录后运行 `Kazumi.exe`。两种版本共用本机资料，请勿同时运行。

适用于 Windows 10 1809 或更高版本及 Windows 11 x64。当前实测为 Windows 10，Win11 的贴靠与材质、混合缩放多屏、实体触控、电视和部分账号服务仍待实机联调。网页解析需要 WebView2 Runtime，文字识别需要 x64 Visual C++ 运行库。

[安装和更新](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/UPDATES.md) · [播放指南](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/PLAYER.md) · [验收记录](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/VERIFICATION.md) · [跨端差异](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/WINDOWS11.md)
