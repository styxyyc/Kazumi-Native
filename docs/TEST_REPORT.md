# 0.1.4 验收记录

[下载与校验](https://github.com/styxyyc/Kazumi-Native/releases/tag/harmonyos-v0.1.4) · [返回首页](../README.md)

## 实网首帧

本次通过开发电脑的代理，用相同的公开番名「葬送的芙莉莲」和[固定索引](https://github.com/Predidit/KazumiRules/tree/c825b5b49d1628c4d56687f619da5ce740a17cae)做一次搜索和首集抽测。复用工程的规则解析代码，HTML 使用桌面浏览器运行本地解析页。找到多个线路时，测试脚本取第一条明确标作第 1 集的记录。应用遇到多条同集线路仍需手选。

| 结果 | 规则 | 检查范围 |
| --- | --- | --- |
| 主机解出首帧 | cyfz、lzizy、giriGiriLove | 两条 HLS 读取起始分段。一条 MP4 的索引在尾部，仅读开头失败，按 Range 读取首尾各 1 MiB 后成功。三条均另行通过媒体头检查。 |
| 找到首集网页 | 7sefun、DM84、moonci | 页面可取回，未在鸿蒙 ArkWeb 确认可播放地址。 |
| 无匹配 | AGE、LMM、mifun | 当前关键词的搜索没有解析出命中。 |
| 请求受限 | Fantuan、dalvdm、mutefun、xzh | 搜索返回 HTTP 403，未继续访问。 |
| 搜索超时 | zakoway | 本次未获得响应。 |

主机仅用 FFmpeg 在内存里验证首个视频帧，未检验正片内容、声音、后续分段或整集稳定性。结果与时间、网络和关键词有关，不代表长期可用率。另用项目静音样片验证 HTTP 206 和 200 两条路径，前 512 KiB 与完整文件解出的首帧一致。

## 弱网与连续加载

- [新增测试](../tests/discovery.test.cjs)中的本地 HTTP 服务模拟慢响应、返回 200 的错误网页和可用清单。30 轮中 20 轮选择有效的同集候选，10 轮主动取消后无误切。另测挂起请求与失败响应不阻塞其他候选。播放器事件使用替身，未做真机无线网络限速试验。
- 真实片目响应回放得到热门 3 页 72 个不同条目、高分 2 页 48 个不同条目。近期新番回放三个自然月，按月得到 17、20、20 项。另测刷新后的过期响应、重复触底、失败重试及跨年日期。
- 华为 SDK 隔离预览回放了手机连续上滑到第二页、切换栏目、再点首页回顶部，以及平板横屏和竖屏深色布局。预览数据来自本机快照，未随 HAP 打包。
- 主机 63 项测试通过，Release 构建和未签名验包通过。未连接鸿蒙真机，尚需检查安装、系统解码、播放页动态取流、弱网切换耗时与续播误差。

## 0.1.3 历史验收记录

[下载与校验](https://github.com/styxyyc/Kazumi-Native/releases/tag/harmonyos-v0.1.3) · [规则说明](SOURCES.md) · [播放器对照](IOS.md)

**14/14 表示固定规则配置和离线样本通过。** 测试读取 [KazumiRules c825b5b](https://github.com/Predidit/KazumiRules/tree/c825b5b49d1628c4d56687f619da5ce740a17cae) 的公开 JSON。没有用第三方站点的实际视频进行播放测试。

| 搜索与分集 | 已核对规则 | 通过 |
| --- | --- | --- |
| XPath → XPath | 7sefun、AGE、DM84、Fantuan、LMM、mifun、mutefun、xzh | 8/8 |
| JSON → XPath | dalvdm、moonci | 2/2 |
| JSON → JSON | cyfz、giriGiriLove、lzizy、zakoway | 4/4 |

[专项脚本](../tests/active-rules.cjs)使用自制的 HTML 和 JSON 响应，验证关键词、匹配、线路数、前两集编号、第 2 集绑定和最终直链或播放页模板。桌面 Edge 无头模式运行包内同一份 DOMParser 和 XPath 代码，播放页返回的最终视频地址采用测试替身。可将工具链的 TypeScript 模块路径设为环境变量 `KAZUMI_TYPESCRIPT`，从项目根目录执行 `node tests/active-rules.cjs <规则仓库目录> <Edge可执行文件路径>`。

57 项主机测试通过。Release 构建和未签名验包通过，包内 8 项文件，校验脚本额外比对本地解析页 SHA-256。未连接设备。真机 ArkWeb 取流、播放器出画和声音、弱网恢复仍待验证。

## 0.1.2 历史验收记录

[下载与校验](https://github.com/styxyyc/Kazumi-Native/releases/tag/harmonyos-v0.1.2)

- 主机自动测试 54 项通过，覆盖卡顿计时、暂停、后台、拖动、恢复取消、备用地址去重、跨来源同集匹配、同源集号偏移、MacCMS 和直链解析。
- GitHub 规则索引读取 14 条，3 条符合导入格式，0 条读取失败。用自制 JSON 响应验证这 3 条规则的搜索、分集字段和直链解析。未访问这些视频站验证实际播放。
- Release 构建及未签名验包通过。没有已连接设备，播放器事件使用替身，真实设备解码、弱网换线和实际续播误差待测。

## 0.1.1 历史验收记录

[未签名 HAP](https://github.com/styxyyc/Kazumi-Native/releases/download/harmonyos-v0.1.1/Kazumi-HarmonyOS-0.1.1-release-unsigned.hap) · [校验文件](https://github.com/styxyyc/Kazumi-Native/releases/download/harmonyos-v0.1.1/Kazumi-HarmonyOS-0.1.1-release-unsigned.hap.sha256)

主机测试 48 项通过。新增条目链接及编号、本机搜索、原名匹配与缺号、无绑定连播条件、首帧失败回调与后台保护。系统播放事件使用替身。Release 构建和未签名验包通过。未连接设备，选集面板、跨来源重试、真实声音画面和连播尚待实机验收。

## 0.1.0 历史验收记录

2026 年 12 月 28 日 · [未签名 HAP](https://github.com/styxyyc/Kazumi-Native/releases/download/harmonyos-v0.1.0/Kazumi-HarmonyOS-0.1.0-release-unsigned.hap) · [校验文件](https://github.com/styxyyc/Kazumi-Native/releases/download/harmonyos-v0.1.0/Kazumi-HarmonyOS-0.1.0-release-unsigned.hap.sha256) · [iOS 对照](IOS.md)

## 交付结论

**适合自行签名后开展实机测试。** 已验证主机规则解析、持久化、部分真实服务、播放器状态处理、ArkUI 预览与打包。没有已连接设备或已创建的模拟器，尚未在真机上实测安装、出画、声音、切后台和旋转。

| 层级 | 结果 | 覆盖范围 |
| --- | --- | --- |
| 主机自动测试 | 43 通过，0 失败，0 跳过 | 使用 Hvigor 附带的 TypeScript 编译器装入工程的非 UI ArkTS 逻辑。文件操作映射到临时目录，媒体事件及部分网络响应使用替身。 |
| 主机公开接口 | 已取回并解析 | 通过开发电脑已有的网络代理请求 Bangumi 日历 7 天、热门 24 项、评分列表 20 项。搜索「葬送的芙莉莲」得到 5 个候选，条目 400602 含 28 集正片。AniList 可取回对应横幅信息。设备网络独立于主机。 |
| 主机规则仓库 | 14 条已检查，1 条格式兼容，0 条读取失败 | [KazumiRules 对照版本](https://github.com/Predidit/KazumiRules/tree/c825b5b49d1628c4d56687f619da5ce740a17cae)。只读 GitHub 规则元数据和 JSON。第三方视频站的搜索、播放及稳定性未做实网验收。 |
| 真实授权片段 | 主机解析、取回、解码通过 | 输入本项目的静音 MP4 地址，走本地索引、片名匹配、分集绑定与地址重新解析。HTTP Range 返回 206，完整响应 200。详见下文。 |
| 华为 SDK Previewer | 页面与交互已检查 | 正式编译入口可加载。预览器中未取得有效的应用沙箱，显示存储提示，未在采集窗口内获得网络片目。完整页面与点击回放使用单独的调试副本。 |
| 模拟器 | 未测 | `Emulator.exe -list` 返回 `[Empty]`，没有已配置实例。 |
| 真机 | 未测 | `hdc list targets` 返回 `[Empty]`。未进行签名、安装和原生 AVPlayer 解码测试。 |
| Release HAP | 构建与验包通过 | 原工程与独立空目录均可构建。7 个内部文件的长度及 SHA-256 逐项一致，包含 `ets/modules.abc`。 |

## 核心验收场景

| 操作 | 已有证据 | 仍需在设备确认 |
| --- | --- | --- |
| 搜索、进详情、点爱心、选第 2 集 | SDK 点击回放，搜索结果和详情采用公开数据快照。喜爱、追番与取消操作另有主机测试。 | 实际设备网络、键盘及手势区域 |
| 自动或手动配源 | 唯一标题、重复编号、缺集、预告、错误线路、1 对 13 的偏移、过期 URL 刷新、停用和移除规则均有测试。隔离回放核对导入、默认停用、启用、选源和确认。 | 已获授权站点真实返回的编码、请求头及清单 |
| 第 2 集拖到约 01:20，暂停、切换全屏状态后退出 | SDK 模拟播放回放在首页显示[第 2 集 · 01:20](screenshots/Phone-Resume.jpg)。主机还模拟了旋转换表面、定位中切后台和暂停状态恢复。 | 系统强制转向、屏幕安全区、返回手势与硬件出画 |
| 退出进程、恢复第 2 集，再看第 1 集 | 第一个 Node 进程按真实存储逻辑写入 80,000 毫秒并结束。第二个进程从磁盘恢复第 2 集并重新解析对应地址，保存第 1 集的 2,750 毫秒。父进程独立读盘，确认喜爱、绑定及两集时间保留。 | 在设备上结束应用进程，再从首页实际起播 |
| 断网、失效链接、快速换集 | 主机模拟网络失败、过期 URL、晚到的旧播放器事件、旧画面释放与新播放器创建重叠。预览检查错误提示、重试、手动换源入口。 | 中途断开真实网络，确认超时和恢复体验 |
| 手势、速度与后台 | 预览回放覆盖轻点显隐、双击中央和右侧、横滑、拖动、暂停、切集、1.5× 长按到 2× 后恢复。模拟音频中断与后台不强制复播。 | 有声视频下的音频焦点、来电、蓝牙、重复发声及真实倍速 |
| 本地文件与片库 | 主机覆盖 UTF-8、写入中断、短写、损坏回退、缓存隔离及文件描述符释放。 | 系统选择器、临时授权和跨重启长期读取 |

### 媒体探测

使用仓库已有的[《暮色湖畔》静音片段](https://github.com/styxyyc/Kazumi-Native/blob/7633653d235522a36d50de9b00715af31bb9a9ee/src/Kazumi/Assets/Dusk.mp4)作为外部输入。主机获取 2,186,718 字节，与原片 SHA-256 `0c3d271303b98d7beb703d7d3acf6d617bc4625f935066467328372449f0e167` 一致。FFmpeg 可完整解码 H.264 High、1280 × 720、24 fps、40 秒的原片。另在临时目录循环拼接成 120 秒视频，确认 80 秒位置可解码。未使用或打包第三方剧集。

主机解码证据限于该文件和 FFmpeg。系统 AVPlayer 的真机首帧、HLS、拖动位置、音轨和请求头仍需分别验证。

### 界面检查

| 模板 | SDK 分辨率与预览密度 | 检查内容 |
| --- | --- | --- |
| 手机 | 1308 × 2880，横屏反向，480 dpi | [首页](screenshots/Phone-Home.jpg)、[搜索](screenshots/Phone-Search.jpg)、[浅色详情](screenshots/Phone-Detail.jpg)、[深色详情](screenshots/Phone-Detail-Dark.jpg)、[横屏控制条](screenshots/Phone-Player.jpg)、[设置](screenshots/Phone-Settings.jpg) |
| 平板 | 2800 × 1840，竖屏反向，320 dpi | [横屏首页](screenshots/Pad-Home.jpg)、[双列详情](screenshots/Pad-Detail.jpg)、[竖屏深色首页](screenshots/Pad-Home-Portrait-Dark.jpg)、居中选源面板 |

表中的分辨率和密度均为 SDK 预览参数。SDK 无法覆盖挖孔、状态栏、系统手势区、软键盘与真实窗口方向变化。界面截图中的封面、资料、规则应答和静帧在独立调试目录回放。该目录不随代码或 HAP 发布。

## 构建与校验

- 以 [README 的构建命令](../README.md#在-windows-构建)为准。工具链为 Command Line Tools 26.0.0.865、HarmonyOS SDK 26.0.0.105 Release、Hvigor 6.26.9、Node 24.14.1 和 JDK 21，API 26。参见[华为 SDK 版本说明](https://developer.huawei.com/consumer/en/doc/harmonyos-releases/sdk-version-percentage)和 [AVPlayer 接口](https://developer.huawei.com/consumer/cn/doc/harmonyOS-references/arkts-apis-media-avplayer/)。
- 构建保留 6 处媒体和音频接口系统能力告警。工程包含运行时能力判断及失败恢复，实际设备的媒体能力仍待验证。未配置签名，Hvigor 的缺少签名配置提示符合预期。
- `tools/Verify.ps1` 读取 HAP 的 7 项清单，核对 `net.kazumi.harmony`、`0.1.0 (1)`、API 26、Release、手机和平板、两项权限和唯一入口。检查字节码包含系统播放器路径，未发现已知测试标记。华为 `hap-sign-tool verify-app` 明确返回 `No Hap Signing Block before ZIP Central Directory`，确认包内没有签名块。
- HAP 中的 ZIP 时间戳会随构建改变。校验下载文件时请使用本次发布的整包哈希。原工程和干净目录两份包的字节码 SHA-256 均为 `e60e734e90af1bd598bcb6b22a739bf4e743611da0c1e91da8b78b88ab6b1819`。

| 发布文件 | 字节数 | SHA-256 |
| --- | ---: | --- |
| `Kazumi-HarmonyOS-0.1.0-release-unsigned.hap` | 471,613 | `9b661840ab108aecb983f37a86ab4c10d6005faa7dbac3bf6bb148a356a5f84d` |

完成构建并设置 `KAZUMI_TOOL_ROOT` 后，可按需复核正式入口和规则仓库。

```powershell
pwsh -NoProfile -File .\tools\Preview.ps1 -Device Phone -Name Home
pwsh -NoProfile -File .\tools\Preview.ps1 -Device Tablet -Dark -Name PadDark
$cli = Join-Path $env:KAZUMI_TOOL_ROOT 'command-line-tools'
$env:KAZUMI_TYPESCRIPT = Join-Path $cli 'hvigor/hvigor/node_modules/typescript'
& "$cli/tool/node/node.exe" --use-env-proxy --use-system-ca tests/repository-probe.cjs
```

前两条命令加载编译产物，可在 `.local/frames` 查看入口画面，不会自动生成使用快照的文档截图。最后一条只读公开规则 JSON，需要能访问 GitHub，结果随上游变更。默认主机测试不联网。

## 真机复测顺序

请记录系统版本、方向、来源类型和实际恢复时间。先签名安装，再依次操作。

1. 搜索有两集以上的作品，收藏后切到媒体库核对。为前两集分别准备有声、超过两分钟、允许使用的文件或 HTTPS 媒体。
2. 播放第 2 集，拖到 01:20 左右，进入横屏全屏。用系统返回退出全屏，暂停再返回详情，结束应用进程。
3. 重启后从「继续观看」点播放，记录集号和第一帧时间。切到第 1 集，再退回详情，核对两集各自的进度。
4. 快速切集、长按加速、切后台和恢复，观察是否重叠出声。断网并换成无效链接，验证可原地重试或手动选源。
5. 核对手机打孔区、手势条和键盘避让，平板横竖屏导航、双列列表和弹层。再次启动检查文件授权及媒体库。
