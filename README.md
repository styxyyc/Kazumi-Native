<div align="center">
  <img src="docs/screenshots/icon.png" width="86" alt="Kazumi 暖霞琥珀图标">
  <h1>Kazumi for Windows</h1>
  <p>在 Windows 上整理动画、匹配分集，接着上次的进度看。</p>
  <p><strong>0.9.0 预览 · Windows 10 / 11 x64 · 简体中文</strong></p>
  <p><a href="https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v0.9.0/Kazumi-0.9.0-win-x64.zip"><strong>下载 Windows x64 便携 ZIP</strong></a>　·　<a href="https://github.com/styxyyc/Kazumi-Native/releases/tag/windows-v0.9.0">校验值与版本说明</a></p>
  <p><a href="https://github.com/styxyyc/Kazumi-Native/tree/main">iPhone 和 iPad</a>　·　<a href="https://github.com/styxyyc/Kazumi-Native/tree/macos">Mac</a>　·　<a href="CHANGELOG.md">Windows 版本记录</a></p>
</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/windows-homeDark.png">
  <img src="docs/screenshots/windows-homeLight.png" alt="Windows 首页，左侧为快速访问，右侧是精选和今日放送">
</picture>

[首页与片库](docs/LIBRARY.md) · [播放指南](docs/PLAYER.md) · [画面增强、投屏与一起看](docs/ADVANCED.md) · [下载与同步](docs/SYNC.md) · [软件更新](docs/UPDATES.md) · [来源与隐私](docs/SOURCES.md) · [Windows 11 适配与跨端差异](docs/WINDOWS11.md) · [开发计划](docs/PLAN.md) · [76 项功能对照](docs/STATUS.md) · [验收记录](docs/VERIFICATION.md) · [许可](docs/NOTICE.md)

## 0.9.0 新增内容

- 本地导入默认引用原视频。可改选「复制到媒体库」，查看空间估算，一并复制选中的同名字幕。副本设为首选，原文件作为备用来源。
- 原视频搬家后，打开本集的来源列表，用文件夹按钮重新定位。移除副本会核对文件内容，保留原件和进度。
- 选择一个没有查询参数的公开 HTTPS MP4 直链，可在确认页选「Windows 后台传输」。已经交给 BITS 的当前任务可在退出后继续，重新打开时验证播放后入库。常规队列仍可处理多集和点播 HLS。
- 本机 MP4 支持 DLNA 投屏。逐次确认后，仅向所选电视的局域网 IPv4 地址提供当前文件。关闭共享会立即停止提供数据。

## 画面增强与共享播放

- 播放器的「更多 → 画面与画质」可开启 [2× 画面增强](docs/screenshots/windows-enhanced.png)。限部分本机 SDR H.264 文件，最高约 720p、30 帧。处理速度不足会恢复原画。
- 从「更多 → 共享与外部播放」打开 [DLNA 投屏](docs/screenshots/windows-cast-confirm.png)、Syncplay 一起看或交给本机 mpv。系统媒体键默认可用，显示片名与封面需主动开启。详见[支持范围和隐私](docs/ADVANCED.md)。
- 设置中可以调整[公开资料代理和图片加速](docs/screenshots/windows-network.png)、[缓存管理](docs/screenshots/windows-cache-populated.png)与[播放诊断](docs/screenshots/windows-diagnostic.png)。更新器可在下载中断后自动重连。
- Windows 10 的主窗和设置使用贴边直角侧栏。[窄窗首页](docs/screenshots/windows-minimum.png)缩小侧栏并加强封面文字的对比度。片架支持横向滚动。

真实电视、跨设备房间、外部 mpv、Apple 设备与个人账号仍有待验证的场景。参阅[分项状态](docs/STATUS.md)和[测试记录](docs/VERIFICATION.md)。

## 第一次使用

1. 解压完整发布包，运行 `Kazumi.exe`。请保留同目录的运行时、Assets 和 libvlc 子目录。无需安装 VLC、Rust 或 .NET。预览版未签名。GitHub 的 Download ZIP 提供项目源码，需按下方说明构建。
2. 从右上角「打开视频」旁的下拉菜单选「播放测试片」试播 40 秒静音短片《暮色湖畔》。也可将视频或单季文件夹拖入窗口，核对顺序和字幕后入库。仅扫描目录第一层。默认引用原视频，也可选[复制到媒体库](docs/screenshots/windows-copy-import.png)。
3. 浏览时间表或搜索 Bangumi 公开作品，点「追番」。从详情页绑定文件、HTTPS 视频地址或规则线路。右键某集可单独调整来源。来源可共存，移除后保留已有进度。
4. 从「设置 → 视频源规则」打开[离线示例](docs/screenshots/windows-rule-debug.png)，或导入可信规则后逐条启用。程序不提供第三方正片和预装规则。请只访问有权使用的内容。
5. 在「设置 → 软件更新」检查 GitHub 发行版。启动时检查默认关闭。首次使用请完整解压到可写的独立文件夹，不要把个人文件放入程序目录。

## 浏览与播放

| 作品详情 | 独立播放 |
| --- | --- |
| [![分集和简介](docs/screenshots/windows-frieren.png)](docs/screenshots/windows-frieren.png) | [![播放控件与静音样片](docs/screenshots/windows-player.png)](docs/screenshots/windows-player.png) |
| 按公开集号浏览，进度按本季编号保存。分集可切换网格和列表。 | 可边播边浏览，侧栏找回播放窗口，P 进入迷你置顶模式。 |

- [播放设置](docs/screenshots/windows-playbackPrefs.png)可调整快进步长、默认倍速和画面模式。右键播放画面管理来源、片头片尾、定时暂停、[弹幕](docs/screenshots/windows-danmakuPrefs.png)与过滤规则。拖动进度条可预览本机视频帧。
- [字幕与音轨](docs/screenshots/windows-subtitlePrefs.png)支持同名多选一、手选记忆、HTTPS 字幕、编码转换、偏移和语言偏好。
- [首页布局](docs/screenshots/windows-home-layout.png)可拖动排序或隐藏 11 类栏目。主窗与设置使用直角贴边侧栏，点击折叠，拖动分隔线调整宽度。
- [搜索](docs/screenshots/windows-search.png)支持年份、类型、本机片单和离线三语文字识别。发送预览图到 trace.moe 前需要单独确认。可在[时间表](docs/screenshots/windows-quarter.png)按季度浏览并设置提醒。
- [片单](docs/screenshots/windows-mylist.png)与追番独立。导入支持排除、补集、追加和静音试播。可给个人作品匹配公开资料，保留单独的历史和名称。
- [媒体库](docs/screenshots/windows-table.png)可在海报和可排序表格间切换。右键作品管理追番状态，喜爱与追番分别保存。
- [独立设置](docs/screenshots/windows-settingsLight.png)提供跟随系统、浅色和深色模式，支持四种强调色。首页精选每 8 秒自动切换，可暂停，Shift + 滚轮横向浏览片架。
- [下载管理](docs/screenshots/windows-download-select.png)可选集保存已授权的 HTTPS MP4 和同站点明文点播 HLS。支持暂停、继续、离线播放和[空间管理](docs/screenshots/windows-storage.png)。符合条件的 MP4 可选 [Windows 后台传输](docs/screenshots/windows-system-download.png)。
- [账号与数据](docs/screenshots/windows-data.png)支持 Bangumi 收藏导入与评分、Apple 端 v1 文件备份和 [WebDAV 手动对照](docs/screenshots/windows-compare.png)。逐集选用更新的进度，其他冲突默认保留本机。
- [软件更新](docs/screenshots/windows-updates.png)只选择 Windows x64 资产。下载校验与退出更新分开确认。详见[更新和回退说明](docs/UPDATES.md)。

## 桌面操作

Ctrl + Shift + P 打开快速命令，Ctrl + O 选择视频，Ctrl + K / Ctrl + F 搜索，Ctrl + 1 至 4 切换主入口。Alt + 左方向键或鼠标侧键返回。Ctrl + Shift + O 选择目录，Ctrl + L 打开链接，Ctrl + B 折叠侧栏，Ctrl + H 进入观看历史，Ctrl + J 查看下载，Ctrl + 逗号进入设置。F5 刷新。播放中空格暂停，方向键跳转和调节音量，M 静音，PgUp / PgDn 切集，双击或 F 全屏，Esc 返回，P 迷你置顶，L 锁定，按住右 Shift 临时加速。音轨、字幕或倍速可在底部调整。

## 数据与联网

媒体库、文件路径、观看记录、规则和链接以明文保存在 `%LOCALAPPDATA%\Kazumi.Native` 的 `library.json` 及上一版 `.bak`。不要公开此目录或导入敏感链接。升级前可退出并备份整个目录。旧版规则升级后需重新启用。

媒体库副本和未完成的系统下载需要 0.9.0 或更新的客户端。仅在选择 Windows 后台传输时把相应链接交给系统。投屏前请核对电视与网络，本地文件使用未加密 HTTP 传输。

登录和 WebDAV 都是可选项，凭据保存在 Windows 凭据管理器中。导出的 JSON 和 WebDAV 文件含明文片单与观看进度，不含媒体、播放链接、规则和凭据。WebDAV 仅同步公开条目。详见[下载与同步](docs/SYNC.md)。

手选字幕和导入的弹幕可以按集保存副本，原始网址不会随副本保存。在线弹幕检索需自行提供弹弹play 授权，凭据仅写入 Windows 凭据管理器。详见[播放指南](docs/PLAYER.md)。

OCR 需要 x64 Visual C++ 运行库。TMDB 剧照、弹弹play 在线弹幕需用户自行提供获批凭据。放送提醒在应用运行时工作，当天再次打开可补发。详见[首页、搜索与媒体库](docs/LIBRARY.md)。

默认获取 Bangumi 资料及 AniList 横幅。启用规则后，自动匹配可发送公开片名，手动搜索发送确认的关键词。联网资料和自动匹配分别开关。多线路试播产生额外流量，仅在自动匹配与比较均开启时工作。静态网页解析需要 WebView2 Runtime。

## 源码构建与复核

面向 Windows 10 1809 或更高版本的 x64 系统，实机测试环境为 Windows 10。使用 PowerShell 7 和 .NET 10 SDK。首次构建需要连接 NuGet。

```powershell
git clone --branch windows --single-branch https://github.com/styxyyc/Kazumi-Native.git
cd Kazumi-Native
dotnet build Kazumi.slnx -c Release
dotnet run --project src/Kazumi -c Release
./verify.ps1 -Package
```

窗口测试需要交互桌面，隔离数据位于 `.builds`。传 `-Online` 可附加公开资料回归，`-Recovery` 在本机生成双线路 HLS 并模拟播放中断。`-Background` 使用 Windows BITS 在本机回环测试暂停、进程退出和接续。可合用 `./verify.ps1 -Online -Recovery -Background -Package` 执行完整检查。依赖已还原时可加 `-Offline` 跳过还原。只打包可运行 `./publish.ps1`。发布目录、便携 ZIP 和 SHA-256 文件生成在 `out`，不进入 Git。
