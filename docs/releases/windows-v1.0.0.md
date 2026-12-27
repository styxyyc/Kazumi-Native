## Kazumi for Windows 1.0.0 预发行版

[下载 x64 安装包](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.0/Kazumi-1.0.0-win-x64.msi) · [MSI 校验值](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.0/Kazumi-1.0.0-win-x64.msi.sha256) · [便携 ZIP](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.0/Kazumi-1.0.0-win-x64.zip) · [ZIP 校验值](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.0/Kazumi-1.0.0-win-x64.zip.sha256)

首次使用推荐 MSI。两种文件任选其一，均包含 .NET 和 LibVLC，均未签名。下载后请先核对对应的 SHA-256。

### 本版变化

- 新增独立的 Windows x64 安装包。双击 MSI 安装到当前账户，从开始菜单打开。偏好直接运行的用户可继续使用便携 ZIP。
- 「设置 → 软件更新」按当前安装方式选择 MSI 或 ZIP。两种文件分别核对 GitHub 摘要和 SHA-256 校验文件。
- 大型媒体库在播放中只定期写入当前分集进度，正常关闭时再保存完整数据。清空观看记录保留其他作品的排序、喜爱、追番、片单和文件。
- 「设置 → 关于 Kazumi」显示 Windows 版本、主窗口缩放与侧栏背景。Win11 的系统材质不可用时会标明回退原因。

### 安装与升级

- **安装版**　双击 `Kazumi-1.0.0-win-x64.msi`，按向导安装到当前账户。通过 Windows 设置卸载应用，用户媒体库和视频会保留。
- **便携版**　完整解压 `Kazumi-1.0.0-win-x64.zip` 到独立的可写目录，运行 `Kazumi.exe`。旧便携版在「设置 → 软件更新」中检查更新时会继续使用 ZIP。
- **改用安装版**　退出便携版并备份 `%LOCALAPPDATA%\Kazumi.Native`，再运行 MSI。两种方式共用同一份本机资料。请勿同时运行。

适用于 Windows 10 1809 或更高版本及 Windows 11 x64。当前实测为 Windows 10，Win11 的贴靠与材质、混合缩放多屏、实体触控、电视和部分账号服务仍待实机联调。网页解析需要 WebView2 Runtime，文字识别需要 x64 Visual C++ 运行库。

[安装和更新](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/UPDATES.md) · [播放指南](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/PLAYER.md) · [验收记录](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/VERIFICATION.md) · [跨端差异](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/WINDOWS11.md)
