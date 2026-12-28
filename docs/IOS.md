# HarmonyOS 与 iOS、iPadOS 0.2.2 的差异

**0.1.4 更新**　[手机首页](screenshots/Phone-Home-014.jpg)与[平板首页](screenshots/Pad-Home-014.jpg)保留横排片架，增加正在追番和三个可连续加载的海报栏目。卡顿时最多同时检查两个候选，先检查媒体头，仍未实现 iOS 的多路完整试播和带宽比较。

**0.1.3 更新**　当前 14 条规则通过离线搜索、分集和地址生成测试。播放页交给临时 ArkWeb 处理，播放仍用 AVPlayer。见[验证范围](TEST_REPORT.md)。

## 播放器方案对照

| 方案 | 对当前使用体验的影响 | 本版决定 |
| --- | --- | --- |
| ArkUI Video 默认控制条 | 可直接提供基本播控和全屏。内置全屏只展示默认控制器，保留选集、换源和标题需要另做全屏。 | 不替换现有控制条 |
| ArkUI 自定义控制条 + XComponent + AVPlayer | 已接入选集、倍速、手势、逐集进度和卡顿切换，可在横竖屏保持同一套入口。 | 继续使用 |
| FFmpeg 或 mpv | 属于解码与播放方案。无法解决搜索、分集解析和播放页缺少媒体地址的问题。需要另测硬件解码、功耗、包体与格式覆盖。 | 暂不打包第二套内核 |

依据为本机 API 26 接口、当前源码和[华为 Video 组件说明](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/ts-media-components-video/)。本次没有进行真机画质、耗电与解码性能对比。

**0.1.2 更新**　支持部分 API 9 和 10 规则、MacCMS JSON 接口和卡顿换源。进度停住 5 秒开始查找，备用地址解析成功后重新加载并恢复进度。iOS 的并行首帧试播、带宽比较和短时间内多次缓冲累计检测尚未移植。

**0.1.1 更新**　播放器新增按集号或集名选集。下一集未配源时可自动匹配，片名未命中会查原名，首次自动起播失败最多再试两个其他来源。搜索新增 Bangumi 作品链接与编号。仍缺少多路测速和播放中卡顿自动切换。

以下截图和表格保留 0.1.0 的对照基线。

[返回首页](../README.md) · [配置视频源](SOURCES.md) · [验收记录](TEST_REPORT.md)

**最容易遇到的差别是搜到作品后能否直接播放。** 两端都有在线片目、详情、追番、喜爱、逐集进度和首页续看。鸿蒙可选的规则少，选不到唯一线路或播放卡顿时，需要手动选源。播放中要跳到不相邻的集数，也要先回详情。

对照依据包括两端源码、iOS [使用说明](https://github.com/styxyyc/Kazumi-Native/blob/23f317de65828b7ae7922dd7d03d8de41d276b0e/使用说明.md)和[界面规范](https://github.com/styxyyc/Kazumi-Native/blob/23f317de65828b7ae7922dd7d03d8de41d276b0e/DESIGN_SYSTEM.md)。下方左图来自 iOS 项目，右图来自鸿蒙 SDK Previewer 的调试副本，使用片目快照和模拟播放状态。点击可看原图。两端截图的内容、尺寸与系统栏不同，只用于比较布局和操作位置。

## 界面和交互

| iOS 首页 | 鸿蒙首页 | iOS 详情 | 鸿蒙详情 |
| --- | --- | --- | --- |
| [<img src="https://raw.githubusercontent.com/styxyyc/Kazumi-Native/23f317de65828b7ae7922dd7d03d8de41d276b0e/Documentation/Screenshots/Phone-Home.jpg" alt="iOS 首页" width="180">](https://github.com/styxyyc/Kazumi-Native/blob/23f317de65828b7ae7922dd7d03d8de41d276b0e/Documentation/Screenshots/Phone-Home.jpg) | [<img src="screenshots/Phone-Home.jpg" alt="鸿蒙首页" width="180">](screenshots/Phone-Home.jpg) | [<img src="https://raw.githubusercontent.com/styxyyc/Kazumi-Native/23f317de65828b7ae7922dd7d03d8de41d276b0e/Documentation/Screenshots/Phone-Detail.jpg" alt="iOS 详情" width="180">](https://github.com/styxyyc/Kazumi-Native/blob/23f317de65828b7ae7922dd7d03d8de41d276b0e/Documentation/Screenshots/Phone-Detail.jpg) | [<img src="screenshots/Phone-Detail.jpg" alt="鸿蒙详情" width="180">](screenshots/Phone-Detail.jpg) |

- **首页**沿用大标题、带渐变的推荐图、白色播放键、横排海报和悬浮四栏导航。有进度时，[继续观看](screenshots/Phone-Resume.jpg)排在推荐前。鸿蒙的添加和设置与标题同排，导航底色更实，透出的海报更少。鸿蒙切换标签会离开详情，返回搜索仍能看到上次结果。
- **详情**保留返回、喜爱、播放、追番和选源。两端都能切换列表与网格、倒序和每 24 集分段。iOS 从菜单选区间，鸿蒙直接把区间排成可点的按钮。鸿蒙右上角只有爱心，缺少「更多」菜单，分集行没有常驻时长和隐藏分集简介的开关。[深色详情](screenshots/Phone-Detail-Dark.jpg)随系统切换。
- **平板**的[鸿蒙横屏详情](screenshots/Pad-Detail.jpg)与 [iPad 收起侧栏时的布局](https://github.com/styxyyc/Kazumi-Native/blob/23f317de65828b7ae7922dd7d03d8de41d276b0e/Documentation/Screenshots/Pad-Detail.jpg)接近。可用宽度达到 720 vp 时，鸿蒙把导航移至顶部中央，列表变成双列。没有 iPad 可展开的媒体库侧栏，也没有每个标签各自的页面栈。

| iOS 播放器 | 鸿蒙播放器 |
| --- | --- |
| [<img src="https://raw.githubusercontent.com/styxyyc/Kazumi-Native/23f317de65828b7ae7922dd7d03d8de41d276b0e/Documentation/Screenshots/Phone-Playback.jpg" alt="iOS 播放控制栏" width="360">](https://github.com/styxyyc/Kazumi-Native/blob/23f317de65828b7ae7922dd7d03d8de41d276b0e/Documentation/Screenshots/Phone-Playback.jpg) | [<img src="screenshots/Phone-Player.jpg" alt="鸿蒙播放控制栏" width="360">](screenshots/Phone-Player.jpg) |

两端都把倍速放在左下，播放与快进、后退放在中央。iOS 把时间放在进度条两端，右上有投屏、选集和更多选项。鸿蒙用深色半透明控制条，时间排到进度条下方，右侧显示总时长，中央加了上一集和下一集，右上只放「换源」。全屏时按系统返回会先退出全屏。

## 已有功能的操作和默认值

| 操作 | iOS / iPadOS 0.2.2 | HarmonyOS 0.1.0 |
| --- | --- | --- |
| 添加和维护规则 | 可改仓库、批量安装或更新、编辑、测试、排序和回退。支持部分 XPath、JSONPath 规则及 GET、POST 请求。 | 仓库固定为 KazumiRules，手动读取后逐条安装，也可导入单条 JSON。支持本地索引及部分无需网页解析的 API 10 规则，限同站 HTTPS GET、JSON 分集和媒体直链。导入后默认停用，需手动启用。 |
| 自动匹配 | 默认开启。自动模式最多同时试播三条线路，参考首帧耗时与带宽。持续卡顿时尝试按原进度换源。 | 默认开启。先用已有绑定，未绑定时优先尝试近期成功的规则，再按顺序查找。只接受片名和集号明确的结果，出画后保存自动绑定。没有多路试播和卡顿自动换源。 |
| 手动选源 | 可搜全部或指定来源，查看线路与分集。 | 逐个来源搜索。可只绑定本集，也可按集号差把同一线路映射到多集。跳过缺号和重号，每集保留一个来源。可以单独换源并保留进度。 |
| 选集与连播 | 播放中可打开选集面板，8 集起能搜集号、集名或文件名。默认连播，片尾前最多 8 秒提示。 | 播放器可手动切上一集或下一集。默认连播，须有已配源的相邻下一集，使用规则时该规则还须启用。本集播完才倒数 5 秒，可取消。 |
| 倍速与续播 | 默认 1×，0.5× 到 3× 共九档，可设置默认速度和关闭续播。 | 默认 1×，可选 0.75、1、1.25、1.5、1.75 和 2×。切集沿用本次速度，退出播放器后不保存默认倍速。按集续播，没有全局关闭开关。 |
| 触控 | 单击显隐，双击两侧默认跳 10 秒，可改为 5、15 或 30 秒。可关闭横滑和长按，本地视频横滑有预览帧。 | 单击显隐，双击中央暂停或继续，左右固定跳 10 秒。支持拖进度条、横滑定位和长按临时 2×，松开恢复。没有预览帧与手势开关。 |
| 本地文件 | 可导入单个文件或整季文件夹，整理编号、匹配同名字幕、保留应用副本。部分 MKV 可在本机转封装。 | 一次选一个文件或填一个 HTTPS 直链。尝试保留原文件的访问授权，不复制视频，授权失效时需重选。允许选择 MKV，实际能否播放取决于系统解码。 |
| 首页 | 11 类栏目，可隐藏、排序、还原或换一批推荐。 | 按数据显示续看、精选、今日放送、热门动画、高分佳作五类，顺序固定。缺少追番新集、正在追番、当季新番、根据喜爱推荐、本地视频和我的喜爱栏目。 |
| 搜索和时间表 | 有类型、年份与排序筛选，以图搜番支持本机文字识别和可选的在线画面识别。本机还能查文件和片单。可选季度、只看追番、设放送提醒。 | 在线和本机按片名或原名查找，保留最近 10 个搜索词，可整体清空。时间表按星期浏览。 |
| 媒体库 | 在看、想看、看完、搁置、抛弃五种状态，另有喜爱、片单、排序和观看历史。 | 追番和喜爱分别开关。分为追番、喜爱、已配源、历史四栏。可按作品清除进度，移除来源时保留进度。 |
| 外观与设置 | 可切换显示模式、强调色和图标，按播放、服务、数据等分组设置。 | 采用 ArkUI 系统符号和模糊效果，固定青蓝强调色，随系统明暗变化。[设置](screenshots/Phone-Settings.jpg)有自动匹配和自动连播两个全局开关，另有每条规则的启用开关。 |

**规则覆盖范围。** 对同一个 [KazumiRules 索引版本](https://github.com/Predidit/KazumiRules/tree/c825b5b49d1628c4d56687f619da5ce740a17cae)，iOS 的[离线样本](https://github.com/styxyyc/Kazumi-Native/blob/23f317de65828b7ae7922dd7d03d8de41d276b0e/Core/Tests/KazumiCoreTests/ActiveRuleTests.swift)覆盖 14 条活跃规则，鸿蒙的[导入检查](TEST_REPORT.md)中只有 1 条符合格式。两项检查都没有测出站点实际播放成功率。

## 鸿蒙版尚未提供的功能

| 场景 | iOS / iPadOS 已有，鸿蒙 0.1.0 缺少 |
| --- | --- |
| 看剧 | 片头片尾标记与跳过、切换多音轨与内嵌字幕、外挂字幕、字幕偏移、本地及在线弹幕、HLS 清晰度上限、画面比例、锁定控制、定时暂停、播放诊断。 |
| 多任务与大屏 | 后台音频、锁屏播放信息及控制、画中画、播放器键盘快捷键、DLNA 投屏、Syncplay 一起看。鸿蒙切后台或收到音频打断时暂停，回前台后手动继续。 |
| 离线与整理 | 选集下载、下载队列、批量清理视频副本、整季导入、自建片单、内置静音测试片。 |
| 作品资料 | 角色与配音、制作人员、关联作品、TMDB 分集剧照、Bangumi 收藏与评分。两端均可直接查看公开作品的基础资料与评分。 |
| 账号与数据 | Bangumi 账号接入、WebDAV 同步、媒体库 JSON 备份与合并、应用内代理和缓存管理。鸿蒙的规则 JSON 只配置来源，无法迁移收藏与进度。 |
| 平台功能 | AirPlay、在 Infuse 中播放、系统快捷指令和特定硬件上的画质增强。可用性取决于平台和已安装的应用。 |

iOS 的在线弹幕、账号同步和剧照等服务需另行配置。以上按功能入口对照，具体媒体能否使用还取决于来源和格式。

## 验证边界

鸿蒙版已通过 43 项主机测试和未签名 HAP 验包。主机测试覆盖了分集映射、跨进程恢复进度和模拟媒体事件。**真机安装、系统播放器实际出画与声音、网络切换、文件权限持久性、旋转和前后台恢复均待验证。** [验收记录](TEST_REPORT.md)列出了每项证据和限制。

## 源码核对入口

| 核对内容 | iOS / iPadOS | HarmonyOS |
| --- | --- | --- |
| 首页和导航 | [栏目](https://github.com/styxyyc/Kazumi-Native/blob/23f317de65828b7ae7922dd7d03d8de41d276b0e/Kazumi/Settings/HomeCustomization.swift) · [导航](https://github.com/styxyyc/Kazumi-Native/blob/23f317de65828b7ae7922dd7d03d8de41d276b0e/Kazumi/App/KazumiApp.swift) | [首页](../entry/src/main/ets/ui/Home.ets) · [页面与导航](../entry/src/main/ets/pages/Index.ets) |
| 片目与媒体库 | [搜索](https://github.com/styxyyc/Kazumi-Native/blob/23f317de65828b7ae7922dd7d03d8de41d276b0e/Kazumi/Browse/SearchView.swift) · [详情](https://github.com/styxyyc/Kazumi-Native/blob/23f317de65828b7ae7922dd7d03d8de41d276b0e/Kazumi/Browse/DetailView.swift) · [追番状态](https://github.com/styxyyc/Kazumi-Native/blob/23f317de65828b7ae7922dd7d03d8de41d276b0e/Core/Sources/KazumiCore/Library/Library.swift) | [媒体库与搜索](../entry/src/main/ets/ui/Browse.ets) · [详情](../entry/src/main/ets/ui/Detail.ets) · [本机记录](../entry/src/main/ets/core/Model.ets) |
| 规则和选线 | [规则引擎](https://github.com/styxyyc/Kazumi-Native/blob/23f317de65828b7ae7922dd7d03d8de41d276b0e/RULE_ENGINE.md) · [自动匹配](https://github.com/styxyyc/Kazumi-Native/blob/23f317de65828b7ae7922dd7d03d8de41d276b0e/Kazumi/Rules/RuleManager.swift) · [卡顿恢复](https://github.com/styxyyc/Kazumi-Native/blob/23f317de65828b7ae7922dd7d03d8de41d276b0e/Kazumi/Playback/PlaybackRecovery.swift) | [规则解析](../entry/src/main/ets/core/Sources.ets) · [自动匹配](../entry/src/main/ets/core/Match.ets) · [手动选源](../entry/src/main/ets/ui/SourcePicker.ets) |
| 设置与播放 | [设置](https://github.com/styxyyc/Kazumi-Native/blob/23f317de65828b7ae7922dd7d03d8de41d276b0e/Kazumi/Settings/SettingsView.swift) · [倍速](https://github.com/styxyyc/Kazumi-Native/blob/23f317de65828b7ae7922dd7d03d8de41d276b0e/Kazumi/Playback/MediaPreferences.swift) · [选集](https://github.com/styxyyc/Kazumi-Native/blob/23f317de65828b7ae7922dd7d03d8de41d276b0e/Kazumi/Playback/EpisodeSwitcher.swift) | [设置](../entry/src/main/ets/ui/Rules.ets) · [播放控制](../entry/src/main/ets/ui/Player.ets) · [播放器](../entry/src/main/ets/platform/Playback.ets) |

## 参考版本

下表固定开发开始时检查过的版本，其他平台分支可以独立更新。

| 平台 | 参考提交 | 主要用途 |
| --- | --- | --- |
| iOS / iPadOS | [`23f317de6582`](https://github.com/styxyyc/Kazumi-Native/tree/23f317de65828b7ae7922dd7d03d8de41d276b0e) | 视觉、触控顺序、配置语义和原生播放流程 |
| macOS | [`89caa901c2b8`](https://github.com/styxyyc/Kazumi-Native/tree/89caa901c2b876e3f76fd20ceb3d924209bebebe) | 宽屏阅读与分集流程 |
| Windows | [`7633653d2355`](https://github.com/styxyyc/Kazumi-Native/tree/7633653d235522a36d50de9b00715af31bb9a9ee) | 选源、分集映射、进度边界和项目图标 |
| Android | [`729e6fa672f6`](https://github.com/styxyyc/Kazumi-Native/tree/729e6fa672f6297ec3d9b6776b0e28852944c052) | 本地 JSON 索引结构与导入边界 |
