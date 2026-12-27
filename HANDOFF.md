# 继续开发交接 · Kazumi for Mac

**交接基线为 0.2.1，构建号 3，2026-12-27。** 在 `macos` 分支开发桌面端，发布标签为 `macos-v0.2.1`。移动版在 [main](https://github.com/styxyyc/Kazumi-Native/tree/main) 单独维护。两个分支各自保存可构建的工程，共享文件的变更要逐项移植，保留目标配置和平台条件。

## 第一次接手

1. 阅读[使用说明](使用说明.md)、[功能范围](FEATURE_PARITY.md)、[验证记录](TEST_REPORT.md)。执行 `git status --short`，先弄清本地正在修改的文件。
2. 在根目录运行 `bash Scripts/CheckMac.sh`。它只运行离线核心测试、编译应用及宿主测试、检查资源和静音解码，不控制正在使用的桌面。
3. 需要实际调试时，在空闲测试桌面打开 `Kazumi.xcodeproj`，选择 **KazumiMac → 我的 Mac**。使用“文件 → 播放测试片”检查解码。样片本身没有声音，也不保存进度。测续播需导入它的文件副本或使用独立样本。
4. 对照[架构](ARCHITECTURE.md)和[设计规范](DESIGN_SYSTEM.md)定位改动。提交前核对测试覆盖、文档链接和脱敏结果。

## 修改时从哪里入手

| 任务 | 入口 | 验收重点 |
| --- | --- | --- |
| 侧栏、菜单、返回 | [窗口和命令](KazumiMac/KazumiMacApp.swift)、[主窗](KazumiMac/MacLibraryWindow.swift) | ⌘[ 后详情消失、首页工具栏恢复。历史表格返回后仍选中原行。 |
| 首页与选集 | [HomeView](Kazumi/Browse/HomeView.swift)、[Showcase](Kazumi/Browse/Showcase.swift)、[DetailView](Kazumi/Browse/DetailView.swift)、[桌面控件](KazumiMac/MacBrowseControls.swift) | 窄宽切换、回到片架首张、悬停暂停，显示集号与本季索引分开。 |
| 进度、切集、退出 | [MacWorkspace](KazumiMac/MacWorkspace.swift)、[PlaybackSession](Kazumi/Playback/PlaybackSession.swift) | 关窗与退出均保存，取消退出后还能继续播放。 |
| 视频和快捷键 | [MacPlayer](KazumiMac/MacPlayer.swift)、[MacVideoSurface](KazumiMac/MacVideoSurface.swift) | 仅当前播放器处理单键，输入框、弹窗、旁白优先。全屏退出保持原尺寸与暂停状态。 |
| 自动选源 | [PlaybackLookup](Kazumi/Rules/PlaybackLookup.swift)、[AutomaticSourceMatch](Core/Sources/KazumiCore/Rules/AutomaticSourceMatch.swift) | 已绑定、慢源、取消、歧义、多季、换线保留集号与进度。 |
| 导入、存储、下载 | [LocalFiles](Kazumi/Services/LocalFiles.swift)、[下载包位置](KazumiMac/MacDownloadLocation.swift)、[核心包](Core) | 只删除受管副本，保留原件和应用外的缓存。 |
| 外观和服务 | [独立设置](KazumiMac/MacSettingsWindow.swift)、[共用设置](Kazumi/Settings) | 账户凭据留在钥匙串，备份排除媒体和凭据。 |

## 下一轮建议

1. **在独占测试环境回归桌面操作**。对最终发布版本复测 760、1180、1600 点窗口，特别是弹窗关闭后 ⌘[、在输入框按空格、鼠标翻页后返回和 F → Esc。上轮组合测试受焦点和系统提示影响，不能按全部通过计。不要在使用者的桌面反复重跑，也无需授予第三方输入法权限。
2. **补充无窗口测试**。优先把翻页步长、缩放断点、按键路由和保存时机拆为不依赖当前窗口的可测试逻辑。保留真实窗口测试，分别记录结果。
3. **补齐硬件和服务验证**。在 Intel Mac、画中画、实际投放设备、已授权的真实账号与 WebDAV 测试目录中分别检验。用备份副本检查升级，不直接操作正式资料。
4. **发行准备**。准备好合法签名身份后再执行 Developer ID 签名与公证。当前脚本只制作临时签名包。完整方法见[开发和发布](DEVELOPMENT.md)。

每次交接写清版本、环境、通过与跳过项、已知问题、发布标签和校验结果。不要把用户目录、测试日志、访问令牌、签名证书或站点运行数据提交到仓库。
