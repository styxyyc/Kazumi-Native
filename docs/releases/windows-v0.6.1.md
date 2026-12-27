## Kazumi for Windows 0.6.1

- 主窗口和设置使用直角贴边侧栏，选中项和海报保留小圆角。缩窄窗口时自动调整导航、分集和音量控件。
- 首页片架支持整卡翻页。悬停可点左右箭头，键盘焦点在片架内时用 PgUp / PgDn 翻页、Home / End 跳到首尾。
- 切换侧栏入口会保留各自的浏览位置。再点当前入口回到顶部。暂停、切集、换源和关窗会及时保存进度。
- 修复本机 2× 画面增强偶尔拖慢窗口操作、过早回到原画的问题。

### 卡顿时试播备用线路

在「设置 → 视频源规则」打开「比较候选线路及卡顿时尝试切换」。试播增加流量，新安装默认关闭，升级保留已有选择。

在线点播卡住后，播放器可在原进度静音试播备选。时长相符且连续出画后才切换。原线路恢复、暂停、快进、点「继续等待」或关窗都会取消试播。可在「更多 → 查看试播结果」查看本集的估算带宽与耗时。

已在 Windows 10 上使用本机双线路 HLS 测试。实际能否切换取决于来源、可跳转性和网络情况。请仅使用可信且有权访问的内容。

### 安装与更新

已有 Windows 预览版可进入「设置 → 软件更新」，勾选「包含 Windows 预发行版」，点击「检查更新」。首次使用请核对 **Kazumi-0.6.1-win-x64.zip** 和同名 SHA-256 文件，完整解压到独立可写目录，运行 Kazumi.exe。

面向 Windows 10 1809 及以上和 Windows 11 x64。便携版未签名，已包含 .NET 和 LibVLC。网页解析需 WebView2 Runtime，本机文字识别需 x64 Visual C++ 运行库。升级前建议备份应用数据。

[播放指南](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/PLAYER.md) · [功能对照](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/STATUS.md) · [更新和回退](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/UPDATES.md)
