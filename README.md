<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Documentation/Brand/AppIconDark.png">
    <img src="Documentation/Brand/AppIcon.png" width="110" height="110" alt="Kazumi 暖霞琥珀应用图标">
  </picture>
</p>

<h1 align="center">Kazumi Native</h1>

<p align="center">
  <strong>为 iPhone、iPad 和 Mac 设计的原生番剧播放器</strong><br>
  基于 SwiftUI 构建 · 独立维护的非官方客户端
</p>

<p align="center">
  <a href="Documentation/Brand/AppleDevices.svg"><img src="Documentation/Brand/AppleDevices.svg" width="100%" alt="Kazumi Native 在 iPhone、iPad 和 Mac 上的界面"></a>
</p>

<!-- release ios button 0.6.5.49 -->
<a href="https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.6.5"><img src="Documentation/Brand/DownloadMobile.svg" width="210" alt="iPhone / iPad 0.6.5 · 构建 49 · IPA 发布页"></a>
<!-- /release -->
<!-- release macos button 0.6.5.49 -->
<a href="https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.6.5"><img src="Documentation/Brand/DownloadMac.svg" width="210" alt="Mac 0.6.5 · 构建 49 · DMG 发布页"></a>
<!-- /release -->

<p align="center">
  按钮打开对应平台发布页，在 Assets 选择附件。<br>
  <a href="#安装到设备">安装与校验</a> · <a href="使用说明.md">使用说明</a> · <a href="KNOWN_ISSUES.md">已知问题</a> · <a href="CONTRIBUTING.md">参与开发</a>
</p>

## Apple 原生客户端

**0.6.6 · Emby 播放控制与章节预览**　拖动进度条时可查看目标时间和可用的章节图片。详见[播放操作](使用说明.md#emby-媒体库)。

**第一次看**　从时间表选番，点「追番」加入媒体库。按季度查找时可点「加载更多」，筛选只覆盖已加载的作品。在线播放先[安装并启用可信规则](使用说明.md#获取视频源规则)。三端都能在随附规则详情核对来源和许可，离线安装当前一条，不覆盖同名项。也可主动联网检测示例作品是否列出第 1 集，检测不请求视频。仓库中有多条规则可安装或更新时，可只勾选需要的规则，核对来源和数量后再确认。安装结果会区分可重试的失败项和不兼容的跨站提交，重试只处理前者。开启自动匹配并保留原片名时，核对集号后点「自动匹配并播放第 … 集」，应用才会向参与匹配的站点发送片名。也可以手动选源。

**左右滑动切换栏目**　在 iPhone 和 iPad 上，左右滑动排行榜内容可切换日榜、周榜等榜单。本次打开排行榜期间，切回原榜单时会按作品定位到之前浏览的条目。iPhone 排行榜改用横向行分隔线。搜索、追番、时间表的星期视图和多来源匹配结果也支持横滑。每次只切换相邻一栏，仍可点按。Mac 可在搜索结果、追番和规则来源等局部区域横划。表格优先横滚，文本编辑区保留原操作。[查看规则编辑中的滑动区域](使用说明.md#获取视频源规则)

**找对这一集**　从详情页日历跨页定位分集，或点「检查上次来源」查看原线路列出的集数。定位不会播放。当前来源的其他线路已列出目标集时，可切过去核对，再手动确认。「显示来源」只筛选已有结果，在线路内查找已加载的条目也无需联网。在多来源搜索页点「搜索全部」或用键盘提交片名，都会把片名发给参与本次搜索的全部来源。手选时请核对目录号、本季位置和来源编号。续播按本季位置记录，目录明确时自动匹配会避开冲突的集号。安装成功、排期或来源列出分集，都不能保证该集可播。

**从官方 Kazumi 接着看**　在「导入与导出」选择历史快照，或从「WebDAV 同步」主动读取同一目录的快照。[核对本季实际集号](使用说明.md#从官方应用取回观看位置)后逐条保存到本机。快照可能落后，不会写回官方目录。

**管理追番**　在「我的追番」按[片名、原名或已有别名查找](使用说明.md#在追番里查找片名)，保留当前状态筛选和排序。在「在看」列表中，有观看进度、有效上次来源和待看集的作品可用「查待看集」。勾选后点查询才会向上次来源核对分集。明确列出后，可点「播放」或「继续观看」接着看。查询不会启动播放，仍需视频可用。要与官方 Kazumi 共享追番状态，可在两端使用[同一 Bangumi 账号](使用说明.md#通过-bangumi-同步追番)，先在官方端同步收藏，再在本应用开启同步。默认关闭，不同步播放秒数。开启后可按作品查看待提交的变更，也可选择在本机取消过的作品，下次同步按线上状态恢复。

**接着看**　用「查看今日在看」快捷指令选番，点「续看」。连接 WebDAV 后，可从公开作品的「详情 → 更多 → 同步本作进度」按集对照，只取回或确认同步这部作品。在观看历史里点「[读取并对照](使用说明.md#两台设备共享进度)」查看最近三条分集进度差异，确认合并才会写入。

**自己的视频和离线内容**　播放系统离线包前先选择已缓存的音轨和字幕。[按集导入文件](使用说明.md#从文件导入)时可以查看复制进度和取消，文件提供方响应慢时取消可能延迟。文件夹导入会在复制每集视频前检查勾选的外挂字幕。下载 HLS 时尽量匹配首选语言，离线列表显示分集进度和实际保存的音轨、内嵌字幕。在「媒体库 → 本地媒体」可[按作品暂停或继续下载](使用说明.md#离线观看)。继续本作也会恢复单独暂停的分集。混有保存网址时，可选「只播本地副本」并指定起播集。在线播放失败且本集有可用副本时，点「用本地副本续播」继续当前集。两项只限制本次视频队列，其他服务仍按原设置运行。选集下载时可以跨页只选当前作品和线路中能重试的失败分集。新选择会替换原勾选并跳到首项所在页，点「下载」并确认后才开始。

- **[iPhone](Documentation/Screenshots/Phone-Detail.jpg)**　双击画面两侧默认快退或快进 10 秒。从画面顶部下拉收起。顶部以下左侧竖滑调亮度，右侧调播放器音量，最高为设备当前音量。iPhone 和 iPad 可在播放选项调高已静音的播放器音量。输出设备支持时，也可使用系统音量控件。在「设置 → 播放 → 播放手势」关闭「竖滑调亮度和音量」后，也可从画面中部下滑收起。横滑时手指上移再左右微调，也可在外挂字幕中[查找台词](使用说明.md#字幕与弹幕)，点一句回看。
- **[iPad](Documentation/Screenshots/Pad-Detail.jpg)**　横屏收起侧栏，两列并排选集。外接键盘按 ⌘← 或 ⌘→ 切集。从[顶部导航](Documentation/Screenshots/Pad-HomeLandscape.jpg)打开时间表。
- **[Mac](Documentation/Screenshots/Mac-Library.jpg)**　按 ⌘O 打开视频，按 ⇧⌘O 导入整季，在独立窗口播放。可在「逐条安装规则」中[离线安装随附规则](使用说明.md#获取视频源规则)。

[![Mac 上的葬送的芙莉莲，播放、追番和双列分集](Documentation/Screenshots/Mac-Detail.jpg)](Documentation/Screenshots/Mac-Detail.jpg)

**没找到或播不了**　编辑规则时可用本地样本查看 XPath 匹配行数、缺少标题或链接无效等提示。搜索番剧时若仍显示旧结果，可按提示重试刷新失败的第一页或未加载的下一页。自动找源时按顺序错峰查询，最多同时查三家，有空位时再补查。需要确认作品时，先看与片名或原名相同的候选，再按来源和序号核对。

**番剧资料**　自动模式可在 Bangumi 与 agm.lat 公开镜像间恢复，搜索词和账号只发原站。带 ECH 的构建还支持原站加密握手。可在「网络与缓存 → 番剧条目加速」选择仅官方原站，详见[网络范围](使用说明.md#网络范围)。

**手动补查与换线**　不必等所有来源返回。「再查一个来源」只向新选的一家发送一次片名，保留当页结果，不扩大顶部搜索范围。搜到错误季度时，点「换片名搜索」只重查这一家。在本页点「恢复上次结果」无需重发。在手动搜索、加载规则索引或播放遇到连接问题时，可从「公开内容代理」检查设置，返回后手动重试。

**播放中断**　Mac 开启自动恢复后，符合条件的普通线路在播放中明确失败时，会直接尝试从原进度接续。手动换线时，点「换到线路 N」按原顺序尝试同集的下一条可用线路。使用[指定代理](Documentation/PlaybackNetwork.md#指定代理下的能力)时自动匹配优先找同集 HLS 点播。连播遇到可唯一确定的下一集 HTTPS MP4 时需重新确认，站点须支持精确区间读取和强版本标识。无法核实代理出口会停止播放，系统也可能预读整片。

**播放与弹幕**　本机点播拖动定位相差至少 10 秒时，可短暂点「回到」返回原位置。[拖动进度条或横滑定位](使用说明.md#播放操作)时，可尝试预览本地文件、已存且未受保护的系统 HLS 离线包和部分在线视频。取图失败时只显示时间。符合条件的在线 HLS 点播在停稳后才尝试取图，可能额外下载视频分片。Apple 芯片 Mac 播放 720p 及以下的在线 SDR HLS 时，可在播放选项开启[低清画面增强](Documentation/SuperResolution.md)，沿用双三次或选择实验性 Anime4K。暂停时显示原画。在弹幕设置中开启「进度条显示弹幕分布」，可查看本机已加载的本集弹幕在各时段的数量。分布随偏移和过滤设置变化，默认关闭。拖动原来的滑块即可定位。

[播放手势与键盘](使用说明.md#播放操作) · [跳过片头片尾](使用说明.md#续播和片头片尾) · [离线观看](使用说明.md#离线观看) · [清理缓存](使用说明.md#清理海报和缩略图) · [网络诊断](Documentation/NetworkAcceptance.md) · [Metal 增强](Documentation/SuperResolution.md)

## 安装到设备

<!-- release ios links 0.6.5.49 -->
[iPhone / iPad 0.6.5 · 构建 49](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.6.5) · [IPA](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.6.5/Kazumi-iOS-iPadOS-0.6.5-build49-9e484d0c24cc-Unsigned.ipa) · [SHA-256](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.6.5/SHA256SUMS.txt)
<!-- /release -->

<!-- release macos links 0.6.5.49 -->
[Mac 0.6.5 · 构建 49](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.6.5) · [DMG](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.6.5/Kazumi-macOS-arm64-0.6.5-build49-9e484d0c24cc-AdHoc.dmg) · [ZIP](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.6.5/Kazumi-macOS-arm64-0.6.5-build49-9e484d0c24cc-AdHoc.zip) · [SHA-256](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.6.5/SHA256SUMS.txt)
<!-- /release -->

[其他平台与预览版](Documentation/OtherPlatforms.md) · [全部发布](https://github.com/styxyyc/Kazumi-Native/releases)

安装前核对同一发布页的 SHA-256。

| 设备 | 当前源码最低要求 | 选择附件 | 安装方式 |
| --- | --- | --- | --- |
| iPhone | iOS 27 · arm64 | `Unsigned.ipa` | 自行重签后侧载 |
| iPad | iPadOS 27 · arm64 | 与 iPhone 共用 IPA | 自行重签后侧载 |
| Mac | macOS 26 · Apple 芯片 | `.dmg` 或应用 `.zip` | 退出旧版，将应用拖入「应用程序」 |

Mac 包使用临时签名，未经 Apple 公证，系统可能阻止启动。请保留安全设置。升级前导出媒体库并保留原视频，沿用兼容的签名和应用标识。

[安装步骤](使用说明.md#安装到设备) · [安装与升级自查](使用说明.md#安装与升级自查) · [历史安装包与校验值](Documentation/Releases.md)

## Emby 媒体库

在 iPhone、iPad 和 Mac 上打开「设置 → Emby 媒体库」，可在「浏览媒体库」中[搜索电影和剧集](使用说明.md#emby-媒体库)、选择媒体版本与轨道、读取和回报观看进度。

请使用服务器本地账号和系统信任的 HTTPS 地址。除公开域名外，可手动填写家庭服务器的私网 IPv4、方括号内的 IPv6 唯一本地地址或 .local 主机名。证书须匹配所填地址，访问家庭网络时请允许本地网络权限。播放限同源受控 MP4 或同源点播 HLS。MP4 需要精确区间响应和强 ETag，原文件或首选服务器流播放失败，可在播放器内手动切换一次到 H.264/AAC 兼容流，沿用同一版本和上次有效进度。兼容流及轨道处理取决于服务器权限和能力。

网络 MKV 由服务器处理。仅 Mac 已验证组合可请求分片 MP4（fMP4）请求，5.1 限明确标为六声道的 AC-3 或 E-AC-3。是否保留原轨由服务器决定。移动端仍未开放 fMP4 请求。未验证画中画实际进出、硬件直通或扬声器输出。未实测真实 NAS、系统钥匙串、移动真机或跨设备进度同步。详见[操作与限制](使用说明.md#emby-媒体库)。

## 技术架构

- **界面与共享逻辑**　从[工程架构](ARCHITECTURE.md)了解 SwiftUI 界面与 Mac 窗口分工，再看[两个应用如何共用 KazumiCore](Documentation/AppleIntegration.md)。
- **媒体播放**　查看 [AVFoundation 在线播放流程](Documentation/RemotePlayback.md)和 [Matroska 解析、AC-3 / E-AC-3 换封装与限制](Documentation/Matroska.md)。
- **验证与发布**　按[播放检查清单](Documentation/PlaybackChecks.md)复现问题，提交前核对 [CI 检查](Documentation/CI.md)。

## 参与维护

[历史安装包、完整提交与 SHA-256](Documentation/Releases.md) · [版本和升级说明](Documentation/Releases.md#升级前后)

欢迎一起改进分集匹配、播放续接和窗口布局。[贡献指南](CONTRIBUTING.md)列出了统一工程的构建与测试入口。反馈问题请使用[本仓库 Issues](https://github.com/styxyyc/Kazumi-Native/issues)。

[测试环境与范围](TEST_REPORT.md) · [早期真机试用记录（构建号未记录）](Documentation/Releases.md#早期真机试用记录) · [真机验收清单](Documentation/DeviceValidation.md) · [历史发行记录](CHANGELOG.md)

## 许可与声明

Kazumi Native 是参考 [Kazumi](https://github.com/Predidit/Kazumi) 独立开发的非官方客户端，与原团队没有隶属关系。原版请访问 [kazumi.app](https://kazumi.app/)。应用不提供番剧正片。截图中的作品、封面和资料归相应权利人所有，请仅使用获授权的内容。

程序采用 [GNU GPL 第 3 版](LICENSE)，独立的 KazumiRules 规则仓库采用 [MIT 许可](Licenses/KazumiRules-MIT.txt)。再分发前请阅读[项目声明](NOTICE.md)与[第三方归属](THIRD_PARTY_LICENSES.md)。反馈问题前请移除个人资料、媒体地址和凭据，详见[隐私与联网说明](Documentation/Privacy.md)。

[三端源码与测试](DEVELOPMENT.md) · [合并记录](Documentation/AppleIntegration.md)

[其他平台的实验版本](Documentation/OtherPlatforms.md)
