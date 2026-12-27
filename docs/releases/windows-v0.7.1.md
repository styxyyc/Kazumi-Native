## Kazumi for Windows 0.7.1

- 按 Ctrl + Shift + P 或点击侧栏底部的键盘图标，按名称或快捷键查找常用命令。上下键选择，回车执行，Esc 关闭。
- 触屏轻点显示或隐藏控制，双击左侧快退、右侧快进、中间暂停或继续。横滑松手后跳转，支持的本地视频会显示预览帧。长按加速，双指张开铺满，捏合恢复完整画面。长按和横滑可在「设置 → 播放」分别关闭。
- 修复不同缩放的显示器之间切换时迷你窗口可能偏移的问题。恢复窗口时重新检查工作区，避免标题栏落在屏幕外。

### 验证范围

在 Windows 10 实测 150% 缩放和迷你窗口往返，另做 225 组模拟位置测试。在独立播放窗口中模拟 WPF 触点，核对实际解码、预览帧、暂停和倍速。Windows 11 的系统材质与贴靠、实体触屏和混合缩放双屏仍待实机确认。

### 安装与更新

已有 Windows 预览版可进入「设置 → 软件更新」，勾选「包含 Windows 预发行版」，点击「检查更新」。首次使用请核对 **Kazumi-0.7.1-win-x64.zip** 和同名 SHA-256 文件，完整解压到独立可写目录，运行 Kazumi.exe。

面向 Windows 10 1809 及以上和 Windows 11 x64。便携版未签名，已包含 .NET 和 LibVLC。网页解析需 WebView2 Runtime，本机文字识别需 x64 Visual C++ 运行库。升级前建议备份应用数据。

[播放指南](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/PLAYER.md) · [功能对照](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/STATUS.md) · [更新和回退](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/UPDATES.md)
