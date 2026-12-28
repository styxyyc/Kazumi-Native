# Windows 11 适配与跨端差异

对照 [macOS 0.2.2](https://github.com/styxyyc/Kazumi-Native/blob/89caa901c2b876e3f76fd20ceb3d924209bebebe/使用说明.md)、[iOS / iPadOS 0.2.2](https://github.com/styxyyc/Kazumi-Native/blob/68e858d62e478cbcd3a22b2b20c5e82229b90bf0/使用说明.md) 和 [Windows 0.6.1](https://github.com/styxyyc/Kazumi-Native/tree/9d2230a448a46ef8bc559a9341c92161a08a2d38)。本次按使用说明、变更记录和 Windows 实现比对，未在 Apple 设备上逐项操作。

## 0.7.0 窗口适配

- 主窗和内嵌设置共用标题栏按钮，使用 [Windows 贴靠布局的命中规则](https://learn.microsoft.com/en-us/windows/apps/desktop/modernize/ui/apply-snap-layout-menu)。在 Windows 11 上最大化按钮返回 HTMAXBUTTON，空白标题栏返回 HTCAPTION，交互控件及窗口边缘保留原有行为。播放器的按钮在单独的视频控制层中，保留播放器自己的最大化操作。
- Windows 11 使用 [DWM 窗口圆角](https://learn.microsoft.com/en-us/windows/apps/desktop/modernize/ui/apply-rounded-corners)。播放全屏时关闭外角。侧栏始终贴边，Windows 10 不模拟外窗圆角。
- Windows 11 build 22621 起可在「设置 → 通用」选择侧栏[系统背景](https://learn.microsoft.com/en-us/windows/win32/api/dwmapi/ne-dwmapi-dwm_systembackdrop_type)。关闭透明效果、高对比度、远程会话或接口不可用时回退到实色。播放器保留黑底。
- 已在 Windows 10 上验证窗口消息和回退逻辑。需在 Windows 11 真机核对窗口拖动、系统菜单、贴靠和实际外观。

## 0.7.1 输入与多屏

主窗口按 Ctrl + Shift + P 打开快速命令。播放时支持[触屏操作](PLAYER.md#触屏播放)。迷你窗口在[显示器工作区](https://learn.microsoft.com/en-us/windows/win32/api/winuser/ns-winuser-monitorinfo)内定位，允许显示器位于主屏左侧或上方。位置使用桌面像素，尺寸按[窗口 DPI](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-getdpiforwindow)换算。配置改变后重新检查标题栏能否拖动。

## 1.0.5 选源与画质

播放器右上角的[切换来源](screenshots/windows-source-switch.png)保留当前画面，检测到可播放的备选后逐条加入。详情页提供[同样的简洁列表](screenshots/windows-source-list.png)。实际视频像素与窗口的物理像素比较后显示放大倍数。多屏缩放和 Windows 11 的独立实机验证仍待完成。

## 1.0.4 任务栏与应用图标

任务栏和开始菜单显示透明播放键与 K 形折影。[浅色和深色对比](screenshots/windows-taskbar.png)按各自像素尺寸绘制。主窗口侧栏保留 32 个逻辑像素的布局，安装向导、播放器和主窗口共用同一套轮廓。应用不修改任务栏尺寸或系统图标缓存。

## 1.0.3 连续缩放与播放器边缘

播放画面铺满客户区，去除固定的黑色内边距。视频控件上层会把四边、四角的拖动交给系统窗口。窗口大小改变时保留视频输出和当前主页面，拖动结束后再调整页面布局。窗口阴影与外轮廓继续交由系统处理。视频与窗口宽高比不同时，保留比例仍可能产生上下或左右留黑。

主窗口的侧栏标志按 32 个逻辑像素布局，窄侧栏留出两侧间距。任务栏、快捷方式和播放器用同一套多尺寸图标，按 Windows 分配的显示空间取用。应用不改变系统任务栏、显示缩放或全局图标缓存。

在 Windows 10 x64 测试了主窗口、检查线路和播放中三种状态。Windows 11 的实际显卡合成、贴靠与多屏切换仍需实机确认。

## 1.0.2 设置与窗口

[设置](screenshots/windows-settingsLight.png)复用主窗当前的显示器、大小、缩放与贴靠位置。点击返回或按 Esc 逐层退出。切换分类、收起侧栏和使用应用内弹窗时保留当前窗口。Windows 10 使用直角贴边导航，Windows 11 的窗口外角与贴靠菜单由系统处理。

主窗口与播放器通过 [WPF WindowChrome](https://learn.microsoft.com/dotnet/api/system.windows.shell.windowchrome.glassframethickness) 保留系统边框和阴影。安装向导通过 [DWM](https://learn.microsoft.com/windows/win32/api/dwmapi/nf-dwmapi-dwmextendframeintoclientarea) 扩展一圈边框。系统控制阴影强度，应用不会更改 Windows 的视觉效果设置。Windows 10 在普通窗口外沿补一条物理像素宽的线，最大化和全屏时隐藏。Windows 11 正常模式保留系统轮廓，高对比度下使用系统文字色。

安装向导用不透明像素绘制最外一圈，避免浅色模式的轮廓消失或深色模式出现白线。参阅 [Microsoft 关于 GDI 位图 Alpha 通道的说明](https://devblogs.microsoft.com/oldnewthing/20210915-00/?p=105687)。

[浅色窗口边缘](screenshots/windows-edge-light.png) · [深色窗口边缘](screenshots/windows-edge-dark.png)

## 安装与状态

[安装版和便携版](UPDATES.md)共用同一套 Windows 10 / 11 客户端。新装推荐 MSI，可选目录。升级时会保留当前安装方式和位置。安装向导跟随 Windows 浅深色，Windows 10 使用直角窗口，Windows 11 由系统处理外角。打开「设置 → 关于 Kazumi」可核对系统版本、主窗口缩放比例和侧栏背景。关闭系统透明、高对比度、远程桌面或接口不可用时会显示实色回退原因。该信息反映系统接口和应用设置，实际合成效果仍需肉眼确认。

[Windows 10 上的窗口与显示状态](screenshots/windows-about.png)

## 跨端操作差异

| 对照端 | 操作 | Windows 当前行为及建议 |
| --- | --- | --- |
| 两端 | 导入时复制到媒体库 | 0.9.0 支持[可选副本和字幕](LIBRARY.md#导入与补集)、空间预估、重新定位和移除副本，默认引用原文件。 |
| 两端 | 在续播位置比较候选线路 | 0.8.0 自动匹配时按续播点试播，无法定位或片长不匹配时不作为成功样本。 |
| 两端 | 画中画期间禁止自动接管 | 0.8.0 进入迷你置顶或最小化立即取消，恢复窗口后重新统计卡顿。 |
| Mac | 手动指定线路和已保存直链免试播 | 0.8.0 仅对自动匹配且集号明确的规则试播，旧绑定按手选保护。 |
| Mac | 菜单栏命令 | 0.7.1 已提供快速命令，兼顾名称和快捷键。Ctrl + H 直接打开历史。 |
| iOS / iPadOS | 触屏播放手势 | 0.7.1 加入分区双击跳转、横滑进度、长按加速和双指切换画幅，实体屏待验证。保留鼠标双击全屏与右 Shift 加速。 |
| iOS / iPadOS | 系统管理下载 | 0.9.0 支持 [Windows BITS](SYNC.md#选择-windows-后台传输)，限一个公开 MP4。跨进程接续已测，睡眠和长时间断网待验证。 |
| iOS / iPadOS | 后台音频独立开关 | 0.8.0 最小化可继续播放或暂停，独立于系统媒体控制和标题隐私。 |
| iOS / iPadOS | 本地视频投到电视 | 0.9.0 通过 [DLNA](ADVANCED.md#dlna-投屏) 临时共享单个本机 MP4，支持定位和停止共享。电视兼容性待联调，未实现 AirPlay。 |

以上为 9 组跟踪项，9 组均有可操作的 Windows 方案，包含平台替代与行为差异，和下表有交叉，不累加。移动端的旋转锁定和系统签名流程不列为桌面缺陷。

## 原 76 项的复核结果

[完整状态和每项边界](STATUS.md)沿用同一编号。54 项可用，余下 22 项分为两类。

| 状态 | 编号 | 范围 |
| --- | --- | --- |
| 有限支持，13 项 | 05、06、28、29、30、32、35、46、48、59、60、67、74 | 规则与网页解析、预览、画质、增强、画中画、字幕、以图搜番、提醒、离线回放与队列、桌面交互、代理与图片加速 |
| 待联调，9 项 | 16、39、62、63、64、65、70、71、72 | TMDB、在线弹幕、Apple 备份往返、WebDAV、Bangumi 导入与写回、mpv、电视、跨设备一起看 |

## Windows 11 开发顺序

继续在 windows 分支共用 C#、WPF、LibVLC 和现有 x64 更新渠道。先按系统能力适配，保留 Windows 10 的贴边直角侧栏。窗口外角交给系统，内部选中项继续使用小圆角。使用本地副本或未完成系统任务时才写入受保护的新格式。

1. **窗口与布局**。先检查主窗在媒体库和设置中共用的标题栏，再检查播放器的自定义标题栏。补齐最大化按钮悬停贴靠布局、拖动还原、系统菜单和双击。系统材质不可用、禁用透明或高对比度时使用纯色背景。
2. **播放一致性**。优先处理续播点试播、手选来源保护、迷你窗口取消。复核触屏手势和集中命令入口，检查输入框、弹窗及读屏焦点。
3. **媒体与设备**。增加可选副本和重连，再推进后台传输与本机投送。用合成媒体验证删除副本不会影响原件。账号写入和电视投送仅在获授权的测试环境复核。

## 验收

在 Windows 11 x64 的交互桌面运行 `./verify-windows11.ps1`，可附加 `-Online` 检查公开目录与更新。附加 `-Stress` 检查大型媒体库，`-Background` 运行 BITS 回环测试，`-Installer` 生成发行包并测试安装和卸载。脚本只执行自动测试。当前机器为 Windows 10 build 19045，尚无 Windows 11 实机通过记录。

- [ ] 分别在 100%、125%、150%、200% 缩放和混合缩放双屏下，检查 760 × 520 主窗、设置、迷你窗、全屏往返和字幕对齐。
- [ ] 悬停最大化按钮、Win + Z、键盘贴靠及跨屏拖动，检查命中区域和还原后的窗口位置。
- [ ] 浅色、深色、高对比度、关闭透明、读屏和纯键盘操作，核对焦点、对比度与边缘。
- [ ] 睡眠唤醒、切换音频输出和显示器，检查播放进度、媒体键、下载恢复和退出保存。
- [x] 在 Windows 10 回归贴边直角侧栏及播放，核对同一 ZIP 的升级、回退和预发行版过滤。
