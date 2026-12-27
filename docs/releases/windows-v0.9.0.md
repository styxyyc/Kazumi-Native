## Kazumi for Windows 0.9.0

- 本地导入默认引用原视频。可改选「复制到媒体库」，查看空间估算，一并复制选中的同名字幕。副本设为首选，原文件作为备用来源。
- 原视频搬家后，打开本集的来源列表，用文件夹按钮重新定位。移除副本会核对文件内容，保留原件和进度。
- 选择一个没有查询参数的公开 HTTPS MP4 直链，可在确认页选「Windows 后台传输」。已经交给 BITS 的当前任务可在退出后继续，重新打开时验证播放后入库。常规队列仍可处理多集和点播 HLS。
- 本机 MP4 支持 DLNA 投屏。逐次确认后，仅向所选电视的局域网 IPv4 地址提供当前文件。关闭共享会立即停止提供数据。

### 升级前请留意

建议先退出程序并备份 `%LOCALAPPDATA%\Kazumi.Native`。使用媒体库副本或未完成的 Windows 系统传输时，旧版将拒绝打开新格式，防止丢失管理记录。跨端备份格式保持 v1，不含视频。

系统下载使用 Windows 自带的 BITS，要求保持登录且服务可用。设备投屏使用未加密 HTTP，接收方可以保存内容，请仅在可信网络共享有权播放的视频。本机已验证跨进程后台传输和模拟接收端，实体电视和 Windows 11 真机仍待验证。

### 安装与更新

已有 Windows 预览版可进入「设置 → 软件更新」，勾选「包含 Windows 预发行版」，点击「检查更新」。首次使用请核对 **Kazumi-0.9.0-win-x64.zip** 和同名 SHA-256 文件，完整解压到独立可写目录，运行 Kazumi.exe。

面向 Windows 10 1809 及以上和 Windows 11 x64。便携版未签名，已包含 .NET 和 LibVLC。网页解析需 WebView2 Runtime，本机文字识别需 x64 Visual C++ 运行库。升级前建议备份应用数据。

[播放指南](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/PLAYER.md) · [功能对照](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/STATUS.md) · [更新和回退](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/UPDATES.md)
