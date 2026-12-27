## Kazumi for Windows 0.7.0

- Windows 11 主窗和设置将最大化按钮交给系统识别，支持悬停唤出贴靠布局。拖动空白标题栏可移动窗口，右键打开系统菜单。弹窗打开时不会点到下面的最大化按钮。
- Windows 11 由系统处理窗口外角。22H2 及以上可在「设置 → 通用」切换侧栏云母材质。内容区保留实色，系统关闭透明效果、高对比度或远程桌面时使用实色侧栏。
- Windows 10 继续使用贴边直角侧栏。修复播放器最大化和还原后图标可能与窗口状态不一致的问题。

### 验证范围

使用同一份 x64 便携包。已在 Windows 10 运行主窗、设置和播放器测试，覆盖标题栏命中、负坐标和材质回退判断。Windows 11 贴靠弹层、云母和外角的实际显示仍待真机验证。

### 安装与更新

已有 Windows 预览版可进入「设置 → 软件更新」，勾选「包含 Windows 预发行版」，点击「检查更新」。首次使用请核对 **Kazumi-0.7.0-win-x64.zip** 和同名 SHA-256 文件，完整解压到独立可写目录，运行 Kazumi.exe。

面向 Windows 10 1809 及以上和 Windows 11 x64。便携版未签名，已包含 .NET 和 LibVLC。网页解析需 WebView2 Runtime，本机文字识别需 x64 Visual C++ 运行库。升级前建议备份应用数据。

[播放指南](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/PLAYER.md) · [功能对照](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/STATUS.md) · [更新和回退](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/UPDATES.md)
