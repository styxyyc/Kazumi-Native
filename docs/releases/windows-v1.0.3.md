## Kazumi for Windows 1.0.3 预发行版

[下载 x64 安装包](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.3/Kazumi-1.0.3-win-x64.msi) · [MSI 校验值](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.3/Kazumi-1.0.3-win-x64.msi.sha256) · [便携 ZIP](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.3/Kazumi-1.0.3-win-x64.zip) · [ZIP 校验值](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.3/Kazumi-1.0.3-win-x64.zip.sha256)

首次使用推荐 MSI。两种文件任选其一，均包含 .NET 和 LibVLC，均未签名。下载后请先核对对应的 SHA-256。

### 三条直连规则

在「设置 → 视频源规则 → 直连规则」核对站点后，可单独启用 guangsu、mdzy 或 lzizy，也可以一次安装三条。安装文件随程序提供，首次使用无需访问 GitHub。同名规则和停用状态会保留。「规则仓库」支持直接搜索、筛选、安装和更新。

启用后，站点会收到你确认的搜索词或自动匹配的公开片名。仅使用你信任且有权访问的来源。当前测试网络关闭代理后，三条规则均能匹配同一作品第一集并返回媒体响应头。不同地区、时段和站点的可用性会有变化。

[查看直连规则](https://github.com/styxyyc/Kazumi-Native/blob/windows-v1.0.3/docs/screenshots/windows-quick-rules.png) · [仓库列表](https://github.com/styxyyc/Kazumi-Native/blob/windows-v1.0.3/docs/screenshots/windows-rule-catalog.png) · [规则来源与隐私](https://github.com/styxyyc/Kazumi-Native/blob/windows-v1.0.3/docs/SOURCES.md)

### 选源、窗口和图片

- 修复慢站点让播放器一直停在检查候选线路的问题。可用线路先打开，整轮超时后支持原地重试和手动切换。
- 放大主窗口标志，统一任务栏、开始菜单和播放器的应用图标，为高缩放屏幕增加中间尺寸。
- 去掉播放器四周额外的黑边，保留调整窗口大小的操作。缩放时推迟页面重排，减少主窗口和视频窗口闪烁。
- 角色与配音头像从上方取景。首页先加载大图和附近的海报，普通卡片优先读取缩略图。
- 公开目录、图片和默认规则仓库遇到连接问题时可自动切换线路。普通搜索失败时可在本机匹配公开片名索引。备用搜索会标明结果有限。

**升级提示**　未在应用内设置代理时，1.0.2 保存的「原站」图片选项会一次性改为「自动」。若只想用原站，请在「设置 → 代理与图片」关闭「自动切换公开线路」，并将「图片加速」调为「原站」。详见[网络设置](https://github.com/styxyyc/Kazumi-Native/blob/windows-v1.0.3/docs/ADVANCED.md)。

### 安装与升级

首次使用可输入路径或点击「浏览…」选择目录。更新和修复时沿用原位置。安装版与便携版都可在「设置 → 软件更新」中检查新版本。

**已有安装想换盘**　请先退出 Kazumi，在 Windows「设置 → 应用」中卸载 Kazumi Native，再运行新版 MSI 选择新位置。卸载会保留媒体库、设置和视频。程序目录与数据目录 `%LOCALAPPDATA%\Kazumi.Native` 分开存放。

安装版请选择当前账户可写的本地空文件夹或新目录。浏览时如果选中磁盘根目录或普通的非空父目录，向导会建议使用其中的 `Kazumi Native` 子目录。请以输入框显示的位置为准。安装程序会检查可用空间和路径，防止覆盖便携版。

[浅色安装向导](https://github.com/styxyyc/Kazumi-Native/blob/windows-v1.0.3/docs/screenshots/installer-light.png) · [深色安装向导](https://github.com/styxyyc/Kazumi-Native/blob/windows-v1.0.3/docs/screenshots/installer-dark.png)

便携版请完整解压到可写目录后运行 `Kazumi.exe`。两种版本共用本机资料，请勿同时运行。

适用于 Windows 10 1809 或更高版本及 Windows 11 x64。当前实测为 Windows 10，Win11 的贴靠与材质、混合缩放多屏、实体触控、电视和部分账号服务仍待实机联调。网页解析需要 WebView2 Runtime，文字识别需要 x64 Visual C++ 运行库。

[安装和更新](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/UPDATES.md) · [播放指南](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/PLAYER.md) · [验收记录](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/VERIFICATION.md) · [跨端差异](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/WINDOWS11.md)
