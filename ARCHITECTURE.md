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

## 桌面交互与播放切换

- [MacLayout](Core/Sources/KazumiCore/Desktop/MacLayout.swift) 只读取扣除侧栏后的几何尺寸。片架以完整卡片的宽度和间距计算页首，交给 SwiftUI 滚动。原生触控板滚动继续交由系统处理。
- [MacInput](Core/Sources/KazumiCore/Desktop/MacInput.swift) 根据当前窗口、编辑状态、弹窗、旁白、修饰键及按键重复情况决定是否处理事件。播放器视图重新挂载时不主动索取输入焦点。浏览路径由工作区维护，并拒绝已切换的侧栏页面写回。
- [SourceSelection](Kazumi/Playback/SourceSelection.swift) 只比较已经确认集号的线路。[MediaPreview](Kazumi/Playback/MediaPreview.swift) 在目标位置试播。[SourcePerformance](Core/Sources/KazumiCore/Playback/SourcePerformance.swift) 比较首帧和实际下载速度，缺失测速时保留未知值。最多并行三个任务，最多试播六个候选，总比较时限八秒。
- 只有开启试播、处于自动匹配且有备选时才启动缓冲监测。持续等待四秒或三十秒内反复等待累计六秒后才尝试恢复。新画面、可用缓冲和分集都符合要求时，[MacVideoLayerHost](KazumiMac/MacVideoLayerHost.swift) 接收原有解码层。旧宿主卸载时不能移除新宿主的画面。
- [MacPlaybackProgress](Core/Sources/KazumiCore/Desktop/MacPlaybackProgress.swift) 使用单调时钟限制周期写入。完成、暂停、换源、切集、退出立即检查进度。重复位置不改历史时间。退出等待最新修订写盘，取消退出时保留播放会话。

## 关键不变量

- 同一播放器只有一个会话写进度。切线和切集时保留正确的作品、分集与播放意图。
- 对连续编号的续作，展示使用公开目录编号，来源与进度使用本季索引。不要用数组位置代替分集编号。
- 视频和字幕原件由使用者持有。文件删除限定在导入副本和应用受管下载目录。
- 账号与凭据不进入媒体库备份。测试存储、Debug 与发布版分开。更多说明见[隐私与联网](Documentation/Privacy.md)。
