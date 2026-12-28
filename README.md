# Kazumi for Android 0.5.5

Android 14（API 34）及以上的手机。使用 Kotlin、Jetpack Compose、Media3 和系统文件选择器。源码在 `android` 分支，其他平台独立维护。

[下载 APK](https://github.com/styxyyc/Kazumi-Native/releases/download/android-v0.5.5/Kazumi-Android-0.5.5.apk) · [版本与校验值](https://github.com/styxyyc/Kazumi-Native/releases/tag/android-v0.5.5) · [验收记录](docs/ACCEPTANCE-055.md) · [路线与进度](docs/ROADMAP.md)

<p align="center">
  <img src="https://raw.githubusercontent.com/styxyyc/Kazumi-Native/android-v0.5.5/docs/screenshots/live52.png" width="31%" alt="首页" />
  <img src="https://raw.githubusercontent.com/styxyyc/Kazumi-Native/android-v0.5.5/docs/screenshots/week52.png" width="31%" alt="时间表" />
  <img src="https://raw.githubusercontent.com/styxyyc/Kazumi-Native/android-v0.5.5/docs/screenshots/more52.png" width="31%" alt="番剧详情" />
</p>

截图来自 Android 15 全新安装后的正常使用界面，条目和封面由 Bangumi 提供。

## 版本回退和更新下载

日常安装请选择 **Kazumi-Android-0.5.5.apk**。应用内进入「首页 → 设置 → 检查更新 → 选择版本 · 历史回退」，可切换 0.5.4、0.5.2，也可切回 0.5.5。

- 两个 Kazumi-Restore 安装包分别由旧版源码重建，保留 0.5.5 更新器和兼容的 Android 版本号，使用同一签名。若应用无法打开，可从本页下载对应回退包覆盖安装。请勿先卸载。建议先备份重要数据，旧版可能无法识别新设置。
- 下载前同时比较 GitHub 与 gh-proxy.com 的前 192 KiB 传输速度，选中后沿用当前连接。失败后尝试其他线路。安装前核对大小、SHA-256、包名、版本与签名。
- 回退包适用于本次 0.5.5 版本组。Android 系统仍需用户确认安装。

## 直连浏览与播放

- 首页和搜索先显示公开片名索引中的匹配项，再载入在线结果。普通搜索默认可通过社区镜像发送搜索词，保留已关闭的选择。
- 封面、目录与播放分开换线。允许受信图片主机的尺寸路径跳转。单张图片出错时继续尝试其他线路。
- 首次播放点「一键安装并搜源播放」。已有规则可在「规则搜源」中添加 mdzy 和 guangsu，保留已有规则及停用状态。仅使用有权访问的来源。
- Android 14 及以上可覆盖安装。第三方线路可用性随地区、网络和片目变化。

片名与日期索引由 [bangumi-data](https://github.com/bangumi-data/bangumi-data) 提取去重，遵循 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)。直连规则来自 [JHeyzo/KazumiRules](https://github.com/JHeyzo/KazumiRules)，遵循 MIT 许可。

## 海报布局与更新

适用于 Android 14 及以上。下载 Kazumi-Android-0.5.5.apk 后直接覆盖安装，无需卸载。旧版首次升级请从本页下载安装包。

- 首页设置 → 外观与首页 → 每行封面。默认每行 3 张，可切换 4 张，适用于首页、搜索和栏目列表。
- 首页设置 → 检查更新。仅检查本仓库的 Android 正式版。手动确认后下载，校验文件、包名、版本及签名，再由 Android 系统确认安装。
- 直连优先使用 jsDelivr 版本索引和 gh-proxy.com 下载，失败后切回 GitHub。检测到 VPN 或系统代理时优先使用 GitHub。第三方线路可见 IP 与下载的公开版本信息。
- 更换独立正式签名并包含旧版签名迁移证明。已在 Android 15 验证从 0.4.9 覆盖升级。

## 0.4.3 自动搜源播放

安装并启用可信规则后，点公开番剧「播放」或分集即可。优先播放已有来源。没有绑定或原有规则起播失败时，自动匹配同名作品和明确集号，失败换线，出画后记住来源。不同站点相互独立。无法确定时显示手动选源。

默认开启，保留用户明确关闭的设置。在「首页 → 齿轮 → 视频源与网络设置 → 自动搜源播放」切换。

## 0.4.2 更新

- **规则安装**从「首页 → 齿轮 → 规则仓库」进入。支持直接安装、预览后安装，或一键安装全部。新增规则启用，批量操作跳过已有项。只安装可信且有权使用的规则。
- **放送日历**在底栏时间表，点右上角「本周」选择季度。搜索独立在底栏右侧。
- 首页把继续观看与精选分开。交叉箭头可换一批，底部可自定义片架。点详情页「剧集」右侧的「选择视频源」绑定来源。

[查看安装截图和兼容范围](docs/ACCEPTANCE-042.md)

## 0.4.1 新增

- 同一集已有至少两个启用来源时，在「选择视频源」里点 **试播择优**。按顺序静音比较前四个来源的首帧耗时，可随时停止。在线试播会消耗流量。选择可用来源后才进入播放。
- 在公开作品详情右上角点「更多操作 → **放送提醒**」，选星期和时间。已设提醒可从时间表右上角的铃铛修改或关闭。提醒按手机当地时间每周触发，系统可能推迟送达。应用不会在后台检查新集是否上线。
- 首页和时间表支持 **下拉刷新**。弱网时可读取最近七天内的公开目录缓存，跨季度不沿用上一季。图片优先请求高清封面，加载失败时保留可识别的渐变山景。目录缓存不含视频。

## 开始观看

- 首页右上角 **＋** 可打开本地视频、扫描文件夹或粘贴 HTTPS 直链。文件夹只扫当前层。先核对集号和作品名，可留空跳过、指定连续起点或仅入库。私人作品可单独改名、主动匹配公开资料，观看记录与公开条目独立。
- **搜索** 分在线和本机两个范围。在线支持题材、年份、排序和翻页。本机可查片名、编号、文件名和片单。时间表支持每周放送、季度浏览和只看追番。
- **详情** 的爱心表示喜爱，追番状态单独管理。点选剧集或「选择视频源」可绑定有权使用的本地文件、直链或启用的规则。见[规则安装说明](docs/ACCEPTANCE-042.md)。
- **播放** 时轻触显隐控制，双击左右快退或快进，横滑定位，长按临时 3 倍速。播放设置可选默认速度、续播、片头片尾跳过及中断换线。全屏返回先收起，锁定时先解锁。切后台暂停。见[字幕、音轨与本地弹幕](docs/ACCEPTANCE-031.md)。
- **媒体库** 集中管理喜爱、追番、片单、本地媒体和历史。右上角菜单可导出明文备份，导入先预览再合并。请妥善保管备份。清空历史不清除来源，移除外部文件的引用不删除原件。临时授权需额外确认复制，应用内副本会占用存储空间。
- 首页齿轮里的 **外观与首页** 可选跟随系统、浅色或深色，支持五组强调色、栏目排序和隐藏。再次点当前底栏标签返回该入口的第一页。

## 安装与构建

请从仓库 Android 正式发行页下载 APK。卸载会清除应用内数据。

在已有本机工具链的项目目录运行以下命令。

```powershell
pwsh -NoProfile -File .\build-local.ps1
```

其他电脑需配置 JDK 17 或 21、Android SDK Platform 35、Build Tools 34.0.0、JAVA_HOME 和 ANDROID_HOME。首次构建需要访问 Google Maven、Maven Central 和 Gradle 分发站。

```powershell
.\gradlew.bat assembleDebug testDebugUnitTest lintDebug --no-daemon --max-workers=2
```

产物为 `app/build/outputs/apk/debug/app-debug.apk`。工程固定 Gradle Wrapper 8.10.2、AGP 8.7.3、Kotlin 2.0.21、Media3 1.5.1。源码压缩包不含本机工具、缓存、调试密钥、测试视频或设备数据。

## 联网与许可

在线目录和搜索使用 Bangumi，封面由图片服务提供。可为目录 API 配置 HTTP 代理，其他访问沿用系统网络。在线规则仓库仅在主动读取时访问。自动搜源时会将公开片名及必要时的原名发送到已启用的搜索站点。私人作品缺集不会自动联网搜源。不要粘贴密码、令牌或带长期凭据的链接。

[最初的 iOS 差异](docs/IOS-GAPS.md) · [参考分支与取舍](docs/PORT.md) · [第三方归属](app/src/main/assets/NOTICE.txt) · [GPL v3](LICENSE)

本项目为独立实现，与 Kazumi 官方团队无隶属关系。软件不授予任何第三方内容的使用权。请只使用可信、获准访问的来源。
