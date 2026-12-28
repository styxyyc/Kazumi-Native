## Kazumi for Windows 1.0.2 预发行版

[下载 x64 安装包](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.2/Kazumi-1.0.2-win-x64.msi) · [MSI 校验值](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.2/Kazumi-1.0.2-win-x64.msi.sha256) · [便携 ZIP](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.2/Kazumi-1.0.2-win-x64.zip) · [ZIP 校验值](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.2/Kazumi-1.0.2-win-x64.zip.sha256)

首次使用推荐 MSI。两种文件任选其一，均包含 .NET 和 LibVLC，均未签名。下载后请先核对对应的 SHA-256。

### 首页与设置

- 在首页滑动滚轮时，即使指针停在海报上，也能上下浏览整页。按住 Shift 滚动或使用横向滚轮可左右浏览当前片架。
- 设置直接在主窗口打开。切换分类会记住各自的位置，重复点击当前分类不会回到顶部。点击左上方返回箭头、按 Esc 或 Alt + ← 可逐层返回。
- 关闭规则管理、播放诊断、账号与备份等弹窗，会回到原来的设置页。后台检查更新不会重置正在填写的代理或 WebDAV 表单。
- 修改字幕选项只收起当前选项。收起或展开设置侧栏时保留正在编辑的内容。
- 主窗口、播放器和安装向导使用系统阴影。Windows 10 的普通窗口另有一条 1 像素宽的细边线，最大化和全屏时隐藏。

[主窗口内的设置](https://github.com/styxyyc/Kazumi-Native/blob/windows-v1.0.2/docs/screenshots/windows-settingsLight.png) · [深色外观](https://github.com/styxyyc/Kazumi-Native/blob/windows-v1.0.2/docs/screenshots/windows-settingsDark.png) · [窄窗口返回示例](https://github.com/styxyyc/Kazumi-Native/blob/windows-v1.0.2/docs/screenshots/windows-settings-link.png)

### 安装与升级

首次使用可输入路径或点击「浏览…」选择目录。更新和修复时沿用原位置。安装版与便携版都可在「设置 → 软件更新」中检查新版本。

**已有安装想换盘**　请先退出 Kazumi，在 Windows「设置 → 应用」中卸载 Kazumi Native，再运行新版 MSI 选择新位置。卸载会保留媒体库、设置和视频。程序目录与数据目录 `%LOCALAPPDATA%\Kazumi.Native` 分开存放。

安装版请选择当前账户可写的本地空文件夹或新目录。浏览时如果选中磁盘根目录或普通的非空父目录，向导会建议使用其中的 `Kazumi Native` 子目录。请以输入框显示的位置为准。安装程序会检查可用空间和路径，防止覆盖便携版。

[浅色安装向导](https://github.com/styxyyc/Kazumi-Native/blob/windows-v1.0.2/docs/screenshots/installer-light.png) · [深色安装向导](https://github.com/styxyyc/Kazumi-Native/blob/windows-v1.0.2/docs/screenshots/installer-dark.png)

便携版请完整解压到可写目录后运行 `Kazumi.exe`。两种版本共用本机资料，请勿同时运行。

适用于 Windows 10 1809 或更高版本及 Windows 11 x64。当前实测为 Windows 10，Win11 的贴靠与材质、混合缩放多屏、实体触控、电视和部分账号服务仍待实机联调。网页解析需要 WebView2 Runtime，文字识别需要 x64 Visual C++ 运行库。

[安装和更新](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/UPDATES.md) · [播放指南](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/PLAYER.md) · [验收记录](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/VERIFICATION.md) · [跨端差异](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/WINDOWS11.md)
