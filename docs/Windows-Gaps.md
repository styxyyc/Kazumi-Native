# Kazumi Windows 0.1.0 功能差距清单

> 此页保留 0.1.0 的原始统计。请查看 [0.8.0 的逐项状态与待验证内容](STATUS.md)。

与 [iOS / iPadOS 0.2.1](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/README.md) 和 [macOS 0.2.1](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/README.md) 对照，按用户能完成的操作合并为 **10 个模块，76 项差距**。其中 **39 项未实现，37 项部分实现**。可用 [离线筛选版](Windows-Gaps.html) 查找功能。

## 优先处理

1. **先保住现有媒体和观看进度**。把公开作品、本地作品、分集、可选来源和进度分开存。现有换源整组替换，移除整组时清除观看记录，当前本地条目匹配也会改成公开 ID。见 10–13、54–58、62。
2. **从目录选一集，再找到正确的来源**。完善多规则管理、解析、按集对照、自动匹配和失败换线。见 01–12、20–21。
3. **恢复桌面并行操作**。边播边浏览、从主窗唤回播放器，退出前处理未保存进度。见 19、66–68。

## 统计口径和实测

- “未实现”表示 Windows 缺少该项用户操作。“部分实现”表示已有可用步骤，尚缺清单中列出的行为。同一项在多个平台出现只计一次，相关子操作合并统计。总数只含差距，不能换算为总体完成百分比。
- 以用户仓库的源码和已发布功能为基准，不将官方 Flutter 版独有功能或未来计划计入。iPhone 和 iPad 共用 main 分支。Mac 以独立 macos 分支为准。下表链接固定至相应提交，Windows 链接指向本地源文件，冒号后为行号，表示最相关的现有实现位置。
- 使用与[移动端规则说明](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/RULE_ENGINE.md)一致的[固定索引](https://github.com/Predidit/KazumiRules/blob/c825b5b49d1628c4d56687f619da5ce740a17cae/index.json)，将 14 份公开配置依次传给 Windows 交付包 `Kazumi.Core.RuleClient` 构造函数。**1 份通过，13 份拒绝**。拒绝的 13 份均声明 `useWebview=true`，部分同时不符合版本、请求或章节模式限制。未安装规则、未访问视频站点，此结果只衡量导入校验。
- Windows 发布包的 Kazumi.Core.dll SHA-256 为 `8E2FA22ADB0F7388420A935B6D80E5A512D717119BE9AB79BA00EB491F83C940`。对照采用源码检查、现有验证记录和本次离线规则校验。未在 Apple 设备上重新运行应用。

| 模块 | 未实现 | 部分实现 | 差距合计 |
|---|---:|---:|---:|
| 规则与选源 | 6 | 5 | **11** |
| 番剧详情与选集 | 4 | 3 | **7** |
| 播放与续播 | 5 | 9 | **14** |
| 字幕与弹幕 | 4 | 3 | **7** |
| 首页、搜索与时间表 | 4 | 6 | **10** |
| 媒体库与导入 | 2 | 7 | **9** |
| 下载与存储 | 3 | 0 | **3** |
| 账号、备份与同步 | 4 | 0 | **4** |
| 桌面交互与外部播放 | 4 | 3 | **7** |
| 设置与维护 | 3 | 1 | **4** |
| **总计** | **39** | **37** | **76** |

## 逐项核对

优先级为建议顺序。P1 关系到正确播放、记录保留和连续使用，P2 补日常操作，P3 涉及专门服务、设备或增强体验。某些条目以 Mac 桌面交互为准，只列 Mac 入口。

### 规则与选源

| 编号 | 功能与优先级 | Windows 状态 | 缺口和现有边界 | Apple 入口 | Windows 核对位置 |
|---|---|---|---|---|---|
| 01 | **导入与管理多条规则** P1 | 部分实现 | 只接受一个本机 JSON，再导入会覆盖。缺批量导入、粘贴 JSON 或 kazumi://、多规则启停和排序。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Rules/RuleManager.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Rules/RuleManager.swift) | [Sources.cs:192](../src/Kazumi/Sources.cs) |
| 02 | **在线规则仓库** P1 | 未实现 | 缺默认与自定义 HTTPS 仓库、索引搜索、域名和版本预览、单条及批量安装更新、取消与失败项重试。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Rules/RuleCatalogPage.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Rules/RuleCatalogPage.swift) | [Sources.cs:192](../src/Kazumi/Sources.cs) |
| 03 | **规则编辑和版本恢复** P2 | 未实现 | 缺新建、表单与 JSON 互转、分享、回退上一版和改域名后暂停启用。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Rules/RuleManager.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Rules/RuleManager.swift) | [Sources.cs:192](../src/Kazumi/Sources.cs) |
| 04 | **规则调试** P2 | 未实现 | 缺离线样本、粘贴 HTML 或 JSON 预览命中结果，以及用户发起的在线搜索与分集测试。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Rules/RuleLab.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Rules/RuleLab.swift) | [RuleClient.cs:69](../src/Kazumi.Core/RuleClient.cs) |
| 05 | **规则格式与请求方式** P1 | 部分实现 | 只支持 API 10、搜索与章节都走 API、GET 查询、有限 JSONPath 和分隔字符串。缺旧版兼容、XPath 混合模式、POST、嵌套分集与变量模板。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Core/Sources/KazumiCore/Rules/RuleParsing.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Core/Sources/KazumiCore/Rules/RuleParsing.swift) | [RuleClient.cs:34](../src/Kazumi.Core/RuleClient.cs) |
| 06 | **网页播放页解析** P1 | 未实现 | 规则要求 WebView 时直接拒绝。缺隔离的网页会话、公开媒体地址提取、取消和超时处理。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Playback/PageResolver.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Playback/PageResolver.swift) | [RuleClient.cs:35](../src/Kazumi.Core/RuleClient.cs) |
| 07 | **跨站手动搜索** P1 | 部分实现 | 可在一条规则内手查、选作品与线路。缺同时搜多个启用来源、分批显示、继续查其余来源和单独重试。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Rules/SourcePicker.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Rules/SourcePicker.swift) | [Sources.cs:212](../src/Kazumi/Sources.cs) |
| 08 | **点播放自动找源** P1 | 未实现 | 没有绑定时弹出选择框。缺上次成功来源优先、最多三路错峰查询、标题与季集唯一性校验，以及不确定时交还手选。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Rules/PlaybackLookup.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Rules/PlaybackLookup.swift) | [Sources.cs:12](../src/Kazumi/Sources.cs) |
| 09 | **首次失败自动换源** P1 | 未实现 | 缺就绪前失败时接力尝试下个来源、丢弃过期结果、就绪后才记录成功来源。当前确认线路就写入媒体库。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Rules/PlaybackLookup.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Rules/PlaybackLookup.swift) | [Sources.cs:160](../src/Kazumi/Sources.cs) |
| 10 | **线路与剧集对应** P1 | 部分实现 | 能选线路，但按返回次序从 1 编号。缺倒序、预告、缺号和重复集识别，缺偏移确认与线路改序后按名称找回。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Core/Sources/KazumiCore/Rules/SourceLineup.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Core/Sources/KazumiCore/Rules/SourceLineup.swift) | [Sources.cs:244](../src/Kazumi/Sources.cs) |
| 11 | **单集绑定与来源并存** P1 | 部分实现 | 可按集号继承进度，但整组替换。缺同一作品同时保留本地文件、网址和规则线路，单独覆盖某集并记住选择。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Core/Sources/KazumiCore/Library/Library.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Core/Sources/KazumiCore/Library/Library.swift) | [Library.cs:29](../src/Kazumi.Core/Library.cs) |

### 番剧详情与选集

| 编号 | 功能与优先级 | Windows 状态 | 缺口和现有边界 | Apple 入口 | Windows 核对位置 |
|---|---|---|---|---|---|
| 12 | **未绑定来源时浏览分集** P1 | 未实现 | 只有作品总集数。缺公开正片目录、分集名称、日期、时长及资料失败时按总集数生成可选列表。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Browse/DetailView.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Browse/DetailView.swift) | [Browse.cs:271](../src/Kazumi/Browse.cs) |
| 13 | **续作双集号** P1 | 未实现 | 缺目录集号与本季序号并列，例如公开第 13 集对应本季第 1 集。选源与进度要能指向同一集。 | [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Rules/SourcePicker.swift) | [Browse.cs:271](../src/Kazumi/Browse.cs) |
| 14 | **长番选集布局** P2 | 部分实现 | 已有已绑定剧集按钮。缺列表和数字网格切换、长列表分页、正序与倒序。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Browse/EpisodeRows.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Browse/EpisodeRows.swift) | [Browse.cs:271](../src/Kazumi/Browse.cs) |
| 15 | **分集简介** P2 | 未实现 | 只有作品简介。缺单集简介、显隐、详情及翻译入口。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Browse/EpisodeRows.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Browse/EpisodeRows.swift) | [Browse.cs:295](../src/Kazumi/Browse.cs) |
| 16 | **分集剧照** P2 | 未实现 | 有海报、部分作品横幅及本地文件缩略图。缺 TMDB 自动匹配、手动指定剧集和季、起始集调整与分集剧照展示。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Settings/ArtworkSettings.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Settings/ArtworkSettings.swift) | [Home.cs:143](../src/Kazumi/Home.cs) |
| 17 | **作品扩展资料** P2 | 部分实现 | 已显示中日名、评分、年份和简介。缺制作公司、排名和评分人数、角色与配音、职员、关联作品跳转与原站入口。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Browse/DetailView.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Browse/DetailView.swift) | [Browse.cs:232](../src/Kazumi/Browse.cs) |
| 18 | **单集观看标记** P2 | 部分实现 | 会按播放进度自动标记完成。缺手动标为看过或未看、只对这次从头播放。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Browse/EpisodeRows.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Browse/EpisodeRows.swift) | [Library.cs:47](../src/Kazumi.Core/Library.cs) |

### 播放与续播

| 编号 | 功能与优先级 | Windows 状态 | 缺口和现有边界 | Apple 入口 | Windows 核对位置 |
|---|---|---|---|---|---|
| 19 | **播放时继续浏览** P1 | 部分实现 | 播放器虽是独立窗口，却用 ShowDialog 阻塞主窗。缺边播边浏览、从侧栏或菜单找回播放窗和单会话切换。 | [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/KazumiMac/KazumiMacApp.swift) | [Sources.cs:17](../src/Kazumi/Sources.cs) |
| 20 | **播放器内换线路或来源** P1 | 部分实现 | 目前要退出播放回详情换源。缺当前集内切线、失败页直接换源，以及保留位置和暂停意图。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Playback/PlaybackOptions.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Playback/PlaybackOptions.swift) | [PlayerWindow.xaml.cs:169](../src/Kazumi/PlayerWindow.xaml.cs) |
| 21 | **缓冲与失败恢复** P1 | 部分实现 | 有启动超时和重试。缺分阶段等待、继续等待、播放中缓冲提示，以及按原播放或暂停状态恢复。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Playback/PlaybackRecovery.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Playback/PlaybackRecovery.swift) | [PlayerWindow.xaml.cs:101](../src/Kazumi/PlayerWindow.xaml.cs) |
| 22 | **播放器选集面板** P2 | 部分实现 | 已有集号、标题和当前集高亮。缺长列表按集号、集名或文件名搜索，缺每集进度和缺集说明。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Playback/EpisodeSwitcher.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Playback/EpisodeSwitcher.swift) | [PlayerWindow.xaml.cs:343](../src/Kazumi/PlayerWindow.xaml.cs) |
| 23 | **续播目标选择** P2 | 部分实现 | 已有断点续看。完成后只取相邻下一集或原集，缺跳过已完成集、回查前面未看集的逻辑。此项不改变自动连播的缺集保护。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Core/Sources/KazumiCore/Library/Library.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Core/Sources/KazumiCore/Library/Library.swift) | [Library.cs:23](../src/Kazumi.Core/Library.cs) |
| 24 | **自动连播控制** P2 | 部分实现 | 已有相邻集连播和缺集停止。缺片尾倒计时、提前播放、仅取消本次连播。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Playback/PlaybackSession.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Playback/PlaybackSession.swift) | [PlayerWindow.xaml.cs:118](../src/Kazumi/PlayerWindow.xaml.cs) |
| 25 | **跳过片头片尾** P2 | 未实现 | 缺按作品设置、在当前画面标记起止、秒级微调、续播和从头播放的例外处理。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Playback/EpisodeTimingView.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Playback/EpisodeTimingView.swift) | [PlayerWindow.xaml.cs:136](../src/Kazumi/PlayerWindow.xaml.cs) |
| 26 | **前进后退与换集快捷操作** P2 | 部分实现 | 有固定正负 10 秒、下一集和选集。缺自选 5、10、15、30 秒、上一集按钮、前后集快捷键及快退快进按钮。 | [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/KazumiMac/MacPlayer.swift) | [PlayerWindow.xaml.cs:465](../src/Kazumi/PlayerWindow.xaml.cs) |
| 27 | **速度偏好** P2 | 部分实现 | 本次可选 0.5 至 2 倍速。缺启动时的默认倍速，移动版另有按住临时加速、松开恢复。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Settings/SettingsView.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Settings/SettingsView.swift) | [PlayerWindow.xaml.cs:355](../src/Kazumi/PlayerWindow.xaml.cs) |
| 28 | **拖动预览** P2 | 部分实现 | 拖动时能看到目标时间，缺本地视频对应帧和相对跳转量预览。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Playback/PlayerView.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Playback/SeekPreview.swift) | [PlayerWindow.xaml.cs:245](../src/Kazumi/PlayerWindow.xaml.cs) |
| 29 | **画幅与流画质** P2 | 未实现 | 缺适应或铺满切换、HLS 清晰度上限和当前画面分辨率。全屏只改变窗口。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Playback/PlaybackOptions.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Playback/PlaybackOptions.swift) | [PlayerWindow.xaml.cs:440](../src/Kazumi/PlayerWindow.xaml.cs) |
| 30 | **视频超分辨率** P3 | 未实现 | 缺针对兼容本地 SDR 内容的实时增强、能力判断和原画回退，需另选 Windows 实现。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Playback/ResolutionControl.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Playback/ResolutionControl.swift) | [PlayerWindow.xaml.cs:57](../src/Kazumi/PlayerWindow.xaml.cs) |
| 31 | **定时暂停和控制锁** P2 | 未实现 | 缺按分钟或本集结束暂停、锁定控制与解锁。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Playback/PlaybackOptions.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Playback/PlaybackOptions.swift) | [PlayerWindow.xaml.cs:303](../src/Kazumi/PlayerWindow.xaml.cs) |
| 32 | **画中画** P2 | 未实现 | 缺可在其他窗口上方观看并返回的迷你播放模式。Apple 端有入口，实际设备兼容性另验。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Playback/PlayerView.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/KazumiMac/MacPlayer.swift) | [PlayerWindow.xaml.cs:440](../src/Kazumi/PlayerWindow.xaml.cs) |

### 字幕与弹幕

| 编号 | 功能与优先级 | Windows 状态 | 缺口和现有边界 | Apple 入口 | Windows 核对位置 |
|---|---|---|---|---|---|
| 33 | **导入时多字幕选择** P2 | 部分实现 | 能自动匹配同名及语言后缀字幕，但只选一份。缺逐集核对多份候选与关闭同名字幕导入。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Library/FolderReview.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Library/FolderReview.swift) | [MediaImport.cs:81](../src/Kazumi.Core/MediaImport.cs) |
| 34 | **手动字幕与分集记忆** P2 | 部分实现 | 可临时载入本地字幕，自动匹配的路径会随集保存。缺从 HTTPS 读取、按集保留手选字幕、移除副本及恢复开关。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Playback/EpisodeText.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Playback/EpisodeText.swift) | [PlayerWindow.xaml.cs:386](../src/Kazumi/PlayerWindow.xaml.cs) |
| 35 | **字幕校准与显示** P2 | 未实现 | 缺字幕时间偏移、字号、底色和导入编码选择。解码库支持格式不代表已有可调界面。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Playback/PlaybackOptions.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Playback/PlaybackOptions.swift) | [PlayerWindow.xaml.cs:368](../src/Kazumi/PlayerWindow.xaml.cs) |
| 36 | **音轨与内嵌字幕偏好** P2 | 部分实现 | 已有手动切换。缺优先语言、原声、默认关闭和换集时自动应用偏好。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Playback/MediaPreferences.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Playback/MediaPreferences.swift) | [PlayerWindow.xaml.cs:368](../src/Kazumi/PlayerWindow.xaml.cs) |
| 37 | **本地弹幕** P2 | 未实现 | 缺 Bilibili XML、弹弹 JSON 文件或网址导入，缺随播放暂停、跳转、切集和按集保存的弹幕渲染。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Playback/PlaybackOptions.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Playback/PlaybackOptions.swift) | [PlayerWindow.xaml.cs:368](../src/Kazumi/PlayerWindow.xaml.cs) |
| 38 | **弹幕显示与过滤** P2 | 未实现 | 缺时间偏移、行数、速度、字号、透明度、固定弹幕开关和关键词屏蔽。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Playback/PlaybackOptions.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Playback/PlaybackOptions.swift) | [PlayerWindow.xaml.cs:368](../src/Kazumi/PlayerWindow.xaml.cs) |
| 39 | **在线弹幕** P3 | 未实现 | 缺弹弹play 服务设置、按作品检索、匹配剧集和本机保留。Apple 端也需要获批凭据。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Playback/DanmakuSearch.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Playback/DanmakuSearch.swift) | [Sources.cs:263](../src/Kazumi/Sources.cs) |

### 首页、搜索与时间表

| 编号 | 功能与优先级 | Windows 状态 | 缺口和现有边界 | Apple 入口 | Windows 核对位置 |
|---|---|---|---|---|---|
| 40 | **首页片架** P2 | 部分实现 | Apple 端有 11 类，Windows 有 6 类相近片架。缺追番新集、当季新番、根据喜爱推荐、我的喜爱、高分佳作。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Settings/HomeCustomization.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Settings/HomeCustomization.swift) | [Home.cs:27](../src/Kazumi/Home.cs) |
| 41 | **首页个性化** P2 | 未实现 | 缺按需隐藏、拖动排序和恢复默认布局。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Settings/HomeCustomization.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Settings/HomeCustomization.swift) | [Home.cs:27](../src/Kazumi/Home.cs) |
| 42 | **精选轮播与换批** P2 | 部分实现 | 只能手动翻页。缺每 8 秒自动轮播、暂停记忆、多榜单交错去重、主动换一批和跨日或回前台换批。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Browse/Showcase.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Browse/Showcase.swift) | [Home.cs:63](../src/Kazumi/Home.cs) |
| 43 | **继续观看卡片** P2 | 部分实现 | 整张卡都直接播放。缺卡面进详情、播放图标单独续播、剩余时间和单条历史操作。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Browse/HomeView.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Browse/HomeView.swift) | [Home.cs:228](../src/Kazumi/Home.cs) |
| 44 | **在线与本机检索** P2 | 部分实现 | 已有两种范围的文字搜索。缺类型、年份、排序、按片单检索和在线分页，当前单次在线结果上限 20 条。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Browse/SearchView.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Browse/SearchView.swift) | [Catalog.cs:53](../src/Kazumi.Core/Catalog.cs) |
| 45 | **最近搜索** P2 | 未实现 | 缺可复用的在线搜索记录、逐条删除和清空。结果文件缓存与搜索历史用途不同。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Browse/SearchView.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Browse/SearchView.swift) | [Browse.cs:122](../src/Kazumi/Browse.cs) |
| 46 | **以图搜番** P3 | 未实现 | 缺本机 文字识别（OCR）、确认并编辑识别文字，以及另行确认后用 trace.moe 识别截图。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Browse/ScreenshotSearch.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Browse/ScreenshotSearch.swift) | [Browse.cs:122](../src/Kazumi/Browse.cs) |
| 47 | **季度和追番日历** P2 | 部分实现 | 当前只有本周七天。缺季度切换、只看追番、季度获取失败改按月或日历展示。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Browse/ScheduleView.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Browse/ScheduleView.swift) | [Browse.cs:94](../src/Kazumi/Browse.cs) |
| 48 | **放送提醒** P2 | 未实现 | 缺按作品设置、编辑和移除每周本地通知。Apple 端的提醒也不代表片源已更新。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Settings/ReminderViews.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Settings/ReminderViews.swift) | [Browse.cs:94](../src/Kazumi/Browse.cs) |
| 49 | **栏目刷新与离线提示** P2 | 部分实现 | 有缓存、超时回退和 F5。缺按栏目失败提示与重试、强制重新请求、跨日历日失效、断网显示上次内容的标识。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Services/Discovery.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Services/Discovery.swift) | [MainWindow.xaml.cs:211](../src/Kazumi/MainWindow.xaml.cs) |

### 媒体库与导入

| 编号 | 功能与优先级 | Windows 状态 | 缺口和现有边界 | Apple 入口 | Windows 核对位置 |
|---|---|---|---|---|---|
| 50 | **追番状态** P1 | 部分实现 | 当前只存是否追番。缺想看、在看、看完、搁置、抛弃五态，按状态筛选及首次观看后自动转在看。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Core/Sources/KazumiCore/Library/Library.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Core/Sources/KazumiCore/Library/Library.swift) | [Library.cs:18](../src/Kazumi.Core/Library.cs) |
| 51 | **独立喜爱与自建片单** P1 | 未实现 | 追番和心形按钮共用一个状态。缺独立喜爱、创建或删除片单、作品加入或移出多个片单。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Library/LibraryView.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Library/LibraryView.swift) | [Browse.cs:307](../src/Kazumi/Browse.cs) |
| 52 | **媒体库排序与表格** P2 | 部分实现 | 有海报和分类标签。缺按名称和更新顺序排序、可切换表格、列排序、就地筛选及选中行操作。 | [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/KazumiMac/MacCollectionView.swift) | [Browse.cs:24](../src/Kazumi/Browse.cs) |
| 53 | **按作品清理历史** P2 | 部分实现 | 有全部清空。缺只删除一部作品的观看记录，同时保留它的播放来源。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Library/LibraryView.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Library/LibraryView.swift) | [Browse.cs:42](../src/Kazumi/Browse.cs) |
| 54 | **整季导入核对** P1 | 部分实现 | 预览后整批导入，重复号会自动补位。缺逐个排除预告、指定起始集、连续或保留编号切换、跨季或重号时阻止错误提交。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Library/FolderReview.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Library/FolderReview.swift) | [Sources.cs:109](../src/Kazumi/Sources.cs) |
| 55 | **追加与补集** P1 | 未实现 | 缺把新集追加到同一部作品、补齐缺集、一键跳过已有项。现有换源会重建整组。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Library/FolderReview.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Library/FolderReview.swift) | [Library.cs:29](../src/Kazumi.Core/Library.cs) |
| 56 | **本地作品整理与资料匹配** P1 | 部分实现 | 已有手动匹配。匹配会把本地 ID 改成公开 ID，缺独立保留个人条目、改名、调整对应集、重配及解除匹配后还原。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Library/PersonalMediaEditor.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Library/PersonalMediaEditor.swift) | [Library.cs:79](../src/Kazumi.Core/Library.cs) |
| 57 | **移除来源时保留记录** P1 | 部分实现 | 当前移除整组来源会清除观看记录。缺按集分别移除文件或网址并保留进度、收藏及其他来源。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Library/LibraryView.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Library/LibraryView.swift) | [Browse.cs:301](../src/Kazumi/Browse.cs) |
| 58 | **导入验证与失败恢复** P2 | 部分实现 | 有扫描、预览和取消。缺逐文件验证播放能力，缺在入库失败时撤销本次变更、保留原库的处理。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Library/MovieImport.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Library/MovieImport.swift) | [Sources.cs:109](../src/Kazumi/Sources.cs) |

### 下载与存储

| 编号 | 功能与优先级 | Windows 状态 | 缺口和现有边界 | Apple 入口 | Windows 核对位置 |
|---|---|---|---|---|---|
| 59 | **离线下载与回放** P2 | 未实现 | 本机文件和网络播放都有入口，缺将授权的 MP4 或点播 HLS 保存到本机、验证离线可播再入库。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Services/DownloadCenter.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Services/DownloadCenter.swift) | [Sources.cs:170](../src/Kazumi/Sources.cs) |
| 60 | **选集下载队列** P2 | 未实现 | 缺单集、跨页多选和整批下载，后台传输、暂停继续、取消、失败后重选来源及重启恢复任务。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Library/DownloadSelection.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Library/DownloadSelection.swift) | [Browse.cs:271](../src/Kazumi/Browse.cs) |
| 61 | **视频空间管理** P2 | 未实现 | 缺统计应用管理的视频占用、按作品和分集批量选择、只选已看完及预计释放空间。Windows 现有引用不能当作可删副本。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Library/StorageManager.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Library/StorageManager.swift) | [Browse.cs:301](../src/Kazumi/Browse.cs) |

### 账号、备份与同步

| 编号 | 功能与优先级 | Windows 状态 | 缺口和现有边界 | Apple 入口 | Windows 核对位置 |
|---|---|---|---|---|---|
| 62 | **跨端文件备份与合并** P1 | 未实现 | 只有本机 JSON 和上一版 .bak。缺兼容 Apple 端的版本化导出、导入校验和按集时间合并。导出要排除凭据、网址、来源绑定、媒体和搜索历史。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Settings/SettingsView.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Settings/SettingsView.swift) | [Library.cs:98](../src/Kazumi.Core/Library.cs) |
| 63 | **WebDAV 手动同步** P1 | 未实现 | 缺连接、差异预览、冲突选择、仅合并到本机或确认写回、ETag 并发保护。Apple 端只同步公开条目。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Settings/WebDAVSettings.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Settings/WebDAVSettings.swift) | [Library.cs:98](../src/Kazumi.Core/Library.cs) |
| 64 | **Bangumi 账号与导入** P2 | 未实现 | 只能查公开目录。缺个人令牌连接、安全保存与断开、导入在线追番及逐条处理冲突。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Settings/AccountSettings.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Settings/AccountSettings.swift) | [Catalog.cs:10](../src/Kazumi.Core/Catalog.cs) |
| 65 | **线上收藏与评分** P2 | 未实现 | 缺在详情读取和提交 Bangumi 状态、评分、私密选项，以及是否同步修改本地状态。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Settings/AccountSettings.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Settings/AccountSettings.swift) | [Browse.cs:307](../src/Kazumi/Browse.cs) |

### 桌面交互与外部播放

| 编号 | 功能与优先级 | Windows 状态 | 缺口和现有边界 | Apple 入口 | Windows 核对位置 |
|---|---|---|---|---|---|
| 66 | **桌面导航与窗口** P2 | 部分实现 | 侧栏可折叠。缺拖动调整宽度、喜爱和片单快捷入口、独立设置窗口与分区导航。 | [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/KazumiMac/MacLibraryWindow.swift) | [MainWindow.xaml.cs:100](../src/Kazumi/MainWindow.xaml.cs) |
| 67 | **桌面菜单和快捷键** P2 | 部分实现 | 已有常用快捷键和片架翻页按钮。缺作品右键菜单、触控板横滑、悬停操作、文件夹、网址、历史等专用命令。 | [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/KazumiMac/KazumiMacApp.swift) | [MainWindow.xaml.cs:248](../src/Kazumi/MainWindow.xaml.cs) |
| 68 | **退出时进度写入失败处理** P1 | 部分实现 | 播放时每 5 秒和关闭时保存。写入失败只有临时提示，缺像 Mac 那样在退出前允许取消退出、保留会话。 | [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/KazumiMac/MacWorkspace.swift) | [MainWindow.xaml.cs:293](../src/Kazumi/MainWindow.xaml.cs) |
| 69 | **系统媒体控制** P3 | 未实现 | 缺系统媒体键、播放进度与曲目信息接入，以及控制是否向系统展示片名和封面的隐私选项。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Playback/SystemPlayback.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Playback/SystemPlayback.swift) | [PlayerWindow.xaml.cs:465](../src/Kazumi/PlayerWindow.xaml.cs) |
| 70 | **外部播放器交接** P3 | 未实现 | 缺把视频、当前位置和经确认的可选字幕交给外部播放器、回调更新进度和失败时回退。Apple 端对接 Infuse。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Playback/PlaybackOptions.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Playback/PlaybackOptions.swift) | [Sources.cs:12](../src/Kazumi/Sources.cs) |
| 71 | **局域网投屏** P3 | 未实现 | 缺手动添加 DLNA 接收器、传送授权链接、遥控播放与断开后恢复本机。Apple 端也未提供自动发现。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Playback/RendererViews.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Playback/RendererViews.swift) | [PlayerWindow.xaml.cs:303](../src/Kazumi/PlayerWindow.xaml.cs) |
| 72 | **同步观看** P3 | 未实现 | 缺加入 Syncplay 房间、共享房间信息、同步暂停和跳转、离开后恢复。Apple 端限受信 TLS、免密码服务器。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Playback/WatchRoomView.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Playback/WatchRoomView.swift) | [PlayerWindow.xaml.cs:303](../src/Kazumi/PlayerWindow.xaml.cs) |

### 设置与维护

| 编号 | 功能与优先级 | Windows 状态 | 缺口和现有边界 | Apple 入口 | Windows 核对位置 |
|---|---|---|---|---|---|
| 73 | **外观设置** P2 | 未实现 | 固定深色和琥珀强调色。缺跟随系统、浅色和自选强调色。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Settings/SettingsView.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Settings/SettingsView.swift) | [Design.cs:10](../src/Kazumi/Design.cs) |
| 74 | **公开请求代理和图片加速** P2 | 未实现 | 缺目录与规则请求的 HTTP CONNECT、HTTPS CONNECT、SOCKS5 配置及测试，缺公开图片直连、自动或优先加速选项。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Settings/CatalogNetwork.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Settings/CatalogNetwork.swift) | [Catalog.cs:12](../src/Kazumi.Core/Catalog.cs) |
| 75 | **缓存管理界面** P2 | 未实现 | 已有图片与资料自动缓存。缺按类型查看占用、确认清理、重置临时会话和释放空间反馈。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Settings/SettingsView.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Settings/SettingsView.swift) | [ArtworkCache.cs:11](../src/Kazumi/ArtworkCache.cs) |
| 76 | **播放诊断** P2 | 部分实现 | 有手动试播片。缺自动检测网页媒体地址、H.264 解码、跳转到 10 秒，并逐项显示结果和重新检测。 | [移动](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Playback/PlaybackDiagnostics.swift) · [Mac](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/Kazumi/Playback/PlaybackDiagnostics.swift) | [Sources.cs:263](../src/Kazumi/Sources.cs) |

## 单独说明，不计入 76 项

- **平台适配**。iPhone 旋转和触控手势、iPad 顶部标签与侧栏切换、移动端四套应用图标、系统快捷指令、后台音频策略及 AirPlay 没有直接照搬。Windows 的系统媒体控制、迷你窗、DLNA 和外部交接已按用途列入，不再重复计数。
- **实现差异**。Windows 通过 LibVLC 直接读原文件，Apple 端保存媒体副本，对部分 MKV 进行重封装。只凭处理方式不同不能说 Windows 不支持 MKV。两端在视频文件移动、丢失后的使用体验也不同。
- **已有功能**。Windows 已有本地视频和目录导入、试播、基础选集、断点续播、同名字幕、手动切轨、缺集停止、双范围文字搜索、周历、公开条目、缓存与手动选择直链。以上没有被整体判为缺失。
- **验证边界**。Windows 有声输出、实际网络播放与站点兼容性仍需验证，详见[本机验证记录](VERIFICATION.md)。Apple 的账号、弹幕授权、公网同看、实际接收设备、画中画和生产 WebDAV 也各有测试条件，详见[移动端已知范围](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/KNOWN_ISSUES.md)和[Mac 验证记录](https://github.com/styxyyc/Kazumi-Native/blob/a03db27f3fa49682f665f419bbcf7dce498567f6/TEST_REPORT.md)。
