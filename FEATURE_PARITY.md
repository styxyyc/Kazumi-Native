# 功能对照与验收口径

比对 [Predidit/Kazumi 2.5.1](https://github.com/Predidit/Kazumi/tree/3f28ae8b90579a71b5d28e3c7e588fb578c78566/lib)，下表路径相对于 lib，省略 .dart。这里列设计和验收口径，实际运行结果另见 TEST_REPORT.md、KNOWN_ISSUES.md。复杂度包含平台适配与验证成本。除系统 SDK 外，列出上游主要依赖或外部服务。

| 能力 | 原始路径和机制 | 原生方案、依赖与限制 | 难度 | 验收 |
|---|---|---|---|---|
| 推荐与热榜 | request/apis/bangumi_api，pages/popular，Next 热度与 v0 搜索 | 首页热榜可从 Bangumi Next、agm.lat 公开镜像或用户配置的兼容镜像获取。遇到超时等情况可改用官方 v0 热度搜索。请求均[跟随系统或使用指定代理](使用说明.md#网络范围) | 中 | 非空真实海报，断网反馈 |
| 搜索筛选和历史 | pages/search，repositories/search_history_repository，Dio POST | searchable、去抖、分页、时间与标签过滤 | 中 | 无旧查询覆盖，重启保留 |
| 以图搜番 | request/apis/trace_api，trace.moe 上传图片 | PhotosPicker 或文件，上传需用户主动选择 | 中 | 仅发送选定图片，明确限流 |
| 元数据和评分 | pages/info，modules/bangumi，角色、职员、关联、评论 | Bangumi 公开条目、人物、关系、分集，额外接口隔离失败 | 中 | 缺字段可看，相关条目可跳转 |
| 放送 | pages/timeline，utils/anime_season，日历与季度 | 本地日期、公开日历与季度筛选，提醒用 UserNotifications | 中 | 周日起止，提醒只经授权安排 |
| 账号与评价 | services/sync/bangumi_sync_service，request/apis/bangumi_api，Token + 收藏 | Keychain 个人令牌、显式读写，OAuth 需独立客户端 | 高 | 无令牌不调用私有端点，退出清理 |
| 收藏追番 | repositories/collect_repository，modules/collect/collect_sync_merger | 按条目管理状态和分类，冲突不静默覆盖 | 中 | 更改分类、取消和重启 |
| 进度历史 | repositories/history_repository，services/player/history_playback_service | 逐集记录、记忆线路、片头片尾、按集搜索、从头播放、缺集停止 | 高 | 快退、暂停、重开、换源和续播 |
| 本地片单 | 对应文件导入和播放历史 | 原生系统选择器、整季文件夹、自然编号或保留集号、字幕匹配和空间管理 | 中 | 跳过预告、补齐缺集、跨季冲突、批次回滚 |
| 本地数据与迁移 | services/storage/storage，Hive CE box 备份 | 版本化 JSON 与媒体分离，不宣称兼容 Hive 二进制 | 中 | 合并导入、非法备份不破坏数据 |
| 多端 | services/sync/history_sync_service，webdav，webdav_remote_file_commit | 可选远端或文件同步，CloudKit 需团队容器，旧格式另验 | 高 | 冲突可控、失败保留原数据 |
| 规则管理 | plugins/plugins，pages/plugin_editor，services/plugin/plugin_import_parser | 公开索引、行内和批量安装更新、取消、失败重试、编辑测试、文件与链接，保留未知字段 | 中 | 版本、重复、回滚、域名变化后停用与部分失败 |
| 规则查询 | services/plugin/rule_engine，xpath_rule_strategy，api_rule_strategy | SDK libxml2 + 受限 JSONPath，URLSession GET、POST，禁止任意脚本 | 高 | 按 API、分隔格式、线路验证 |
| 网站播放页 | services/video_source，webview/video/impl/video_webview_apple_impl | 隔离 WKWebView，只解析公开媒体元素，无法访问时换源 | 高 | 超时、重定向、取消、无可播地址 |
| 多源与分集 | services/plugin/plugin_search_service，pages/video/episode_road_picker | 分离条目与视频端剧集，明确重选，限制并发 | 高 | 线路、集号可核对，错误可恢复 |
| 播放 | pages/player/controller/player_playback_controller，media_kit/mpv | AVPlayer，按设备能力解码，容器/编码和请求头受限 | 高 | 实测 MP4/HLS、拖动、倍速、旋转 |
| 本地 MKV | media_kit/mpv 解复用 | [本地 Swift 索引与 AVAssetWriter 换封装](Documentation/Matroska.md)，H.264、HEVC、硬件 AV1、AAC-LC、FLAC、Opus、独立杜比音轨与文字字幕，跳轨需确认 | 高 | 同步帧、音轨载荷、重叠字幕、取消清理和重开续播 |
| 交互与系统功能 | pages/player/player_gesture_detector，services/player/pip_utils，audio_controller | AVKit、MediaPlayer、手势、辅助功能、锁屏隐私和后台音频 | 高 | 已测暂停、双击、缓冲恢复和系统信息发布。画中画、刷新率和物理控制需真机 |
| 字幕音轨 | pages/player/player_item_panel，player_controller | AVMediaSelectionGroup 切换内嵌轨道。外挂 ASS / SSA 支持静态定位与双语样式。[查找台词](Documentation/Danmaku.md#查找台词)仅支持本集已解析的外挂文字字幕 | 中 | 切换、关闭、拖动同步、裁切与避让，按字幕偏移回看并保留播放或暂停状态 |
| 弹幕 | request/apis/danmaku_api，pages/player/controller/player_danmaku_controller，canvas_danmaku | 按播放时钟渲染与过滤、文件和网址导入、可选的弹弹play 选集匹配与本地保留 | 高 | 暂停、跳转、偏移、密度、屏蔽、切集期间取消及无结果保护 |
| 下载 | services/download/download_manager，background_download_service，分段与直接文件 | 选集、分页多选、受限并发解析，URLSession 下载及 AVAssetDownloadURLSession，限授权内容 | 高 | 本地回放、取消、去重、空间不足、删除 |
| 外部播放器 | services/player/external_playback_launcher，platform channel | [Infuse 回调协议](https://support.firecore.com/hc/en-us/articles/215090997-API-for-Third-Party-Apps-Services)，要求安装 | 中 | 地址转义、秒数、回调验证与回退 |
| 投屏 | services/player/remote，dlna_dart 发现及 AVTransport | [系统 AirPlay 路由、手动 DLNA 和 AVTransport 控制](Documentation/RemotePlayback.md)。自动发现需要组播权限 | 高 | 同意发送、进度、断线、换台、回到本机，实体设备待验 |
| 超分 | pages/player/controller/player_super_resolution，assets/shaders 下 Anime4K CNN S/M/VL GLSL | [Apple 低延迟模型和 AVVideoComposition](Documentation/SuperResolution.md)，兼容本地 SDR 文件。在线 HLS 增强默认关闭，适用于 720p 及以下 SDR。开启后默认双三次，Apple 芯片 Mac 可选 Anime4K Upscale CNN x2 S（实验性） | 高 | 真实输出帧、跳转、原画恢复，iOS 真机能耗待验 |
| 一起看 | services/player/syncplay_client，Socket、TLS、Hello/State/Set/Chat | [Network.framework 与 Syncplay](Documentation/WatchTogether.md) 同步当前视频。无聊天、密码、远程片单或 SharePlay | 高 | 两路 AVPlayer 加密同步、暂停、跳转、退出，公网待验 |
| 网络与镜像 | request/core/dio_factory，services/network/proxy_manager | 默认跟随系统，公开 HTTP 请求可指定 HTTPS CONNECT、HTTP CONNECT 或 SOCKS5 代理。选择原站不改变代理设置。账号和系统播放独立 | 中 | 显式切换、指定代理失败时不自动改为直连、清缓存 |
| 主题与体验 | bean/settings/theme_provider，pages/settings，Material | SwiftUI、系统外观与液态玻璃，四套原生应用图标 | 中 | 两种设备、两种外观及旋转，桌面图标、重启回读和恢复默认 |
