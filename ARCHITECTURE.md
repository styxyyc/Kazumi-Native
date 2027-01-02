# 工程架构

本地 Xcode 工程包含两组目标。移动端使用 Kazumi、KazumiTests 和 KazumiUITests。Mac 使用 KazumiMac、KazumiMacTests 和 KazumiMacUITests。两个应用复用 Kazumi 下适用的文件，Mac 专属 AppKit 窗口、键盘和菜单放在 KazumiMac。两端复用 KazumiTests 中适用的宿主测试。详见[共享核心决策](Documentation/AppleIntegration.md)。Xcode 使用文件系统同步目录。共享模块位于 Core，SwiftPM 将其编译为 KazumiCore 及 CXPath 两个目标。只链接系统 SDK 与 SDK 自带的 libxml2。

## 数据流

1. SwiftUI 的 AppShell 持有独立的导航栈，AppModel 在 MainActor 上管理选项卡、模态页面、播放请求和本地媒体库。选源弹层关闭以后再打开全屏播放器。
2. Discovery 更新可缓存的公开目录。Bangumi 与自定义站点使用独立的网络会话。搜索输入经过去抖、取消和查询匹配校验。Artwork 在显示前缩小海报，按内存和磁盘缓存策略复用。
3. 视频源与番剧元数据分开。PlayRequest 指定作品、集号和可选的分集信息。Playlist 将实际媒体映射到分集，并维护线路和集号偏移。SourcePicker 展示命中结果、线路与分集，WebKit 只负责从需要网页的来源中提取媒体 URL。详见 [规则设计](RULE_ENGINE.md)。
4. PlaybackSession 持有 AppleEngine、媒体控制、画中画、定时器、字幕与弹幕。更换视频时取消上一轮取址任务，并按播放代次忽略过期的观察回调。AVPlayerLayer 输出画面，SwiftUI 控件通过 PlaybackSession 发出播放命令。
5. LibraryDisk 作为独立 actor 串行写入按版本编码的 JSON，拒绝次序过旧的写入。播放进度以作品和集号为键。备份按单集时间合并，排除站点绑定、地址、文件、搜索记录。手动导入的媒体只在应用沙盒保留副本。

## 字幕排版

[SubtitleTrack](Core/Sources/KazumiCore/Playback/TimedText.swift) 按当前时间从区间索引取出可见对白。外挂 ASS / SSA 只把文本、静态位置和边距交给 [ScriptCaptions](Core/Sources/KazumiCore/Playback/ScriptCaptions.swift)。[PlayerOverlay](Kazumi/Playback/PlayerOverlay.swift) 分开计算完整视频、画面可见部分和控制栏安全区。

[原生渲染](Kazumi/Playback/ScriptCaptionRenderer.swift)用 [Core Text 断行](https://developer.apple.com/documentation/coretext/cttypesettersuggestlinebreak(_:_:_:))测量系统字体，先固定有坐标的标牌，再把自动定位的对白移至最近的空位。无法容纳时仅对自动排版的对白尝试最多三档缩放，固定标牌保留原位置与大小。SwiftUI 仅在可见内容、样式或几何发生变化时更新等值画布，画布允许异步绘制。画布沿用外挂字幕的辅助功能标识并提供纯文字。

## 存储与排错

- 应用支持目录 Kazumi 下的 library-v1.json、sources-v1.json 分别存储媒体库和用户安装的规则，Media 子目录从系统备份排除。缓存目录中的 catalog-v1.json 为可丢弃的公开目录。
- 模拟器 Debug 的 `-UITesting` 启动参数使用独立的 KazumiUITests 目录。诊断用原创视频单独标记，默认不会写入观看历史。
- Core/Tests 验证不依赖系统 UI 的业务逻辑。KazumiUITests 负责真实界面、播放操作与截图。额外的联网测试和规则样本测试由环境变量明确开启。

## 路由与网络恢复

- [网络诊断](Kazumi/Settings/NetworkDiagnosticsView.swift) 只按用户点选触发。[公开探测](Core/Sources/KazumiCore/Diagnostics/PublicNetworkProbes.swift) 复用生效的路由、熔断、限流、校验和解码，网络请求使用无 Cookie 的临时会话。目录与图片的单独联网开关不影响规则仓库。缓存结果与实网校验独立呈现。切网和变更权限后丢弃旧结果。
- [播放阶段记录](Kazumi/Playback/PlaybackObservations.swift) 只保留最近一次尝试的分类和计时，不持有播放器、剧集或地址。[诊断报告](Core/Sources/KazumiCore/Network/NetworkDiagnostic.swift) 只接收枚举、数值和经格式校验的版本号，未观测到的代理和实际声音保持未知。真机见[三端联合验收](Documentation/NetworkAcceptance.md)。

- [CatalogRouting](Core/Sources/KazumiCore/Network/NetworkEpoch.swift) 同步读取路由、代理配置版本和当前路径特征。Discovery 将 NWPathMonitor 的状态、使用中的接口类型、低数据和计费属性写入同一快照。无需经历离线即可识别接口变化。首次在线通知不重复发起首屏请求。相同特征的两个网络可能无法区分。状态只保存在内存。
- 版本变更后取消旧目录请求。等待 300 毫秒合并连续变化，再恢复中断或失败的分区。保留已验证目录、本地文件、安装的规则和下载。旧回调不能覆盖新分区。播放协调器撤销旧预备，保留稳定的普通播放。指定代理和本机回环按[播放网络边界](Documentation/PlaybackNetwork.md)重新核对。
- [HTTPClient](Core/Sources/KazumiCore/Network/HTTP.swift) 将公开请求与重试绑定到同一份快照，指定代理禁止自动回退。规则站点使用隔离的临时 Cookie 会话。受控候选请求用独立的无凭据、无 Cookie、无 URLCache 会话，默认拒绝跳转。按单个任务允许自定义仓库同源跳转和公开图片接口的受限跳转，由业务层校验结果。账号和签名服务保持独立路由。
- [RequestExecutor](Core/Sources/KazumiCore/Network/RequestExecutor.swift) 使用单调时钟和绝对截止时间。候选由业务层提供，每次最多尝试三个入口、同时两路，计费、低数据或低电量下串行。缓存、取消和失效版本不计成功。按网络版本、业务和主机记忆成功 5 分钟。连续两次连接失败后熔断 60 秒，期满仅允许一个探测。服务限流跨入口和切网保留。只对固定原站的实网事务使用系统代理观测值，按主机记忆 5 分钟，切网即清除。观测到代理或启用指定代理时，自动模式优先原站。
- [公开资料策略](Core/Sources/KazumiCore/Catalog/PublicCatalogPolicy.swift) 按单项资源固定网络版本、8 秒总预算和最早的缓存截止时间。只有一路时，允许原站用完整预算。可重试的读取提前失败且仍有足够时间时，退避 300 毫秒后最多再试一次。另有兼容入口时，保留相应的切换时间。详情页五项读取共享网络版本，每项自开始执行起独立计时，分页和重试沿用该项截止时间。作品资料和分集成功后先落盘，演职员与关联作品使用单独的缓存期限。热门首屏给热度查询预留时间，两种排名不拼接。标题搜索只在首屏、没有筛选且原请求出现暂时性错误时尝试同一站点的兼容接口。标明精简结果，禁止接着使用另一种排序的游标。用户填写兼容的公开 HTTPS 基址后，只对清单上的匿名读取构造新请求，首路超过 800 毫秒可并发第二路。只有获胜响应能更新缓存期限和诊断。原站缓存与自定义镜像分区。镜像详情过期或目录日期不符时，可回读仍有效的原站快照。首页各栏目独立补缺，沿用原更新时间、服务器期限和分页游标。只访问原站时不读取镜像分区。
- [封面缓存](Core/Sources/KazumiCore/Catalog/ArtworkResponse.swift) 优先读取目标尺寸。只在 Bangumi 公开封面的分片目录与带版本文件名完全相同时复用其他尺寸，不把推导出的地址用于联网。关闭加速后不查加速缓存。替代图片不写入目标尺寸的缓存，也不重置实网失败。
- [图片调度器](Core/Sources/KazumiCore/Catalog/ArtworkRequestScheduler.swift) 只允许可验证的 Bangumi 公开图片使用加速服务。分集剧照和其他未识别的合法 HTTPS 图片只能读取原地址，拒绝所有跳转，也不复用或写入公开图片磁盘缓存。两类请求共用并发名额和指定代理，传入旧网络版本时在发起前取消。图片接口跳转限同一编号、对应类别的原站公开文件，重新创建请求且最多一次。角色与人物头像可共用 `pic/crt` 目录，按文件名中的 `crt`、`prsn` 标记辨别类别。可接受单个尺寸前缀，如 `r/400` 和 `r/100x100`。禁止带凭据、端口、片段或额外参数的跳转。默认自动模式参考近期成功记录，优先加速模式先试加速入口。首路未完成时可在 600 毫秒后追加一路，计费、低数据和低电量时串行。仅原图模式不请求加速入口。排队、下载与业务解码合计 8 秒，最多同时下载 6 个请求。双来源请求按原站和加速入口分别限至 4 路，再共享 6 路总额，避免同侧占满。单来源仍直接使用总额。排队超时不降低站点健康度。手动刷新首页时，仍可见且上次因临时网络错误失败的图片可重新加载，保留已显示图片和在途请求。
- [图片响应缓存](Core/Sources/KazumiCore/Catalog/ArtworkResponse.swift) 只查询当前允许的地址。命中后仍做业务解码，不参与线路评分。按公开图片的服务器期限与 7 天上限取较短者。无缓存许可或含私人参数的响应不落盘。旧版本缓存需有可解析的服务器日期、匹配的地址和有效内容。共享任务的调用方核对代次后才能写入胜出的响应，不保存服务器下发的原始响应头。[封面缓存](Kazumi/Services/ArtworkCache.swift) 在共享请求内先写入允许缓存的响应和图片，再唤醒等待者。预取和可见行按资源、尺寸、偏好与授权状态合并。切网时取消旧请求并重试未显示的图片，保留已显示画面。清除缓存后，迟到的解码结果不能覆盖新请求。

## 离线与缓存

- DownloadCenter 管理下载任务，下载队列只记录作品、集号、状态和本机相对路径。URLSessionDownloadTask 处理单文件，[AVAssetDownloadURLSession](https://developer.apple.com/documentation/avfoundation/avassetdownloadurlsession) 处理 m3u8 点播流。系统后台服务在任务期间自行管理原始请求。下载委托分别接收临时文件和系统保存的媒体包，完成后先验证再入库。
- 已下载的单文件移入 Media。系统托管的 movpkg 保持原位，验证包名、路径和 AVAssetCache 离线状态。应用替换本地文件时先写入媒体库再移除旧副本。用户在“文件”中的原始文件保持不变。
- MovieFrames 串行调用 AVAssetImageGenerator 抽取本地帧，命中内存或 JPEG 缓存时无需重复解码。系统不提供缩略图的流有可能只显示视频图标。
- CacheFiles 在各自的串行对象内控制缩略图和条目缓存。JPEG 限 1,200 张和 64 MiB，资料限 130 份和 40 MiB。超限后按文件写入时间移除旧条目，预留约一成容量，减少连续写入时的目录扫描。重写同一路径会提前触发核对。清理只遍历本层符合扩展名的普通文件。
- 设置分别显示 URLCache 报告的网络响应占用、公开目录与资料 JSON 的文件大小、本地缩略图 JPEG 的文件大小。合计是估算值。系统 [URLCache](https://developer.apple.com/documentation/foundation/urlcache) 配置 140 MiB 磁盘容量。清理时将 [diskCapacity](https://developer.apple.com/documentation/foundation/urlcache/diskcapacity) 暂设为零，避免把尚未删除的响应重新读进内存，退出操作时恢复之前的容量。调用 [removeAllCachedResponses](https://developer.apple.com/documentation/foundation/urlcache/removeallcachedresponses()) 后短暂复查 [currentDiskUsage](https://developer.apple.com/documentation/foundation/urlcache/currentdiskusage) 的实际读数，系统可能保留少量索引。已显示图片可继续留在页面上。视频文件、字幕弹幕、历史和规则另存。
- CatalogCache 保存真实查询的首页及分集资料，按完整筛选条件区分查询，使用相同的缓存容量管理。清空搜索历史时同步清除缓存中的查询。目录搜索超时后只在语义相同的片名查询上使用 [Bangumi 旧版 GET 搜索](https://github.com/bangumi/api/blob/master/docs-raw/Search-API.md)，季度查询可退到月度和当季日历。分集超时时只展示替代接口中类型为 0 的正片。

## 目录刷新

Discovery 按热门、季度、排名和放送日历共享请求。首页根据可见栏目选择所需接口，纯本地栏目不触发这些公开请求。仅启用喜爱推荐并且还没有合适的喜爱条目时也不会请求候选作品。时间表只取日历，搜索起始页只取热门。单个栏目失败时保留上次可用结果，重试只请求失败部分。

catalog-v1.json 兼容旧的整体时间戳。各部分分别计算 15 分钟有效期，搜索首屏为 3 分钟。允许展示的过期结果标出更新时间，满 24 小时、时间在未来或超过服务端期限的记录不再复用。对要求重新验证或禁止缓存的响应不写入磁盘。磁盘读取与写入由串行对象处理，清除缓存时取消未完成任务，用请求标识和写入版本排除迟到的结果。已显示的图片和目录可在本次页面中保留，之后只有重新取得的数据可以写回缓存。

放送日历跨本地午夜、季度查询跨季时提前过期。首页的换批与网络缓存分开。HomePreferences 在本机记录批次，冷启动进入首页、跨日、距上次换批满 30 分钟再回前台时推进。手动换批仅更新本地预览，下拉刷新还会请求可见分区。HomeRotation 交错取热门、当季和已显示的高分榜，去重后取最多六张有图作品。今日放送、当季新番、热门动画和高分佳作从各自的完整列表轮换预览，尽量避开上方已出现的封面。时间表、搜索、栏目完整列表及个人片架各自的顺序保留。

CatalogCursor 用本地公历日期固定本轮浏览的截止日。最新动画在年、月内按日期查询，按接口原始行数推进 offset，过滤未来首播、无效日期及重复条目，月末退到上个月。热门和高分保留接口顺序，日周榜从放送表取在看人数，年榜筛选本年已首播作品。统计口径见[使用说明](使用说明.md#首页与排行榜)。

CatalogPager 持有已加载的页、去重集合和当前请求。相同请求合并，刷新以新一代请求替代旧请求，成功后才替换现有条目。CatalogCache 按栏目保存首个有效页面，日周榜隔天失效，年榜跨年失效。热门和高分的首页片架与完整页面共享首批数据。搜索以查询条件、范围和版本识别页面，返回详情的上一级时复用已有结果与下一页位置。

CatalogGrid 使用 LazyVGrid、滚动可见性回调和系统下拉刷新。滚动位置稳定 65 毫秒后，ArtworkCache 通过现有 URLCache、ImageIO 与 NSCache 提前读取下一屏。手机和平板每次最多 24 张，同时预取 2 张。Mac 每次最多 16 张，同时预取 3 张。视口变化时替换待处理队列。计费网络、低数据和低电量模式下暂停预取。已显示的图片与预取共享下载和解码，仅实际显示过的封面可供系统播放面板使用。首次展示服务说明后，自动或优先加速模式可请求 wsrv.nl。最后一个读者和预取任务都退出时取消下载。系统播放面板通过弱引用复用显示过的图片，不触发下载。

Showcase 在首页可见时每 8 秒翻页。手动滑动、进入后台、弹出面板、正在选源或播放时暂停，开启旁白或减弱动态效果时关闭自动翻页。用户点按暂停后，偏好保留在设备上。页面翻动不改变其余片架，也不触发目录查询。

## 整季导入

MovieFolder 在选择器返回的[文件夹授权](https://developer.apple.com/documentation/uikit/providing-access-to-directories)范围内工作，预览和实际导入共用同一份短期授权，不保存文件夹书签。扫描只取第一层普通文件，排除隐藏文件、符号链接、别名和嵌套目录。随后按自然顺序匹配字幕。字幕可以直接同名，也可以以点分隔的常用语言标记结尾。有多份候选时必须选择想要的那份。

`EpisodeFilename` 只在本机推断集号、季度和可读标题，保留源文件名。默认连续编号，需要用户打开开关才采纳推断。预览和复制均调用 `FolderSelection.order`。打开保留集号时，无法识别、跨季、同号和覆盖已有副本都会阻止提交。复制时重新核对选择和目标，分配的视频、字幕及起播集共用同一份映射。选集搜索始终保留播放器队列的原始索引。缺集只在相邻的真实集号间判断，搜索过滤不会造成新的缺集提示。

复制前通过系统文件协调器读取选中的文件。每份字幕都有独立标识，导入失败时只删除本批新增的副本。已有字幕会阻止覆盖。所有视频均通过播放能力验证后，最后一次性保存媒体库。

## 本机 MKV

MovieImport 统一管理轨道确认和整批取消。LocalFiles 在文件访问授权内读取 MatroskaInspection，释放文件协调锁后再等待确认。MatroskaMovie 对暂存副本重新比对轨道表，只有明确获准的副轨和已停用轨道可以跳过。MatroskaVideoTimeline 重建解码时间，MatroskaRemux 借助 AVAssetWriter 写入视频、音频和文字轨。Opus 经系统转换器逐包解码，再以 Apple Lossless 写入。验证成功后才登记媒体库。详见 [MKV 导入说明](Documentation/Matroska.md)。

## 视频副本管理

LocalMedia 根据媒体库建立快照，按物理文件合并相同的引用。MediaCopy 记录用户确认时的作品、集号和 SavedFile。MediaRemoval 在保存前核对每个选择，保留仍被引用的文件、观看进度、其他播放来源和收藏。单集滑动删除与批量移除共用同一条路径。先用 LibraryDisk 写入完整的新资料，再到后台移除相应副本。文件移除失败会尝试恢复关联，供用户重试。资料文件与视频文件不共享一个系统事务，进程在两步间被强行结束仍可能留下未关联的文件。

## 播放生命周期

`PlaybackSession` 按作品、剧集和播放代次隔离解析回调。自动启动共用 25 秒预算，手动打开的准备预算为 30 秒。`PlaybackStartupCoordinator`、`PlaybackRecoveryCoordinator`、`PlaybackCheckpoint`、`PlaybackIntent` 和 `PlaybackTimers` 的责任及回收时机见[播放恢复](Documentation/PlaybackNetwork.md)。播放器记录用户想要播放还是暂停，重试使用当前时间或未完成的续播点。系统中断、耳机断开和退到后台分别处理。启动自动画中画的过渡期最多等两秒再检查一次。

移动端自动选源由 `PlaybackLookup` 核对片名与分集，`SourceSelection` 调度静音试播，`MediaPreview` 从解码帧与媒体传输统计构造 `SourcePerformance`。前台独立时钟配合 `PlaybackRecoveryPolicy` 检测持续缓冲，即使媒体时间观察器暂停也能触发。原播放器保持连接，待备用视频在停顿点出画并通过缓存和时长检查后，`AppleEngine` 才接管已预热的 AVPlayer。AVPlayerLayer 也随播放器一起接管，沿用已经显示首帧的图层，并在新图层上重新绑定画中画。保留本集进度、倍速和外挂字幕状态。详见[匹配和换线](RULE_ENGINE.md#匹配和换线)。

`RemotePlayback` 持有当前播放会话的系统命令注册，结束时解除并清空播放信息。公开海报仅从现有图片缓存读取，`NowPlayingCover` 提供线程安全的按需缩放。关闭详细信息时不发送集名或图片。视频亮屏交给 AVPlayer，不写应用全局的自动锁屏开关。

播放器的触控区与键盘操作调用同一个播放会话。视频视图在控制条淡出时仍留在窗口中，通过 [UIKeyCommand](https://developer.apple.com/documentation/uikit/uikeycommand) 接收无修饰键的空格、左右键和 Esc。只在视图进入窗口或输入权限变化时更新[响应者](https://developer.apple.com/documentation/uikit/uiresponder/keycommands)，避免播放计时更新反复抢走输入焦点。显示选集、设置、警告或错误页时，以及窗口失活、DLNA 远程控制或画中画期间，视频视图不注册这些命令。关闭面板后再恢复。焦点已回到播放器且旁白未运行时，让播放按键[优先于焦点移动](https://developer.apple.com/documentation/uikit/uikeycommand/wantspriorityoversystembehavior)。

[PlaybackStandby](Kazumi/Playback/PlaybackStandby.swift) 管理一个同集的静音备用播放器。起播比较可移交已验证的次选或一个尚未完成的解码任务。网络计费、低数据、低电量和温控策略只影响提前准备。换源和拖动分开处理，拖动时放弃旧停顿点，真正接管前用新位置复核缓存、画面和时长。

## 低清视频的独立渲染层

[Metal 模块](Documentation/SuperResolution.md)通过现有媒体项的额外视频输出读取低清 SDR 帧。三端共用本次会话的开关。视频容器按需挂载并随媒体项更换或关闭而释放，保留原生画面层和原有换源、播放恢复与网络策略。现有本地硬件超分路径仍由 `ResolutionControl` 管理。

## 主屏幕图标

应用按 [Xcode 备用图标配置](https://developer.apple.com/documentation/xcode/configuring-your-app-to-use-alternate-app-icons)编译四份 Icon Composer 资源。主图标名为 `Kazumi`，另有 `KazumiOcean`、`KazumiTeal`、`KazumiIndigo`。两种构建配置使用相同的主图标和备用名，设备声明交给资产编译器生成。

[HomeIconSelection](Kazumi/Settings/HomeIconPicker.swift)读取系统记录的当前图标。每次进入界面、回到前台和切换完成时重新查询。应用只响应用户选择。切换期间不接受第二个请求，失败时保留系统实际选择。恢复默认时向 [UIApplication 的图标切换接口](https://developer.apple.com/documentation/uikit/uiapplication/setalternateiconname(_:completionhandler:)) 传入 `nil`。界面主题、强调色与图标互相独立。

## Core 请求边界

Support 提供 JSON 值、基础错误与地址校验，错误展示由 Network 的 readableError 负责。Network 先核验方法、请求体与请求头。业务层在 [PublicNetworkPolicy](Core/Sources/KazumiCore/SourcePolicies/PublicNetworkPolicy.swift) 装配 NetworkPolicy，向每个路由实例注入资源白名单、候选数上限、跳转范围、代理提示名单和诊断映射。传输层不持有站点或业务路径。目录和规则用独立的值类型注册源选择，同一把锁保护快照和源版本，值不变时不递增，源变化不重置播放传输代次。以上为同一 Swift 模块内的职责划分。

## 应用状态与路由

AppModel 保留媒体库、编辑版本与界面入口。[LibraryPersistence](Kazumi/App/LibraryPersistence.swift) 在主执行器上同步预留写入顺序，异步写入交给 LibraryDisk。合并和文件关联返回后在同一主执行器片段核对修订再发布或回滚。Mac 退出时循环取得最新快照，直到写入期间没有新修订。[PlaybackRouter](Kazumi/App/PlaybackRouter.swift) 持有可观察的弹层、播放队列和查源状态。取消后同时校验任务取消标志与查源对象身份，关闭弹层只消费一次待播队列或重新匹配请求。下载入队仍由应用处理。

## 播放会话边界

Emby 和规则、本地播放共用进度条、倍速选择和平台视频图层。控件按进度、手势和渲染职责分别接收依赖，倍速选择只接收当前值和回调。[EmbyInput](Kazumi/Emby/EmbyInput.swift) 处理本机交互，[EmbySession](Kazumi/Emby/EmbyPlayer.swift) 管理服务器播放计划、兼容流切换和进度回报。

- [PlaybackSession](Kazumi/Playback/PlaybackSession.swift) 保留投屏、一起看和系统命令入口。会话负责装配、切集与关闭，协作者通过弱引用回报结果。
- [AppleEngine](Kazumi/Playback/VideoEngine.swift) 读取播放时钟、卡顿、缓冲、外部播放与中继续播状态。会话与恢复协调器不直接操作 AVPlayer。系统视图、画面预览及系统事件订阅仍按需接触播放器。启动任务和恢复监测通过独立接口读取状态，拖动准备只接收是否保留备用播放器，选源计划接收播放代次与已解析地址。
- 正常关闭必须调用 stop，保存进度并结束系统播放。遗漏关闭时，会话析构取消自有任务并拆除播放资源。RemotePlayback 析构只移除自己的命令注册，避免迟到的释放清空新会话的系统信息。画质处理失败通过已有回调上报。
- iPhone 与 iPad 共用 Kazumi 应用目标。KazumiMac 通过同步目录复用 App 下的资料写入、播放路由及共享播放文件，手势与移动端播放器界面按工程排除列表区分。Core 的主机校验、单调时钟和播放阶段枚举在 Support，网络层无需导入目录和播放业务实现。

## 会话所有权与治理边界

AppModel 与 PlaybackRouter 共用 PlaybackModels 中的值类型，路由通过弱捕获回调交还结果。资料写入按修订号排序。共享视图通过环境获取 Mac 专属入口。EpisodeText 通过 VideoEngine 读取时长并管理外挂字幕。

只有启动后的会话才接管预查。释放时按所有者标识核对，SwiftUI 重建视图产生的未启动会话不能取消在播任务。播放事件、跳转回调和网络路径观察分别由 PlayerEvents、PlayerSeek 和 PlaybackPathMonitor 管理。

[PlaybackOpening](Core/Sources/KazumiCore/Playback/PlaybackOpening.swift) 管理播放代次、等待标识、片头跳转和续播位置。切集和重试更新代次，延长等待只换等待标识。显式从头播放优先于历史进度，片头跳转等媒体就绪后按实际时长确定。

[PlaybackPreparation](Kazumi/Playback/PlaybackPreparation.swift) 管理解析结果、失败和首帧确认。刷新中继后先验证保存位置的媒体数据，播放中画面可见且时钟越过续播点 0.01 秒才确认自动来源。画面状态通过 PlayerOutput 读取。

[PlaybackSourceTransition](Kazumi/Playback/PlaybackSourceTransition.swift) 根据当前集重新构造选源请求。异步候选返回后，会话先复核播放代次与网络代次，再以最新快照核对剧集、规则和接管条件。深度恢复要求仍卡顿、位置差小于 0.2 秒且预览可接管。保存原进度后同步转移解码器，成功才提交新队列和代次。初次选源保留代次。

### 播放器 P1 的职责与生命周期

- [PlaybackEpisode](Kazumi/Playback/PlaybackEpisode.swift) 持有当前队列、索引、预查所有权、播放代次与进度检查点。关闭时撤销预查并结束写入。等待标识和续播位置分别通知观察者，内部解码变化不触发这两项刷新。
- [PlaybackPipeline](Kazumi/Playback/PlaybackPipeline.swift) 接收[启动事件](Kazumi/Playback/PlaybackStartupEvents.swift)和[恢复事件](Kazumi/Playback/PlaybackRecoveryEvents.swift)。启动任务按预算解析媒体，恢复监测在等待后重新核对可接管状态。两者均弱引用事件接收方，不持有会话。组合入口注入路由，选源策略只读本次路由值。
- [PlaybackControls](Kazumi/Playback/PlaybackControls.swift) 管理播放意图、音频中断、后台宽限、弹窗、临时倍速与定时暂停。各暂停原因独立解除。[PlaybackDrag](Kazumi/Playback/PlaybackDrag.swift) 保存预览、起点和返回位置，只在提交后使用实际跳转值判断能否返回。
- [PlaybackLifecycle](Kazumi/Playback/PlaybackLifecycle.swift) 绑定解码器事件并监听网络变化。旧代次不能写回首帧、完成状态或自动切集。回调按代次验证，异步选源还会复核网络快照。

PlaybackSession 仍超过存量文件和类型上限。后续可按投屏、同步观看和外部播放器交接继续分离职责，保留视图绑定和系统命令的既有入口。
