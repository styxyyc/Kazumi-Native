# 继续开发交接 · Kazumi for Mac

**当前 Mac 公开版为 0.2.4（构建 7），2026-12-28。** [源码标签](https://github.com/styxyyc/Kazumi-Native/tree/macos-v0.2.4) · [统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.2.3) · [应用与源码的 SHA-256](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.2.3/Kazumi-macOS-0.2.4-SHA256SUMS.txt)。开发前读[本轮测试](TEST_REPORT.md#024-发布版--构建-7)、[使用说明](使用说明.md#跨设备同步追番)和[联网说明](Documentation/Privacy.md)。本版保留原应用标识、沙盒和临时签名。未使用个人证书或 Apple 公证。

## 0.2.4 的改动与复核

1. [Bangumi 双向追番](Kazumi/Services/BangumiSync.swift)默认关闭。账号通过 Integrations 接入，同步记录按媒体库路径和账号 ID 隔离。先核对[状态合并](Core/Sources/KazumiCore/Library/TrackingJournal.swift)、[请求格式](Core/Tests/KazumiCoreTests/TrackingTests.swift)和[双端模拟](Scripts/VerifyMacTracking.swift)。线上取消需要用户在 Bangumi 操作。本机取消不能改写为抛弃。后续如有专用测试账号，复测隐私、普通分集集号和授权失效。不要自动使用已登录用户的令牌。
2. [栏目调整](KazumiMac/MacHomeOrderTable.swift)分开原生拖动和按钮命中。视觉上方与下方对应插入间隙。最新动画只有在最后显示时才使用底部连续网格。以后在独占桌面复测滚动到列表边沿和两个窗口同时修改顺序。
3. [自动换源](Kazumi/Playback/PlaybackSession.swift)沿用同集校验、AVPlayer 解码层接管和旧源恢复取消。起播比较默认关闭，卡顿恢复默认开启。旧版主动关闭过合并开关时沿用关闭状态。核对[本机回环测试](Scripts/VerifyMacRecovery.py)和播放选项的独立开关。
4. [启动动效](Kazumi/Components/KazumiLaunchMark.swift)使用原图标的折纸轮廓和左侧交点。浅色仅保留自然阴影，深色保留辉光。不要在交点添加闪白、另开启动窗或等待目录请求。用 [后台检查](DEVELOPMENT.md#日常后台检查)可导出预览。

## 0.2.3 的改动与复核

1. 首页沿用原有片架，末尾出现最新动画。目录请求按原始行推进，[浏览状态](KazumiMac/MacCatalogGrid.swift)和[首屏快照](Kazumi/Services/Discovery.swift)分开。不同平台保持首播、热门和排名口径一致。联合工程另保留移动端条件分支，不要整份覆盖。
2. [设置与启动](KazumiMac/MacAppIcon.swift)复用四款自有图标。默认暖霞琥珀，切换使用程序坞运行时接口，应用包保持原样。浅色和深色资源在 [Icons](KazumiMac/Icons) 中，导出自原图标的 macOS 26 图层。离屏绘制验证在[浏览回归](Scripts/VerifyMacBrowsing.swift)。
3. [一键安装](KazumiMac/MacRuleSetup.swift)只补齐当前仓库的缺项。[逐条安装](KazumiMac/MacRuleBrowser.swift)可切换当前仓库与四条随附的 MIT 规则。离线安装与联网检测分开。新规则只在用户选择后写入，已装同名项保持原样。更新前按[构建指南](DEVELOPMENT.md#日常后台检查)核对来源和许可。禁止打包个人规则库、账号、站点响应和媒体地址。
4. 在空闲的独占测试桌面上，检查冷启动与再次打开主窗、程序坞切图标、侧栏按钮和首次选源。用触控板连续滚动、缩放、进入详情后返回，核对原位置与悬停播放命中范围。此前的实窗截图仅作对照。本轮没有在使用中的桌面上执行这些操作。

## 跨平台发布约定

- Mac 从 [macos](https://github.com/styxyyc/Kazumi-Native/tree/macos) 分支继续，当前版本标签为 `macos-v0.2.4`。上一公开版是 [0.2.2](https://github.com/styxyyc/Kazumi-Native/tree/macos-v0.2.2)，中间的 Mac 0.2.3 仅作开发验证。
- 本轮与 iOS / iPadOS 0.2.3（构建 5）共用 [v0.2.3 发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.2.3)。保留移动版的 `v0.2.3` 标签与原 IPA。GitHub 自动生成的源码属于移动版，Mac 用户请选择 [Kazumi-macOS-0.2.4-Source.zip](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.2.3/Kazumi-macOS-0.2.4-Source.zip)。
- 更新发布页前重新读取各平台版本、附件和摘要。只添加当前平台的文件，保留其他平台的下载、安装方法和验证范围。仓库 [main](https://github.com/styxyyc/Kazumi-Native/tree/main) 上的下载入口只改涉及 Mac 的段落。
- 移动端 0.2.3 仍采用用户主动导入与提交 Bangumi 收藏的方式，不要将本轮双端模拟写成移动端自动同步验收。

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

无窗口验收现已接入[桌面核心逻辑](Core/Sources/KazumiCore/Desktop)与[播放会话检查](Scripts/VerifyMacPlayback.swift)。翻页、详情分栏、按键、返回、重复关闭、取消退出、换源后画面与续播的结果见[本轮测试](TEST_REPORT.md)。起播比较默认关闭，卡顿恢复在自动匹配时默认开启。两个开关都在“设置 → 视频源规则”。请保留现有首页、续看和详情组件。界面截图来自较早的实窗版本。

1. **在独占测试环境回归桌面操作**。对最终发布版本复测 760、1180、1600 点窗口，特别是弹窗关闭后 ⌘[、在输入框按空格、鼠标翻页后返回和 F → Esc。上轮组合测试受焦点和系统提示影响，不能按全部通过计。不要在使用者的桌面反复重跑，也无需授予第三方输入法权限。
2. **核对实际换线表现**。以有权使用的长视频检查分片长度差异、字幕和多音轨。卡顿恢复与开播比较独立可关，继续检查暂停后试播不会重新起播、切线不抬高后台播放窗，以及同集不同剪辑和有声轨的同步。
3. **补齐硬件和服务验证**。在 Intel Mac、画中画、实际投放设备、已授权的真实账号与 WebDAV 测试目录中分别检验。用备份副本检查升级，不直接操作正式资料。
4. **发行准备**。准备好合法签名身份后再执行 Developer ID 签名与公证。当前脚本只制作临时签名包。完整方法见[开发和发布](DEVELOPMENT.md)。

每次交接写清版本、环境、通过与跳过项、已知问题、发布标签和校验结果。不要把用户目录、测试日志、访问令牌、签名证书或站点运行数据提交到仓库。
