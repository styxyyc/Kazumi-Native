# 继续开发交接 · Kazumi for Mac

**当前发布基线为 0.2.2，构建号 4，2026-12-27。** [发布页与 SHA-256 清单](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.2.2)中的 Mac 附件对应 [macos-v0.2.2](https://github.com/styxyyc/Kazumi-Native/tree/macos-v0.2.2)。上一公开版本为 `macos-v0.2.1`。桌面端在 `macos` 分支开发，移动版在 [main](https://github.com/styxyyc/Kazumi-Native/tree/main) 单独维护。共享文件的变更要逐项移植，保留目标配置和平台条件。

## 跨平台发布约定

各平台共用一个发布页，在开头按平台标注版本、系统要求、下载和校验入口。保留移动版的 `v0.2.2` 标签与原 IPA。Mac 使用独立源码标签 `macos-v0.2.2` 和带平台版本的文件名。下载发行页自动生成的 Source code 会拿到移动版，Mac 请选 `Kazumi-macOS-0.2.2-Source.zip`。新增其他平台时先核对现有附件名称和摘要，只补齐对应文件。更新发布说明时保留其他平台的版本、安装方法与验证范围。

## 第一次接手

1. 阅读[使用说明](使用说明.md)、[功能范围](FEATURE_PARITY.md)、[验证记录](TEST_REPORT.md)。执行 `git status --short`，先弄清本地正在修改的文件。
2. 在根目录运行 `bash Scripts/CheckMac.sh`。它会编译应用及宿主测试，运行离线核心与无窗口播放检查。改动缓冲或选源时，再运行 `python3 Scripts/VerifyMacRecovery.py`。详见[后台验证](DEVELOPMENT.md#日常后台检查)。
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

## 本轮变更与下一轮建议

无窗口验收现已接入[桌面核心逻辑](Core/Sources/KazumiCore/Desktop)与[播放会话检查](Scripts/VerifyMacPlayback.swift)。翻页、详情分栏、按键、返回、重复关闭、取消退出、换源后画面与续播的结果见[本轮测试](TEST_REPORT.md)。试播比较默认关闭，开关在“设置 → 视频源规则”。请保留现有首页、续看和详情组件。界面截图来自较早的实窗版本。

1. **在独占测试环境回归桌面操作**。对最终发布版本复测 760、1180、1600 点窗口，特别是弹窗关闭后 ⌘[、在输入框按空格、鼠标翻页后返回和 F → Esc。上轮组合测试受焦点和系统提示影响，不能按全部通过计。不要在使用者的桌面反复重跑，也无需授予第三方输入法权限。
2. **核对实际换线表现**。以有权使用的长视频检查分片长度差异、字幕和多音轨，重点验证暂停后试播不会重新起播、切线不抬高后台播放窗。保留默认不增加流量的选项。将本轮独立验证的备用源失效和手动暂停场景纳入常规回归，继续覆盖同集不同剪辑和有声轨的同步。
3. **补齐硬件和服务验证**。在 Intel Mac、画中画、实际投放设备、已授权的真实账号与 WebDAV 测试目录中分别检验。用备份副本检查升级，不直接操作正式资料。
4. **发行准备**。准备好合法签名身份后再执行 Developer ID 签名与公证。当前脚本只制作临时签名包。完整方法见[开发和发布](DEVELOPMENT.md)。

每次交接写清版本、环境、通过与跳过项、已知问题、发布标签和校验结果。不要把用户目录、测试日志、访问令牌、签名证书或站点运行数据提交到仓库。
