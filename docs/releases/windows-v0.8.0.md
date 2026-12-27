## Kazumi for Windows 0.8.0

- 开启自动匹配和线路比较后，在上次看到的位置静音比较同集候选。检查可跳转性、片长和实际出画时间，保留试播结果供查看。比较会增加流量，默认关闭。
- 已保存直链、手选线路、本地文件和下载不参加试播。旧版本未记录选择方式的规则按手选处理，可在播放器的来源菜单允许本集自动试播。首帧前无法打开仍按顺序尝试其他已保存来源。
- 进入迷你窗口或最小化立即取消自动接管。恢复后重新计算等待时间。减少了断流时退出迷你窗的停顿。
- 「设置 → 播放」新增「最小化播放器后继续播放」，默认开启。关闭后最小化会保存进度并暂停，还原后手动继续。

### 使用方法

在「设置 → 视频源规则」开启自动匹配和比较开关。试播只用于已启用规则自动匹配、集号明确的公开作品。「更多 → 查看试播结果」可查看首帧耗时和估算带宽。不同剪辑版本、网络和解码器可能影响续播位置。请只使用可信且有权访问的来源。

### 安装与更新

已有 Windows 预览版可进入「设置 → 软件更新」，勾选「包含 Windows 预发行版」，点击「检查更新」。首次使用请核对 **Kazumi-0.8.0-win-x64.zip** 和同名 SHA-256 文件，完整解压到独立可写目录，运行 Kazumi.exe。

面向 Windows 10 1809 及以上和 Windows 11 x64。便携版未签名，已包含 .NET 和 LibVLC。网页解析需 WebView2 Runtime，本机文字识别需 x64 Visual C++ 运行库。升级前建议备份应用数据。

[播放指南](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/PLAYER.md) · [功能对照](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/STATUS.md) · [更新和回退](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/UPDATES.md)
