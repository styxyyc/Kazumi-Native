# Android 移植依据

GitHub [Kazumi-Native](https://github.com/styxyyc/Kazumi-Native) 的 HEAD 指向 main。2026-12-27 核对全部三个分支的文件树，均无 Android Gradle 工程。全量克隆中断后以部分克隆和按需读取取得资料。没有向外发送本机项目源码。

| 平台 | 核对提交 | 直接参考 |
|---|---|---|
| iPhone、iPad | [main · 68e858d](https://github.com/styxyyc/Kazumi-Native/tree/68e858d62e478cbcd3a22b2b20c5e82229b90bf0) | README、AGENTS、设计与许可，Phone-Home、Phone-Detail、Phone-Playback、Pad-Detail 截图。HomeView、DetailView、Artwork、Bangumi、EpisodeFilename、Library、AutomaticSourceMatch |
| macOS | [macos · 89caa90](https://github.com/styxyyc/Kazumi-Native/tree/89caa901c2b876e3f76fd20ceb3d924209bebebe) | README、Documentation/Images/Home.jpg、LocalMedia.swift，核对来源引用与副本管理 |
| Windows | [windows · 9cecc48](https://github.com/styxyyc/Kazumi-Native/tree/9cecc483a8a97da28fbc4a8ce2f4afb4e6c9c8c4) | 本地 Windows 工作区 的 HEAD 与远端相同。README、STATUS、PLAYER、SOURCES、NOTICE、首页截图、MediaImport、CatalogEpisodes、CatalogSearch 和 ImportTests |

## 0.4.1 更新

放送提醒和试播选择均复用圆角底部面板，保留用户对联网、通知和开始播放的决定权。首页、时间表支持下拉刷新，缓存条目在弱网下可继续浏览。见[本版验收](ACCEPTANCE-041.md)。

## 0.4.0 更新

最低 Android 14。底栏恢复为「首页、媒体库、时间表、搜索」，历史并入媒体库，喜爱和追番独立。当前界面与功能以[版本记录](ACCEPTANCE-040.md)和[来源说明](SOURCES-040.md)为准。后续还核对了 iPhone 的设计说明、搜索与时间表、播放偏好和片库格式，以及 Windows 的规则索引格式。

## 首版行为与取舍

- iPhone 的 0.70 宽高比海报、青色强调、深色渐变标题、黑色主播放键和单列分集沿用到手机。首版将追番和收藏合并为爱心，底部用「历史」替代完整时间表。390 dp 优先，片架可横滑，海报墙自适应列数。使用 Compose BackHandler 处理系统返回，背景和列表锁竖屏，播放期间允许旋转。
- 原项目有文件、链接和规则三类路径。规则启用后按片名或原名选取唯一命中，从线路里按明确的集号或手动偏移解析候选地址。Windows 还可在静态网页查找媒体标签。首版选择已经存在的本地视频和 HTTPS 直链路径，不内置站点，不解析第三方网页，不绕过登录、付费或内容保护。
- 本地来源由用户选定，系统返回文档 URI，读取显示名后做宽度、大小写和标点归一化。保留缺号，重号、合集和无法确认片名的批量行需手填。确认后按作品 ID 与本季集号保存；媒体 URI 由 Media3 的数据源打开，按容器读取轨道或按 HLS 清单解析分段。单集可替换、移除，不改变已有进度。
- Bangumi 日历、V0 搜索、条目与正片分集在运行时请求。旧版搜索用于临时网络异常回退。精选只含公开条目索引及封面地址，无图片二进制或播放链接。分集去重排序后从 1 开始编号，公开序号独立显示。收藏、分集引用、进度与最近一集保存在本机，未做跨平台备份兼容。
- Media3 负责音频焦点和耳机断开处理。准备成功后开始记录，每约 2.4 秒及拖动、暂停、切集和退出时保存。完整播完重播从零开始。状态切后台暂停，播放失败可重试、换源或返回。

原始参考声明见 [Native-NOTICE.md](Native-NOTICE.md) 和 [Native-THIRD_PARTY_LICENSES.md](Native-THIRD_PARTY_LICENSES.md)，其内部相对链接以原仓库为准。Android 归属与变更见 [NOTICE.txt](../app/src/main/assets/NOTICE.txt)。
