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

## 关键不变量

- 同一播放器只有一个会话写进度。切线和切集时保留正确的作品、分集与播放意图。
- 对连续编号的续作，展示使用公开目录编号，来源与进度使用本季索引。不要用数组位置代替分集编号。
- 视频和字幕原件由使用者持有。文件删除限定在导入副本和应用受管下载目录。
- 账号与凭据不进入媒体库备份。测试存储、Debug 与发布版分开。更多说明见[隐私与联网](Documentation/Privacy.md)。
