# Windows 1.0.5 功能对照

Windows 0.1.0 的[原始统计](Windows-Gaps.md)将 iOS、iPadOS 和 macOS 当时具备的操作合并为 76 项。以下保留原编号，以方便逐条回查。同一行可能包含多个子功能。按这一口径，**54 项可用，13 项有限支持，9 项待实机联调**。

| 标记 | 如何理解 |
| --- | --- |
| 可用 | 已有 Windows 操作路径，在当前范围内未发现阻断主流程的缺口。不同条目的验证深度见[验收记录](VERIFICATION.md)。 |
| 有限 | 可完成部分或限定场景，需留意格式、设备、平台差异。 |
| 待联调 | 代码及测试路径已有，仍需真实服务、账号、硬件或跨端操作确认。 |

优先复核备份往返、WebDAV 冲突和账号写入。再用真实电视、外部播放器及第二台设备核对共享播放。Windows 11、触控板及不同显卡仍需独立验证。Windows 1.0.5 仍为预发行版，提供未签名的 x64 安装包和便携包。此表只统计原清单，不把后续 Apple 分支新功能计入覆盖率。

0.6.1 还参照 [macOS 0.2.2](https://github.com/styxyyc/Kazumi-Native/blob/89caa901c2b876e3f76fd20ceb3d924209bebebe/CHANGELOG.md) 和 [iPhone、iPad 0.2.2](https://github.com/styxyyc/Kazumi-Native/blob/68e858d62e478cbcd3a22b2b20c5e82229b90bf0/CHANGELOG.md)，更新了片架翻页、导航记忆、播放进度和卡顿续播。Windows 使用 LibVLC，根据实际出画和时间推进判断备用线路是否可用。各平台的解码器和适用条件有差别。

[后续 9 组跨端差异](WINDOWS11.md)已有 Windows 实现，其中涉及系统传输、投屏和触控的部分仍受格式或设备限制。与本页 76 项有重叠，单独列示。

另外，Windows 增加了[GitHub 版本检查和双渠道更新](UPDATES.md)。在设置中可查看版本、说明、手动或定期检查、取消下载并确认安装。MSI 与便携包分开选择和校验。

## 规则与来源

[使用说明](SOURCES.md) · [相关测试](https://github.com/styxyyc/Kazumi-Native/blob/windows/tests/Kazumi.Tests/RuleBookTests.cs)

| 编号 | 功能 | 状态 | 当前范围 |
| --- | --- | --- | --- |
| 01 | 导入与管理多条规则 | 可用 | 离线安装三条可选直连规则，批量选文件、粘贴 JSON 或 kazumi://，逐条启用和排序。分享链接需粘贴到应用中。 |
| 02 | 在线规则仓库 | 可用 | 打开即可搜索，按安装状态筛选、核对站点、安装和启用。支持自定义 HTTPS 仓库。 |
| 03 | 规则编辑和版本恢复 | 可用 | 表单与 JSON 编辑、分享和上一版恢复。域名变动后需要重新启用。 |
| 04 | 规则调试 | 可用 | 本机 HTML / JSON 样本、搜索和在线分集测试。离线样本不会联网。 |
| 05 | 规则格式与请求方式 | 有限 | 支持 API 1–10 中的声明式规则、混合 XPath、受限 JSONPath、GET、POST、嵌套及模板。线上仅限公网 HTTPS。 |
| 06 | 网页播放页解析 | 有限 | 静态标签与隔离的 WebView2 动态播放器，支持嵌套页面和部分 POST 点播清单。站内验证须用户操作，登录与受保护媒体不支持。见[逐条结果](RULE-COMPATIBILITY.md)。 |
| 07 | 跨站手动搜索 | 可用 | 同时查询至多三个启用来源，结果按来源分组，支持重试和单独对应集号。 |
| 08 | 点播放自动找源 | 可用 | 手选来源优先。自动匹配精确片名和集号，默认播放最先解出画面的候选。 |
| 09 | 首次失败自动换源 | 可用 | 刷新失效绑定、并行静音试播。正式出画后再记录首选，30 秒超时后可重试。卡顿换源单独控制。 |
| 10 | 线路与剧集对应 | 可用 | 保留缺号，核对偏移、重复号和预告，按线路名与集号重新定位。 |
| 11 | 单集绑定与来源并存 | 可用 | 本地文件、链接、规则和离线副本可以并存。按集切换并记忆。 |

## 目录与详情

[使用说明](LIBRARY.md) · [相关测试](https://github.com/styxyyc/Kazumi-Native/blob/windows/tests/Kazumi.Tests/EpisodeTests.cs)

| 编号 | 功能 | 状态 | 当前范围 |
| --- | --- | --- | --- |
| 12 | 未绑定来源时浏览分集 | 可用 | 无片源也可看正片目录。缺资料时按总集数生成列表。 |
| 13 | 续作双集号 | 可用 | 公开目录编号和本季集号分开，支持调整起始集。 |
| 14 | 长番选集布局 | 可用 | 列表、网格、分页与正倒序。 |
| 15 | 分集简介 | 可用 | 显隐、单集简介和确认后在浏览器翻译。翻译会发送所选文字。 |
| 16 | 分集剧照 | 待联调 | TMDB 自动或手动匹配、季号与偏移。模拟数据通过，需自备获批令牌。 |
| 17 | 作品扩展资料 | 可用 | 详情展示公司、排名、评价人数、人物资料、关联作品和原站入口，取决于公开资料。 |
| 18 | 单集观看标记 | 可用 | 按集标记看过或未看，本次从头播放。 |

## 播放器

[使用说明](PLAYER.md) · [相关测试](https://github.com/styxyyc/Kazumi-Native/blob/windows/tests/Kazumi.Tests/TransportTests.cs)

| 编号 | 功能 | 状态 | 当前范围 |
| --- | --- | --- | --- |
| 19 | 播放时继续浏览 | 可用 | 独立播放窗口，侧栏找回，单会话切换。 |
| 20 | 播放器内换线路或来源 | 可用 | 面板只列当前及已试播成功的线路，显示尺寸和等待时间。按集手选并保留兼容的进度、暂停状态。 |
| 21 | 缓冲与失败恢复 | 可用 | 可延长等待。自动匹配可试播备用线路。保留手选、直链，迷你窗和最小化时取消接管。已用本机 HLS 测试。 |
| 22 | 播放器选集面板 | 可用 | 选集面板按编号、标题、文件名搜索，并显示进度和缺集状态。 |
| 23 | 续播目标选择 | 可用 | 优先续看未完成集，播完可找其他未看集，与自动连播分开。 |
| 24 | 自动连播控制 | 可用 | 相邻集倒计时、立即播放或取消本次连播。缺集时停止。 |
| 25 | 跳过片头片尾 | 可用 | 按作品记录片头、片尾，可用当前时间标记和微调。尊重续播及从头播放。 |
| 26 | 前进后退与换集快捷操作 | 可用 | 可选 5、10、15、30 秒，提供双击画面分区跳转、前后集按钮和快捷键。 |
| 27 | 速度偏好 | 可用 | 默认倍速、当前倍速，右 Shift 按住加速、松开恢复。 |
| 28 | 拖动预览 | 有限 | 拖动时间线或触屏横滑显示时间与差值。仅本机可解码文件尝试预览帧。 |
| 29 | 画幅与流画质 | 有限 | 适应、铺满、尺寸与放大倍数显示。多档流可优先最高档或限制高度，切换保留音量、暂停与静音。实际档位取决于来源和解码器。 |

## 画面增强

[使用说明](ADVANCED.md) · [相关测试](https://github.com/styxyyc/Kazumi-Native/blob/windows/tests/Kazumi.Tests/SpatialTests.cs)

| 编号 | 功能 | 状态 | 当前范围 |
| --- | --- | --- | --- |
| 30 | 视频超分辨率 | 有限 | 本机部分 8 位 SDR AVC 文件支持 CPU 2× 边缘插值和原画回退。与 Apple 的视频处理算法不同。 |

## 播放控制与字幕

[使用说明](PLAYER.md) · [相关测试](https://github.com/styxyyc/Kazumi-Native/blob/windows/tests/Kazumi.Tests/SubtitleTests.cs)

| 编号 | 功能 | 状态 | 当前范围 |
| --- | --- | --- | --- |
| 31 | 定时暂停和控制锁 | 可用 | 定时或本集结束暂停，控制锁定和解锁。 |
| 32 | 画中画 | 有限 | Windows 迷你置顶窗口，P 键进出，按显示器工作区定位。增强模式进入迷你窗口时恢复原画。 |
| 33 | 导入时多字幕选择 | 可用 | 导入时逐集选择候选字幕或关闭自动匹配。 |
| 34 | 手动字幕与分集记忆 | 可用 | 手选本地与 HTTPS 文本字幕，按集保存或移除副本。 |
| 35 | 字幕校准与显示 | 有限 | 时间偏移、字号、背景及编码转换。部分样式由片源控制，字体或背景变更需要重开播放器。 |
| 36 | 音轨与内嵌字幕偏好 | 可用 | 首选语言、原声和默认关闭内嵌字幕，换集自动应用。 |

## 弹幕

[使用说明](PLAYER.md) · [相关测试](https://github.com/styxyyc/Kazumi-Native/blob/windows/tests/Kazumi.Tests/DanmakuTests.cs)

| 编号 | 功能 | 状态 | 当前范围 |
| --- | --- | --- | --- |
| 37 | 本地弹幕 | 可用 | Bilibili XML 与弹弹play JSON，文件及公开网址导入，随跳转同步，可按集保留。 |
| 38 | 弹幕显示与过滤 | 可用 | 偏移、字号、行数、速度、透明度、固定弹幕和关键词。 |
| 39 | 在线弹幕 | 待联调 | 弹弹play 手动检索、分集匹配和本地保留。测试使用模拟服务，真实检索需授权。 |

## 首页、搜索与时间表

[使用说明](LIBRARY.md) · [相关测试](https://github.com/styxyyc/Kazumi-Native/blob/windows/tests/Kazumi.Tests/DiscoveryTests.cs)

| 编号 | 功能 | 状态 | 当前范围 |
| --- | --- | --- | --- |
| 40 | 首页片架 | 可用 | 11 类栏目，按可用宽度布局，支持整卡翻页和回到上一组。无内容时隐藏。 |
| 41 | 首页个性化 | 可用 | 自定义隐藏、拖动、逐行移动及恢复布局。 |
| 42 | 精选轮播与换批 | 可用 | 每 8 秒轮播、暂停记忆、多榜单去重、换一批与跨日刷新。 |
| 43 | 继续观看卡片 | 可用 | 播放键直接续看，卡面进详情，剩余时间与逐部历史管理。 |
| 44 | 在线与本机检索 | 可用 | 在线按类型、年份、排序及分页，原站失败时可用本机公开片名索引，本机支持作品、文件名和片单。 |
| 45 | 最近搜索 | 可用 | 复用、逐条删除或清空在线关键词，可同步清理对应结果缓存。 |
| 46 | 以图搜番 | 有限 | 简中、日文、英文 OCR 本地可用。trace.moe 需单独确认，仅以模拟响应验证，未上传个人图片。 |
| 47 | 季度和追番日历 | 可用 | 季度、每周、只看追番及资料不足时的回退。 |
| 48 | 放送提醒 | 有限 | 应用运行时按周提醒，可编辑或删除。当天重开可补发，系统可能抑制提示。 |
| 49 | 栏目刷新与离线提示 | 可用 | 栏目失败提示、局部重试、强制刷新、跨日重取与离线缓存标识。 |

## 媒体库与导入

[使用说明](LIBRARY.md) · [相关测试](https://github.com/styxyyc/Kazumi-Native/blob/windows/tests/Kazumi.Tests/FolderReviewTests.cs)

| 编号 | 功能 | 状态 | 当前范围 |
| --- | --- | --- | --- |
| 50 | 追番状态 | 可用 | 五种状态、按状态筛选及从想看转入在看。 |
| 51 | 独立喜爱与自建片单 | 可用 | 喜爱与追番分开，自建多片单，支持增删、改名和调整成员。 |
| 52 | 媒体库排序与表格 | 可用 | 海报和表格、排序、筛选、选中行操作与键盘播放。 |
| 53 | 按作品清理历史 | 可用 | 右键按作品清除历史，保留来源。 |
| 54 | 整季导入核对 | 可用 | 核对导入清单、排除文件、指定起点、保留编号或连续编号，检查重号和跨季。 |
| 55 | 追加与补集 | 可用 | 追加到末尾、按原号补集、跳过已有项。 |
| 56 | 本地作品整理与资料匹配 | 可用 | 个人条目独立编号、改名、匹配及解除，调整集号映射。 |
| 57 | 移除来源时保留记录 | 可用 | 按集移除单一来源，保留进度、收藏和剩余来源。 |
| 58 | 导入验证与失败恢复 | 可用 | 逐文件静音解码、可选复制及重新定位，取消或入库失败可恢复原库。 |

## 离线下载

[使用说明](SYNC.md) · [相关测试](https://github.com/styxyyc/Kazumi-Native/blob/windows/tests/Kazumi.Tests/OfflineTests.cs)

| 编号 | 功能 | 状态 | 当前范围 |
| --- | --- | --- | --- |
| 59 | 离线下载与回放 | 有限 | HTTPS 单文件 MP4 或同站明文点播 HLS，完成后实测首帧。直播、加密和多路清单不支持。 |
| 60 | 选集下载队列 | 有限 | 跨页选择、暂停继续、失败重选及重启恢复。单个无查询参数的公开 MP4 可选 Windows BITS，HLS 与多集使用应用内队列。 |
| 61 | 视频空间管理 | 可用 | 离线副本可按作品、单集、已看完筛选。导入副本可按文件校验后移除，保留原始视频。 |

## 备份、同步与账号

[使用说明](SYNC.md) · [相关测试](https://github.com/styxyyc/Kazumi-Native/blob/windows/tests/Kazumi.Tests/ExchangeTests.cs)

| 编号 | 功能 | 状态 | 当前范围 |
| --- | --- | --- | --- |
| 62 | 跨端文件备份与合并 | 待联调 | Apple v1 格式、个人作品编号、按集时间对照及合并。参考源码构造样本，待 Apple 设备双向导入。 |
| 63 | WebDAV 手动同步 | 待联调 | 手动读取、差异选择、仅本机合并或确认写回，强 ETag 防冲突。需在实际 NAS 上联调。 |
| 64 | Bangumi 账号与导入 | 待联调 | 个人令牌、凭据管理器、动画收藏分页导入、冲突选择及断开。未连接真实个人账号。 |
| 65 | 线上收藏与评分 | 待联调 | 公开作品的线上收藏、评分、私密选项和本机状态选择。模拟服务验证，未提交真实评分。 |

## 桌面操作

[使用说明](LIBRARY.md) · [相关测试](https://github.com/styxyyc/Kazumi-Native/blob/windows/tests/Kazumi.Smoke/Program.cs)

| 编号 | 功能 | 状态 | 当前范围 |
| --- | --- | --- | --- |
| 66 | 桌面导航与窗口 | 可用 | 主侧栏可调宽，设置在主窗内分区导航。主导航重选当前入口回顶，设置切换分类保留滚动位置，支持逐层返回。 |
| 67 | 桌面菜单和快捷键 | 有限 | Ctrl + Shift + P 搜索命令，Ctrl + H 进入历史。支持右键、悬停、片架翻页键、整页垂直滚动、横向滚轮及 Shift 加滚轮。实体精密触控板待验证。 |
| 68 | 退出时进度写入失败处理 | 可用 | 暂停、切集、换源和关窗时保存进度。退出前写入失败会重试，仍失败时可取消关闭。 |

## 系统控制与共享播放

[使用说明](ADVANCED.md) · [相关测试](https://github.com/styxyyc/Kazumi-Native/blob/windows/tests/Kazumi.Tests/ExternalPlaybackTests.cs)

| 编号 | 功能 | 状态 | 当前范围 |
| --- | --- | --- | --- |
| 69 | 系统媒体控制 | 可用 | 最小化后台音频独立开关，支持 Windows 系统媒体按键、进度和可选片名封面。个人作品固定显示通用标题。 |
| 70 | 外部播放器交接 | 待联调 | 可选本机 mpv.exe 交接媒体、位置和确认过的字幕，关闭后回传进度。已测测试进程，实际 mpv 版本待验证。 |
| 71 | 局域网投屏 | 待联调 | 公网直链及单个本地 MP4、手动核对 DLNA 接收器、遥控和本机续播。模拟设备和本机 HTTP 测试通过，待实际电视验证。 |
| 72 | 同步观看 | 待联调 | 可信免密码 TLS Syncplay 房间、成员、播放暂停和跳转。模拟同伴通过，待真实异机联调。 |

## 外观、网络与诊断

[使用说明](ADVANCED.md) · [相关测试](https://github.com/styxyyc/Kazumi-Native/blob/windows/tests/Kazumi.Tests/NetworkTests.cs)

| 编号 | 功能 | 状态 | 当前范围 |
| --- | --- | --- | --- |
| 73 | 外观设置 | 可用 | 跟随系统、浅深色和四种强调色。Windows 10 直角贴边，Windows 11 接入系统外角与可选云母侧栏，实机效果待确认。 |
| 74 | 公开请求代理和图片加速 | 有限 | 可自动切换公开目录、官方规则仓库与图片线路，保留手选代理。已测试本机代理协议和地址约束，未验证每种代理服务商。 |
| 75 | 缓存管理界面 | 可用 | 分类统计、确认清理、跳过已更改文件、反馈已释放空间。可单独重置临时网页会话。 |
| 76 | 播放诊断 | 可用 | 本机模拟网页地址、H.264 解码和 10 秒跳转，支持取消和重测。 |

## 可复核的专项测试

[规则解析](https://github.com/styxyyc/Kazumi-Native/blob/windows/tests/Kazumi.Tests/RuleTests.cs) · [选源](https://github.com/styxyyc/Kazumi-Native/blob/windows/tests/Kazumi.Tests/SourceTests.cs) · [详情](https://github.com/styxyyc/Kazumi-Native/blob/windows/tests/Kazumi.Tests/DetailTests.cs) · [搜索](https://github.com/styxyyc/Kazumi-Native/blob/windows/tests/Kazumi.Tests/SearchTests.cs) · [WebDAV](https://github.com/styxyyc/Kazumi-Native/blob/windows/tests/Kazumi.Tests/WebDavTests.cs) · [账号](https://github.com/styxyyc/Kazumi-Native/blob/windows/tests/Kazumi.Tests/AccountTests.cs) · [投屏](https://github.com/styxyyc/Kazumi-Native/blob/windows/tests/Kazumi.Tests/RendererTests.cs) · [一起看](https://github.com/styxyyc/Kazumi-Native/blob/windows/tests/Kazumi.Tests/SyncplayTests.cs) · [更新](https://github.com/styxyyc/Kazumi-Native/blob/windows/tests/Kazumi.Tests/UpdateTests.cs) · [实际窗口播放](https://github.com/styxyyc/Kazumi-Native/blob/windows/tests/Kazumi.Smoke/PlayerSmoke.cs) · [片架翻页](https://github.com/styxyyc/Kazumi-Native/blob/windows/tests/Kazumi.Tests/ShelfPageTests.cs) · [进度与换源](https://github.com/styxyyc/Kazumi-Native/blob/windows/tests/Kazumi.Tests/RecoveryTests.cs) · [HLS 双线路](https://github.com/styxyyc/Kazumi-Native/blob/windows/tests/Kazumi.Smoke/HlsRecoverySmoke.cs)
