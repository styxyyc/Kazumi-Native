<p align="center">
  <img src="AppScope/resources/base/media/app_icon.png" width="96" alt="Kazumi 图标">
</p>
<h1 align="center">Kazumi Native · HarmonyOS</h1>
<p align="center">
  在手机上找番，在平板上看剧。收藏、追番、分集进度都留在本机。
</p>
<p align="center">
  <strong><a href="https://github.com/styxyyc/Kazumi-Native/releases/download/harmonyos-v0.1.4/Kazumi-HarmonyOS-0.1.4-release-unsigned.hap">下载 0.1.4 未签名 HAP</a></strong>　·　
  <a href="https://github.com/styxyyc/Kazumi-Native/releases/download/harmonyos-v0.1.4/Kazumi-HarmonyOS-0.1.4-release-unsigned.hap.sha256">SHA-256</a>　·　
  <a href="https://github.com/styxyyc/Kazumi-Native/releases/tag/harmonyos-v0.1.4">发布说明</a>
</p>
<p align="center">
  <a href="docs/SOURCES.md">配置视频源</a>　·　
  <a href="docs/IOS.md">与 iOS 的差异</a>　·　
  <a href="docs/TEST_REPORT.md">验收记录</a>　·　
  <a href="NOTICE.md">许可与归属</a>
</p>

**这是供自行签名测试的预览版。** 手机和平板共用一个 HAP。安装前请使用与应用匹配的证书和签名配置。已完成主机测试与 SDK 界面预览，真机安装与播放仍待验证。

<p align="center">
  <img src="docs/screenshots/Phone-Home-014.jpg" width="31%" alt="浅色首页、推荐和今日放送">
  <img src="docs/screenshots/Phone-Detail.jpg" width="31%" alt="详情、播放按钮和剧集列表">
  <img src="docs/screenshots/Phone-Detail-Dark.jpg" width="31%" alt="同一作品在深色模式下的详情">
</p>

## 从哪里开始

| 我想做什么 | 在 Kazumi 里这样操作 |
| --- | --- |
| 看自己的视频 | 点右上角 **＋ → 选择本地视频**，从系统文件选择器打开一个文件。应用不复制原片。 |
| 打开有权使用的媒体链接 | 点 **＋ → 播放网址**，输入 HTTPS 直链，可填写名称。再次打开同一地址可沿用进度。 |
| 找一部动画 | 在 **搜索 → 在线** 输入中文名、原名、Bangumi 作品链接或 `#400602` 这样的条目编号。也可以浏览首页推荐、今日放送、热门动画、高分佳作和每周时间表。 |
| 留到以后看 | 详情页点爱心收藏到「喜爱」，点「追番」加入追番列表。两者独立，取消其中一项会保留另一项和观看记录。 |
| 给剧集配源 | 在详情页点某集右侧的 **•••**，选择本地文件、HTTPS 直链或已启用的规则。先核对集号，再保存。 |
| 接着上次看 | 首页「继续观看」点封面看详情，点圆形播放键直接续播。媒体库可查看追番、喜爱、已配源和历史。 |

Bangumi 提供作品资料与封面。**应用不附带剧集、测试片或预装站点规则**。第一次选集时，如果还没有来源，可以直接选自己的文件，或打开 **齿轮 → 从规则仓库添加 → 读取**。先核对规则与域名，确认导入后再手动启用。也可以从文件导入、粘贴 JSON 或填写 MacCMS 视频接口地址。可用格式、分集偏移和失效处理详见[视频源指南](docs/SOURCES.md)。

## 向下浏览首页

有进度时先显示「继续观看」，推荐大图下是「今日放送」和「正在追番」。继续向下滑动，选择「热门动画」「近期新番」或「高分佳作」。热门和高分按页追加，近期新番按月选取最多 20 部热门作品，过滤未来日期并按开播日倒序显示。

临近列表末尾自动加载下一批。切换栏目会保留本次首页已有的数据，打开详情再返回可接着浏览。网络错误时列表留在原处，可点底部重试。再点一次「首页」回到顶部，下拉可刷新。

## 平板布局

宽屏时，导航移到顶部中央，左右保留返回与收藏。详情页用两列显示集名与进度，横竖屏根据可用宽度重新排版。设置和选源在居中面板中完成。

[![平板横屏详情，分集列表分成两列](docs/screenshots/Pad-Detail.jpg)](docs/screenshots/Pad-Detail.jpg)

[横屏首页](docs/screenshots/Pad-Home-014.jpg) · [竖屏深色首页](docs/screenshots/Pad-Home-Dark-014.jpg) · [手机搜索](docs/screenshots/Phone-Search.jpg) · [继续观看](docs/screenshots/Phone-Resume.jpg) · [播放与视频源设置](docs/screenshots/Phone-Settings.jpg)

## 播放与续看

[![手机横屏播放器，左下角倍速、中央播放控制、右下角全屏](docs/screenshots/Phone-Player.jpg)](docs/screenshots/Phone-Player.jpg)

- 轻点画面收起或显示控制条。双击中央暂停或继续，双击左右两侧后退或前进 10 秒。可横滑定位，也可以拖动进度条。
- 左下角提供 0.75× 至 2× 六档倍速。播放时长按临时加速到 2×，松开恢复之前的速度。切集沿用本次播放的倍速。
- 右上角可换源。右下角切换横屏全屏。全屏时系统返回先退出全屏，再返回作品详情。
- 开启自动匹配时，规则视频出画后进度停住 5 秒会尝试换源续播。原线路在查找期间恢复时会继续使用。详见[换源条件](docs/SOURCES.md)。
- 每集单独保存进度。切后台或音频受中断时暂停，回到前台后由你恢复。有相邻下一集可播或可自动匹配时，播完倒数 5 秒。可取消或立即播放。播放器中点「选集」可查集号或集名。自动连播可在齿轮中关闭。

首页配图来自 0.1.4，其余配图保留 0.1.0 的界面示例。截图来自华为 SDK Previewer 的隔离回放，使用公开片目快照。预览副本未收录的海报显示占位图。播放器画面使用本项目《暮色湖畔》静帧和模拟进度。正式包使用系统 AVPlayer 和 XComponent，未包含这些预览数据。详见[测试分层和限制](docs/TEST_REPORT.md)。

## 系统与构建信息

应用使用 ArkTS、ArkUI、Stage 模型和系统媒体组件，运行时无需电脑服务。适用于 HarmonyOS 7，编译、目标及最低 SDK 均为 API 26。应用包名 `net.kazumi.harmony`，版本 `0.1.4`，版本号 `5`。

本版支持 XPath、JSON 搜索和分集解析。固定索引的 14 条规则通过[离线样本验证](docs/TEST_REPORT.md)，实际网站可用性与真机播放仍待确认。尚未提供自动测速换线、文件夹批量导入、外接字幕与弹幕、下载、投屏、一起看或跨端同步。切换设备后不会自动出现另一台设备的记录。

## 数据与权限

- `ohos.permission.INTERNET` 用于 Bangumi、宽屏横幅服务 AniList、主动读取的 GitHub 规则仓库、已启用的视频源及媒体请求。服务可用性取决于设备网络。
- `ohos.permission.FILE_ACCESS_PERSIST` 用于尝试长期读取你选取的视频。授权失败、文件被移动或原授权失效时，请重新选择。移除本集来源不会删除原文件。
- 媒体库、规则内容、直链、最近搜索和历史保存在应用沙箱。保存时保留上一份片库用于故障恢复。请勿填入密码或私人令牌。开启自动匹配后，寻找缺失来源或卡顿换源时会向已启用的在线规则发送公开片名或原名。手动搜源使用输入框中的文字。需要打开播放页时，临时 ArkWeb 页面会运行网站脚本，可能访问第三方资源。请仅启用可信且有权使用的来源。

## 在 Windows 构建

已用 PowerShell 7、华为 Command Line Tools `26.0.0.865`、SDK `26.0.0.105 Release`、Hvigor `6.26.9`、工具链自带 Node `24.14.1` 和 JDK 21 验证。把工程放在英文路径下，工具目录中应有 `command-line-tools` 和 JDK 目录，也可以预先设置 `JAVA_HOME`。应用没有额外的三方运行库。

```powershell
git clone --branch harmonyos --single-branch https://github.com/styxyyc/Kazumi-Native.git Kazumi-HarmonyOS
Set-Location Kazumi-HarmonyOS
$env:KAZUMI_TOOL_ROOT = 'D:\HarmonyTools'
pwsh -NoProfile -File .\tools\Test.ps1
pwsh -NoProfile -File .\tools\Build.ps1 -Mode release -Clean
pwsh -NoProfile -File .\tools\Verify.ps1
```

将 `D:\HarmonyTools` 换成本机工具链的父目录。需要重建本次发布时，检出 `harmonyos-v0.1.4` 标签。构建脚本将缓存放在 `.local` 中，SDK 路径含中文时会在其中创建目录联接。请勿沿联接清理已安装的工具链。

生成的文件位于 `dist/Kazumi-HarmonyOS-0.1.4-release-unsigned.hap` 及同名 `.hap.sha256`。验证脚本核对包名、版本、API、设备类型、权限、内容清单和签名块。可选的 `tools/Preview.ps1 -Device Phone` 或 `-Device Tablet` 会用 SDK 预览编译入口，详见[验收记录](docs/TEST_REPORT.md)。

## 更多平台与许可

[iPhone 与 iPad](https://github.com/styxyyc/Kazumi-Native/tree/main) · [macOS](https://github.com/styxyyc/Kazumi-Native/tree/macos) · [Windows](https://github.com/styxyyc/Kazumi-Native/tree/windows) · [Android](https://github.com/styxyyc/Kazumi-Native/tree/android)

非官方实现，© 2026 Kazumi Native 贡献者。程序按 [GNU GPL v3](LICENSE) 分发，相关项目、图标和资料来源见 [NOTICE.md](NOTICE.md)。反馈问题时请移除私人片名、链接、凭据和设备标识。
