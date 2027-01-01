# Apple 工程合并记录

## 基线和回退

- 移动端取自 [main · 732e7df5d561f766719f79042f840fef9f68f559](https://github.com/styxyyc/Kazumi-Native/tree/732e7df5d561f766719f79042f840fef9f68f559)。0.2.4 构建 8 的发布提交是 [0874876840b137070dd2972c91b07dc9f4853ac4](https://github.com/styxyyc/Kazumi-Native/tree/0874876840b137070dd2972c91b07dc9f4853ac4)。
- 桌面端取自 [macos · d72d556700e5aab981873a798c380e8d12196d63](https://github.com/styxyyc/Kazumi-Native/tree/d72d556700e5aab981873a798c380e8d12196d63)，对应 macos-v0.2.4 构建 7。
- 两端原始核心各有 42 和 47 个源文件。37 个文件内容完全相同，4 个同名文件有差异，另有 7 个文件为单端独有。合并后保留 48 个文件。两个应用和两个宿主测试目标都引用 [同一个本地包](../Core/Package.swift)，无外部包依赖。可用独立工作树检出上述提交复现旧版，不移动发布标签。

## 逐项取舍

以下路径相对于 Core/Sources/KazumiCore。平台相关的窗口、手势、音频会话、偏好和本地存储仍在应用目标。

| 文件 | 采用的行为和验证 |
| --- | --- |
| Catalog/Account.swift | 收藏预览按服务端原始条数翻页，去重并跳过无标题项。双向同步要求完整快照，缺少展示元数据仍保留 ID。重复、偏移不符或总数变化须中止，防止误删。见 CollectionPagingTests。 |
| Playback/SourcePerformance.swift | 保留移动端按备用源准备状态计算的恢复期限。Mac 使用同一等待记录，连续停顿 4 秒，或 30 秒内符合条件的停顿累计 6 秒才触发。用可控时点测试抖动、过期和不同时长的剪辑。 |
| Network/HTTP.swift | 按编译目标选择原有 User-Agent。请求路径、参数、方法和其他请求头共用，见 PlatformRequestTests 和 SharedCoreTests。 |
| Playback/DandanPlay.swift | 注入的离线响应仅对 Debug 模拟器及 Debug Mac 可用。测试使用内存中的合成结果，无账号或线上请求。 |
| Catalog/CatalogFeed.swift | 保留移动端目录流和分页游标。原始排序、缓存和重试由 CatalogPagerTests 覆盖。 |
| Catalog/Tracking.swift | 保留 Mac 同步接口的纯数据模型和协议，网络写入受应用内显式授权控制。移动端仍手动导入。 |
| Desktop/MacCatalog.swift | 保留桌面目录分页和日期边界，MacCatalogTests 覆盖筛选与游标推进。 |
| Desktop/MacInput.swift | 保留桌面按键和输入映射，MacInputTests 校验。 |
| Desktop/MacLayout.swift | 保留桌面尺寸断点，MacLayoutTests 校验。 |
| Playback/PlaybackCheckpoint.swift、Desktop/MacQuitCoordinator.swift | 三端按作品、剧集与请求代次校验保存点，桌面退出协调单独保留。 |
| Library/TrackingJournal.swift | 保留按账号隔离的同步记录、冲突和删除检测。TrackingTests 及离线双端模拟覆盖取消和重开。 |

应用层复用同一播放会话。[播放器拆分前基线](PlaybackBaseline.md)记录三端的释放与断流数据。进度保存使用共享单调时钟，显式暂停、定位、切集和退出可立即写入。手机与平板保留网络、低电量和温控限制下的提前预备策略。Mac 保留试播比较和卡顿恢复两个独立开关。方案 KazumiMacUI-Foreground 需要前台交互，日常无窗口检查不会运行它。

## 可复现检查

从工程根目录运行 [开发指南](../DEVELOPMENT.md)中的命令。首次构建前先执行 python3 Scripts/PrepareAssets.py。详细验收见[验证记录](../TEST_REPORT.md)。

| 触发方式 | 检查内容 |
| --- | --- |
| PR 和合并队列 | 每次运行 [Documentation and validation](CI.md)，仅在 Linux 检查文档和 Python 单测。 |
| main 推送 | 对每笔合入异步运行文档、脚本、Swift 离线与三端。真实失败优先修复。 |
| phone 和 pad | 从已安装的 iOS 27+ 运行时中选择设备。通过 XCTest 校验账户以外的共享逻辑、分页、磁盘、预备及取消，UI 用例覆盖本机搜索、选集、退出和冷启动续播。 |
| mac | 在 Xcode 27 编译共享图标、Mac 应用和宿主测试，执行独立解码、媒体库、跟踪和回环断流验证。仅在 GitHub 托管隔离机上复用同一构建的测试计划，按指定列表运行 XCTest 宿主。日常机不启动宿主。 |
| Apple CI Gate | 仅在主线、手动和版本标签上汇总文档、核心与三端结果，见[环境与排队排查](CI.md#运行环境和故障处理)。必需任务失败、取消、漏跑或平台检测结果异常时失败。用例筛选器逐项与 xcresult 核对。 |
| 手动工作流 | 勾选 network 才会访问公共服务。外部目录及规则索引的结果单列，离线任务不读取用户的规则库。 |
| 发布标签 | 普通检查通过后核验构建和附件。仅生成短期工作流产物，正式分发由维护者另行决定。 |

日志会列出 Xcode、Swift、SDK 和运行时。未安装所需环境时任务失败。公开网络和缺少外部样本的测试在摘要中单列跳过，不计入通过数。整合后的 Mac 版本只维护 Apple 芯片架构 arm64。真实账号写入、真机签名安装及长期播放不在此检查内。
