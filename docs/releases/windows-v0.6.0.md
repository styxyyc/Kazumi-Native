## Kazumi for Windows 0.6.0

- Windows 10 主窗与设置沿用直角贴边侧栏，优化窄窗首页文字对比度和横向滚动。修正暂停后立即换源时可能回退几百毫秒的问题。
- 「画面与画质」增加兼容本地 SDR H.264 视频的 2× 边缘插值。最高约 720p、30 帧，处理较慢会恢复原画。
- 「共享与外部播放」增加手动 DLNA 投屏、Syncplay 一起看和可选 mpv 交接。Windows 系统媒体键可用，向系统展示片名和封面需主动开启。
- 设置新增公开资料代理、图片加速、分类缓存清理和播放诊断。程序内更新支持下载中断重连、续传及完整包校验。

### 安装与更新

已有 Windows 预览版可在「设置 → 软件更新」保留「包含 Windows 预发行版」，点击「检查更新」。旧客户端若遇到下载中断，可以取消后重试。

首次使用请核对 **Kazumi-0.6.0-win-x64.zip** 及同名 SHA-256 文件，完整解压到独立可写目录，运行 Kazumi.exe。升级前建议退出并备份应用数据目录。Windows 10 / 11 x64，便携包未签名，包含 .NET 和 LibVLC。网页解析需 WebView2 Runtime，本机 OCR 需 x64 Visual C++ 运行库。

### 使用范围

请仅播放或投送已获授权的内容。DLNA 需接收器直接读取公网 HTTPS 链接，确认前请核对设备。一起看需双方各自准备视频，使用可信的免密码 TLS 服务器。mpv 需自行提供本机程序。

Windows 10 已测试原生窗口、系统媒体控制与本地视频。投屏、一起看和 mpv 交接使用模拟接收端或测试进程，仍需真机验证。详见[使用指南](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/ADVANCED.md)和[各平台功能对照](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/STATUS.md)。
