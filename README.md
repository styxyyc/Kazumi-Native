<div align="center">
  <img src="docs/screenshots/icon.png" width="86" alt="Kazumi 暖霞琥珀图标">
  <h1>Kazumi for Windows</h1>
  <p>在 Windows 上整理动画、匹配分集，接着上次的进度看。</p>
  <p><strong>1.0.7 未签名预发行版 · Windows 10 / 11 x64 · 简体中文</strong></p>
  <p><a href="https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.7/Kazumi-1.0.7-win-x64.msi"><strong>下载 Windows x64 安装包</strong></a>　·　<a href="https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.7/Kazumi-1.0.7-win-x64.zip">便携 ZIP</a>　·　<a href="https://github.com/styxyyc/Kazumi-Native/releases/tag/windows-v1.0.7">校验值与版本说明</a></p>
  <p><a href="https://github.com/styxyyc/Kazumi-Native/tree/main">iPhone 和 iPad</a>　·　<a href="https://github.com/styxyyc/Kazumi-Native/tree/macos">Mac</a>　·　<a href="CHANGELOG.md">Windows 版本记录</a></p>
</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/windows-homeDark.png">
  <img src="docs/screenshots/windows-homeLight.png" alt="Windows 首页，左侧为快速访问，右侧是精选和今日放送">
</picture>

[首页与片库](docs/LIBRARY.md) · [播放指南](docs/PLAYER.md) · [画面增强、投屏与一起看](docs/ADVANCED.md) · [下载与同步](docs/SYNC.md) · [软件更新](docs/UPDATES.md) · [来源与隐私](docs/SOURCES.md) · [Windows 11 适配与跨端差异](docs/WINDOWS11.md) · [开发计划](docs/PLAN.md) · [76 项功能对照](docs/STATUS.md) · [验收记录](docs/VERIFICATION.md) · [许可](docs/NOTICE.md)

## 1.0.7 安装与直连

安装前检查目标盘回滚目录。遇到错误 1926 风险时，请改用默认目录或便携版。详见[安装说明](docs/UPDATES.md)。

「设置 → 代理与图片」中的「仅直连」让公开资料和海报停用系统 HTTP 代理。自动模式会在原站响应慢时提前尝试备用线路，封面实际解码后才写入缓存。默认规则仓库新增 GitCode，显示实际索引来源，断网时仍可浏览上次保存的有效索引。

开发分支另有「规则播放跟随本机 HTTP 代理」开关。想测试直连时，请同时关闭它并重新打开播放器。详见[播放线路实测与限制](docs/PLAYBACK-NETWORK.md)。此变更暂未包含在 1.0.7 安装包中。

本次使用真实规则获取节目并检查音视频解码。部分站点会返回只有几秒的提示片，自动选源会核对时长并继续试下一路。请查看[在线验证与未通过项目](docs/VERIFICATION.md)、[跨平台网络规范](docs/NETWORK-POLICY.md)和[版本说明](docs/releases/windows-v1.0.7.md)。

## 自动选源与网页播放

点播放后，程序自动匹配本集，优先播放最先出画的一路。点右上角的「切换来源」，就能看到当前线路和已通过试播的备选。检测时原视频继续播放，切换时保留兼容的进度及暂停状态。

<p align="center"><img src="docs/screenshots/windows-source-switch.png" alt="本地样片演示，当前来源和已试播通过的备选" width="396"></p>

「更多 → 画面与画质」可看实际分辨率和放大倍数，多档流可选「优先最高画质」。如果来源只提供一个档位，可直接在切源列表找更清晰的版本。

[14 条官方规则的抽测与限制](docs/RULE-COMPATIBILITY.md) · [播放指南](docs/PLAYER.md) · [使用和隐私](docs/SOURCES.md)

## 直连规则与选源

**首次选源**　打开「设置 → 视频源规则 → 直连规则」，核对站点后点「安装并启用 3 条」，或只启用要用的来源。guangsu、mdzy、lzizy 随客户端提供，安装时无需连接 GitHub。已有同名规则会保留。

| 直连规则 | 在线规则仓库 |
| --- | --- |
| [![选择规则并启用](docs/screenshots/windows-quick-rules.png)](docs/SOURCES.md) | [![按状态筛选和安装](docs/screenshots/windows-rule-catalog.png)](docs/SOURCES.md) |

- 自动选源只使用你启用的规则。搜索、分集和网页都可并行检查，失效绑定会重新查找。手选来源、本地媒体与个人直链优先保留。
- 播放器去掉了四周额外的黑边。拖动窗口边缘时保留当前画面，主窗口在拖动结束后再排版。
- 首页优先加载大图和可见海报。竖版人物图按顶部裁剪，减少圆形头像只显示衣服的情况。
- 「设置 → 代理与图片」可分别控制公开资料备用线路和图片加速。普通搜索遇到原站故障时可改用本机片名索引，结果会标明范围。

[来源、启用与停用](docs/SOURCES.md) · [网络设置与升级提示](docs/ADVANCED.md) · [窗口与直连测试](docs/VERIFICATION.md)

## 首页滚动、设置导航与窗口边界

- 在首页滑动滚轮时，即使指针停在海报上，也能上下浏览整页。按住 Shift 滚动或使用横向滚轮可左右浏览当前片架。
- 设置直接在主窗口打开。切换分类会记住各自的位置，重复点击当前分类不会回到顶部。点击左上方返回箭头、按 Esc 或 Alt + ← 可逐层返回。
- 关闭规则管理、播放诊断、账号与备份等弹窗，会回到原来的设置页。后台检查更新不会重置正在填写的代理或 WebDAV 表单。
- 修改字幕选项只收起当前选项。收起或展开设置侧栏时保留正在编辑的内容。
- 主窗口、播放器和安装向导使用系统阴影。Windows 10 的普通窗口另有一条 1 像素宽的细边线，最大化和全屏时隐藏。

[主窗口内的设置](docs/screenshots/windows-settingsLight.png) · [深色模式](docs/screenshots/windows-settingsDark.png) · [窄窗口与分级返回](docs/screenshots/windows-settings-link.png) · [操作说明](docs/LIBRARY.md#设置与返回)

## 自选安装目录

- 首次安装时可直接输入路径，例如 `D:\Apps\Kazumi Native`，或点「浏览…」选择文件夹。「恢复默认」可回到当前用户的程序目录。
- 安装向导使用应用图标、纯色背景和与主程序一致的青色按钮，跟随 Windows 浅色、深色外观。安装完成后可直接打开 Kazumi。
- 更新和修复会沿用原位置。打开「设置 → 软件更新」可在资源管理器中查看当前程序目录。

**已有安装想换盘**　请先退出 Kazumi，在 Windows「设置 → 应用」中卸载 Kazumi Native，再运行新版 MSI 选择新位置。卸载会保留媒体库、设置和视频。程序目录与数据目录 `%LOCALAPPDATA%\Kazumi.Native` 分开存放。

[浅色安装向导](docs/screenshots/installer-light.png) · [深色安装向导](docs/screenshots/installer-dark.png) · [安装与更新指南](docs/UPDATES.md)

## 画面增强与共享播放

- 播放器的「更多 → 画面与画质」可开启 [2× 画面增强](docs/screenshots/windows-enhanced.png)。限部分本机 SDR H.264 文件，最高约 720p、30 帧。处理速度不足会恢复原画。
- 从「更多 → 共享与外部播放」打开 [DLNA 投屏](docs/screenshots/windows-cast-confirm.png)、Syncplay 一起看或交给本机 mpv。系统媒体键默认可用，显示片名与封面需主动开启。详见[支持范围和隐私](docs/ADVANCED.md)。
- 设置中可以调整[公开资料代理和图片加速](docs/screenshots/windows-network.png)、[缓存管理](docs/screenshots/windows-cache-populated.png)与[播放诊断](docs/screenshots/windows-diagnostic.png)。更新器可在下载中断后自动重连。
- Windows 10 的主窗和设置使用贴边直角侧栏。[窄窗首页](docs/screenshots/windows-minimum.png)缩小侧栏并加强封面文字的对比度。片架支持横向滚动。

真实电视、跨设备房间、外部 mpv、Apple 设备与个人账号仍有待验证的场景。参阅[分项状态](docs/STATUS.md)和[测试记录](docs/VERIFICATION.md)。

## 第一次使用

两个发行包均包含 .NET 和 LibVLC。任选一种方式下载，先在 PowerShell 中运行 `Get-FileHash <文件路径> -Algorithm SHA256`，核对下表中的校验值。预发行版未签名。GitHub 的 Code → Download ZIP 提供的是源码。

| 包类型 | 下载与校验 | 如何使用 |
| --- | --- | --- |
| 安装版 | [MSI](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.7/Kazumi-1.0.7-win-x64.msi) · [SHA-256](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.7/Kazumi-1.0.7-win-x64.msi.sha256) | 双击安装包，在「安装位置」选择可写的新目录或空文件夹，完成后打开 Kazumi。 |
| 便携版 | [ZIP](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.7/Kazumi-1.0.7-win-x64.zip) · [SHA-256](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.7/Kazumi-1.0.7-win-x64.zip.sha256) | 完整解压到独立可写目录，运行 `Kazumi.exe`。请保留同目录的运行时和资源。 |

1. 如要从便携版切换至安装版，请先退出 Kazumi 并备份用户数据，再运行 MSI。两者共用本机媒体库。详见[安装、更新与回退](docs/UPDATES.md)。
2. 从右上角「打开视频」旁的下拉菜单选「播放测试片」试播 40 秒静音短片《暮色湖畔》。也可将视频或单季文件夹拖入窗口，核对顺序和字幕后入库。仅扫描目录第一层。默认引用原视频，也可选[复制到媒体库](docs/screenshots/windows-copy-import.png)。
3. 浏览时间表或搜索 Bangumi 公开作品，点「追番」。从详情页绑定文件、HTTPS 视频地址或规则线路。右键某集可单独调整来源。来源可共存，移除后保留已有进度。
4. 从「设置 → 视频源规则」选用直连规则或在线仓库。也可进入「管理规则」打开[离线示例](docs/screenshots/windows-rule-debug.png)，或导入自己的规则。客户端没有附带第三方正片，请只访问有权使用的内容。
5. 在「设置 → 软件更新」检查 GitHub 发行版。启动时检查默认关闭。安装版和便携版均需确认后才会更新。

## 浏览与播放

| 作品详情 | 独立播放 |
| --- | --- |
| [![分集和简介](docs/screenshots/windows-frieren.png)](docs/screenshots/windows-frieren.png) | [![播放控件与静音样片](docs/screenshots/windows-player.png)](docs/screenshots/windows-player.png) |
| 按公开集号浏览，进度按本季编号保存。分集可切换网格和列表。 | 可边播边浏览，侧栏找回播放窗口，P 进入迷你置顶模式。 |

- [播放设置](docs/screenshots/windows-playbackPrefs.png)可调整快进步长、默认倍速和画面模式。右键播放画面管理来源、片头片尾、定时暂停、[弹幕](docs/screenshots/windows-danmakuPrefs.png)与过滤规则。拖动进度条可预览本机视频帧。
- [字幕与音轨](docs/screenshots/windows-subtitlePrefs.png)支持同名多选一、手选记忆、HTTPS 字幕、编码转换、偏移和语言偏好。
- [首页布局](docs/screenshots/windows-home-layout.png)可拖动排序或隐藏 11 类栏目。主窗与设置均可折叠侧栏，主窗还可拖动分隔线调节宽度。
- [搜索](docs/screenshots/windows-search.png)支持年份、类型、本机片单和离线三语文字识别。发送预览图到 trace.moe 前需要单独确认。可在[时间表](docs/screenshots/windows-quarter.png)按季度浏览并设置提醒。
- [片单](docs/screenshots/windows-mylist.png)与追番独立。导入支持排除、补集、追加和静音试播。可给个人作品匹配公开资料，保留单独的历史和名称。
- [媒体库](docs/screenshots/windows-table.png)可在海报和可排序表格间切换。右键作品管理追番状态，喜爱与追番分别保存。
- [设置](docs/screenshots/windows-settingsLight.png)提供跟随系统、浅色和深色模式，支持四种强调色。首页精选每 8 秒自动切换，可暂停，Shift + 滚轮横向浏览片架。
- [下载管理](docs/screenshots/windows-download-select.png)可选集保存已授权的 HTTPS MP4 和同站点明文点播 HLS。支持暂停、继续、离线播放和[空间管理](docs/screenshots/windows-storage.png)。符合条件的 MP4 可选 [Windows 后台传输](docs/screenshots/windows-system-download.png)。
- [账号与数据](docs/screenshots/windows-data.png)支持 Bangumi 收藏导入与评分、Apple 端 v1 文件备份和 [WebDAV 手动对照](docs/screenshots/windows-compare.png)。逐集选用更新的进度，其他冲突默认保留本机。
- [软件更新](docs/screenshots/windows-updates.png)只选择 Windows x64 资产。下载校验与退出更新分开确认。详见[更新和回退说明](docs/UPDATES.md)。

## 桌面操作

Ctrl + Shift + P 打开快速命令，Ctrl + O 选择视频，Ctrl + K / Ctrl + F 搜索，Ctrl + 1 至 4 切换主入口。Alt + 左方向键或鼠标侧键返回。Ctrl + Shift + O 选择目录，Ctrl + L 打开链接，Ctrl + B 折叠侧栏，Ctrl + H 进入观看历史，Ctrl + J 查看下载，Ctrl + 逗号进入设置。F5 刷新。播放中空格暂停，方向键跳转和调节音量，M 静音，PgUp / PgDn 切集，双击或 F 全屏，Esc 返回，P 迷你置顶，L 锁定，按住右 Shift 临时加速。音轨、字幕或倍速可在底部调整。

## 数据与联网

媒体库、文件路径、观看记录、规则和链接以明文保存在 `%LOCALAPPDATA%\Kazumi.Native` 的 `library.json` 及上一版 `.bak`。主库达到 256 KiB 时，播放中的定期进度另存于 `library.json.progress`，正常关闭会合并回主库。不要公开此目录或导入敏感链接。升级前可退出并备份整个目录。旧版规则升级后需重新启用。

媒体库副本和未完成的系统下载需要 0.9.0 或更新的客户端。仅在选择 Windows 后台传输时把相应链接交给系统。投屏前请核对电视与网络，本地文件使用未加密 HTTP 传输。

登录和 WebDAV 都是可选项，凭据保存在 Windows 凭据管理器中。导出的 JSON 和 WebDAV 文件含明文片单与观看进度，不含媒体、播放链接、规则和凭据。WebDAV 仅同步公开条目。详见[下载与同步](docs/SYNC.md)。

手选字幕和导入的弹幕可以按集保存副本，原始网址不会随副本保存。在线弹幕检索需自行提供弹弹play 授权，凭据仅写入 Windows 凭据管理器。详见[播放指南](docs/PLAYER.md)。

OCR 需要 x64 Visual C++ 运行库。TMDB 剧照、弹弹play 在线弹幕需用户自行提供获批凭据。放送提醒在应用运行时工作，当天再次打开可补发。详见[首页、搜索与媒体库](docs/LIBRARY.md)。

默认获取 Bangumi 资料及 AniList 横幅。连接不畅时可向 api.kazumi.fyi 请求公开资料，通过 GitHub、jsDelivr 或 GitCode 获取默认仓库规则，通过 GitHub 或 jsDelivr 获取片名索引，或通过 wsrv.nl 读取公开图片。未设应用内代理时，1.0.2 的「原站」图片选项会一次性迁移到「自动」，可在「设置 → 代理与图片」改回。启用规则后，自动匹配可发送公开片名和原名，手动搜索发送确认的关键词。联网资料和自动匹配分别控制。自动选源默认并行静音试播，手动切换时也会检查备选，可能产生额外流量。「设置 → 视频源规则」可关闭自动试播。动态网页需要 WebView2 Runtime，站内验证由用户主动打开。

## 源码构建与复核

Windows 客户端使用 C#、.NET 10 和 WPF。主窗口、播放器控件及设置页由 XAML 和 C# 构建，窗口行为与系统阴影接入 Win32 和 DWM。LibVLCSharp.WPF 连接 LibVLC 负责解码播放，WebView2 只用于需要脚本的播放页和用户主动打开的站内验证。安装向导使用 C++ 与 Windows Installer。见[应用项目](src/Kazumi/Kazumi.csproj)和[构建说明](docs/PACKAGING.md)。

面向 Windows 10 1809 或更高版本的 x64 系统，实机测试环境为 Windows 10。使用 PowerShell 7 和 .NET 10 SDK。首次构建需要连接 NuGet。

```powershell
git clone --branch windows --single-branch https://github.com/styxyyc/Kazumi-Native.git
cd Kazumi-Native
dotnet build Kazumi.slnx -c Release
dotnet run --project src/Kazumi -c Release
./verify.ps1 -Package
```

窗口测试需要交互桌面。默认验证还会在独立测试库检查窗口图标、首页滚轮、设置导航、网页播放器、静音选源、头像裁剪与离线安装规则。加上 `-Audio` 用本机双画质视频检查音频输出和断流接管，`-Resize` 检查窗口缩放，`-Direct` 在单独测试进程中关闭代理检查公开资料和官方规则仓库，`-OnlineRules` 访问三条直连规则对应的站点并检查媒体响应头。`-WebPages` 和 `-RuleCatalog` 另行检查[两集样例与官方规则索引](docs/RULE-COMPATIBILITY.md)。临时数据使用项目 `.builds` 与系统临时目录。可合用 `./verify.ps1 -Online -Recovery -Background -Stress -Installer` 检查公开目录、双线路 HLS 断流、BITS 跨进程接续、万部作品的播放与安装回滚。安装测试会临时登记独立的当前用户测试产品并卸载。已还原依赖时可加 `-Offline` 跳过还原。

打包需要 MSVC x64 C++ 工具和 Windows SDK。运行 `./publish.ps1` 首次在项目目录还原 WiX 4.0.6，生成 x64 MSI、ZIP 及各自的 SHA-256 文件到 `out`。具体流程见[打包与签名](docs/PACKAGING.md)。实际测试和未覆盖场景见[验收记录](docs/VERIFICATION.md)。
