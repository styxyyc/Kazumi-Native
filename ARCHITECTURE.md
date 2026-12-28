# Mac 工程架构

[开发入口](DEVELOPMENT.md) · [交接计划](HANDOFF.md)

## 一次播放如何经过应用

1. `KazumiMacApp` 定义主窗、播放器和设置三个场景。它们共享一个 [MacWorkspace](KazumiMac/MacWorkspace.swift) 和一个 [AppModel](Kazumi/App/AppModel.swift)。主窗处理打开请求，独立播放器持有一个活动会话。
2. [MacLibraryWindow](KazumiMac/MacLibraryWindow.swift) 的系统侧栏切换浏览区域。右侧用现有 [内容视图](Kazumi/Browse) 和 [媒体库](Kazumi/Library) 渲染。返回菜单读取当前场景实际的导航路径，避免在后台页面修改选择。
3. 播放时先检查本机文件与绑定。规则匹配和集号校验位于 [核心规则模块](Core/Sources/KazumiCore/Rules)。[PlaybackLookup](Kazumi/Rules/PlaybackLookup.swift) 调度请求、取消及人工选择。构造的播放队列交给 [PlaybackSession](Kazumi/Playback/PlaybackSession.swift)。
4. [MacVideoSurface](KazumiMac/MacVideoSurface.swift) 将 AVPlayerLayer 绑定到当前窗口。局部事件监听只处理前台播放器收到的按键，窗口脱离时卸载。窗口关闭保存进度，应用退出前等待媒体库落盘，失败时可取消退出。
5. [LocalFiles](Kazumi/Services/LocalFiles.swift) 将导入副本、媒体库和来源分开保存。媒体库 JSON 记录分集、片单、观看进度及本机文件引用。下载包另走 [MacDownloadLocation](KazumiMac/MacDownloadLocation.swift) 的受管目录校验。

## 代码边界

| 目录 | 责任 |
| --- | --- |
| [Core](Core) | Swift Package。目录模型、媒体库、剧集匹配、字幕规则、缓存路径、网络协议和 libxml2 的 CXPath 桥接。 |
| [Kazumi](Kazumi) | 可复用 SwiftUI 页面、服务、导入事务、选源、播放和设置模型。 |
| [KazumiMac](KazumiMac) | SwiftUI 场景与 AppKit 集成，包含菜单、键盘、文件、窗口、表格与系统播放器。 |
| [KazumiTests](KazumiTests)、[KazumiMacTests](KazumiMacTests) | 宿主集成测试和 Mac 窗口测试。 |
| [KazumiMacUITests](KazumiMacUITests) | 只在独占桌面运行的端到端测试。 |

## 连续目录与启动

- [MacCatalog](Core/Sources/KazumiCore/Desktop/MacCatalog.swift) 使用公历年月倒序请求首播目录。热门先请求趋势榜，若第一页请求失败才尝试热度搜索。翻页沿用已选接口。高分沿用排名顺序。游标按服务器原始条目数推进。按首播日期筛选和跨页去重均不改变偏移量。
- [Discovery](Kazumi/Services/Discovery.swift) 只把首屏和下一页游标写入原有缓存文件。旧快照无游标时从首条重取并去重。列表保留在 [MacCatalogStream](KazumiMac/MacCatalogGrid.swift) 中，刷新成功才替换，取消后的旧请求不能覆盖新数据。
- [MacPosterGrid](Core/Sources/KazumiCore/Desktop/MacLayout.swift) 按实际可见项和内容宽度估算下一屏位置。后续页提前约三行请求。预取延后 65 毫秒以跳过快速划过的区域，使用同一 [ArtworkCache](Kazumi/Components/Artwork.swift) 和 540 像素解码键。最多 16 个候选、同时 3 个任务。只有实际显示过的图片可以进入系统播放信息。
- [启动层](KazumiMac/MacAppIcon.swift) 在主窗上方短暂显示，不开新窗口。[折纸动效](Kazumi/Components/KazumiLaunchMark.swift)复用图标矢量轮廓，颜色随所选图标与系统外观变化。图标选择写入本机偏好，重置程序坞时使用系统原始图标。
- [原生栏目表格](KazumiMac/MacHomeOrderTable.swift)只接受同表内部拖动，按目标行前后的间隙插入。控件不接管手柄及标题区域。偏好按栏目 ID 保存，兼容旧布局。
- [MacRuleSetup](KazumiMac/MacRuleSetup.swift) 汇合桌面安装入口，使用 [CatalogInstaller](Kazumi/Rules/CatalogInstaller.swift) 的按批写入和版本检查。仓库页继续负责手动更新与单项核对。
- [逐条安装界面](KazumiMac/MacRuleBrowser.swift) 将当前仓库与本机备选分开。前者按单个条目构建安装计划，后者只把用户选择且本机缺少的条目交给 RuleStore。两者共用写入互斥检查。[直连检测](KazumiMac/MacDirectRules.swift) 使用无凭据的临时会话，按固定词读取同站目录，拒绝重定向和播放文件，最多同时检查两个来源。退出后取消未完成任务。

## 桌面交互与播放切换

- [MacLayout](Core/Sources/KazumiCore/Desktop/MacLayout.swift) 只读取扣除侧栏后的几何尺寸。片架以完整卡片的宽度和间距计算页首，交给 SwiftUI 滚动。原生触控板滚动继续交由系统处理。
- [MacInput](Core/Sources/KazumiCore/Desktop/MacInput.swift) 根据当前窗口、编辑状态、弹窗、旁白、修饰键及按键重复情况决定是否处理事件。播放器视图重新挂载时不主动索取输入焦点。浏览路径由工作区维护，并拒绝已切换的侧栏页面写回。
- [SourceSelection](Kazumi/Playback/SourceSelection.swift) 只比较已经确认集号的线路。[MediaPreview](Kazumi/Playback/MediaPreview.swift) 在目标位置试播。[SourcePerformance](Core/Sources/KazumiCore/Playback/SourcePerformance.swift) 比较首帧和实际下载速度，缺失测速时保留未知值。最多并行三个任务，最多试播六个候选，起播比较限时八秒，卡顿恢复限时十二秒。
- 卡顿监测独立于起播比较。自动匹配且有备选时，持续等待四秒或三十秒内累计等待六秒且当前停顿至少一点五秒后才尝试恢复。新画面、可用缓冲、时长和分集都符合要求时，[MacVideoLayerHost](KazumiMac/MacVideoLayerHost.swift) 接收原有解码层。旧宿主卸载时不能移除新宿主的画面。
- [MacPlaybackProgress](Core/Sources/KazumiCore/Desktop/MacPlaybackProgress.swift) 使用单调时钟限制周期写入。完成、暂停、换源、切集、退出立即检查进度。重复位置不改历史时间。退出等待最新修订写盘，取消退出时保留播放会话。

## 账号追番

[认证客户端](Core/Sources/KazumiCore/Catalog/Account.swift)严格检查分页、普通集编号和账号。写入前重读待改内容，新增为私密收藏，已有收藏只提交变更字段。服务端没有条件写入事务，同时提交仍可能有竞争，下一次读取负责核对。

[本机记录](Core/Sources/KazumiCore/Library/TrackingJournal.swift)保存上次确认值和明确的本机修改。线上、本机同时变化时等待选择。取消追番用本机隐藏标记，线上缺项还需单独读取确认。分集使用普通集的排序位置对应本地序号，提交时使用实际章节 ID。

[同步服务](Kazumi/Services/BangumiSync.swift)由每个媒体库持有，在授权后按账号启用。收到新改动时合并请求，旧请求通过账号与修订检查才能回写。离线改动保存在沙盒中。只有明确更改追番、标看过或播放完成才会排队提交。导入、清历史和私人视频不会自动上传。

## 关键不变量

- 同一播放器只有一个会话写进度。切线和切集时保留正确的作品、分集与播放意图。
- 对连续编号的续作，展示使用公开目录编号，来源与进度使用本季索引。不要用数组位置代替分集编号。
- 视频和字幕原件由使用者持有。文件删除限定在导入副本和应用受管下载目录。
- 账号与凭据不进入媒体库备份。测试存储、Debug 与发布版分开。更多说明见[隐私与联网](Documentation/Privacy.md)。
