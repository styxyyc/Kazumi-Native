# Apple 版本、安装与回退

**整合版 Mac 仅支持 Apple 芯片（arm64），最低 macOS 26。** 旧版通用包和原始标签继续保留。

[各平台公开安装包](../README.md#安装到设备)以对应发布页为准。仅在发布页列出对应标签、提交和校验清单后，才按新版本下载安装。开发分支不改变已经发布的附件。

正式发版先核对候选提交的主线三端结果。若托管机排队满 15 分钟仍未分配，按[同一提交的本机标准验收](CI.md#发版前最多排队-15-分钟)放行并记录未执行项。真实编译或测试失败须先修复。

## 0.6.5 · 构建 49

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.6.5) · [打包源码 9e484d0c24cc](https://github.com/styxyyc/Kazumi-Native/tree/9e484d0c24cc1a3a13485877ec63b6f2ffbfb5f3) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.6.5/SHA256SUMS.txt)

Emby 按媒体版本与设备能力协商播放，保留 H.264/AAC 兼容流。仅 Mac 已验证组合新增 fMP4 请求，5.1 限明确标为六声道的 AC-3 或 E-AC-3。未实测真实 NAS、硬件输出或移动真机，服务器可能转码。签发复核时托管 iPad 缺机，按同一提交的本机验收放行。iPhone 和 iPad 共用未签名 IPA，Mac 提供临时签名的 DMG 与 ZIP。

## 0.6.4 · 构建 48

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.6.4) · [打包源码 e8459a138d7d](https://github.com/styxyyc/Kazumi-Native/tree/e8459a138d7dd24464583fde25bf7030929367ee) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.6.4/SHA256SUMS.txt)

Emby 可手动指定家庭服务器，限系统信任且证书匹配的 HTTPS 地址，播放仍限同源。使用模拟服务和内存替身验证，未实测真实 NAS、系统钥匙串或移动真机。托管 Swift 缺机，按同一提交的本机验收放行。iPhone 和 iPad 共用未签名 IPA，Mac 提供临时签名的 DMG 与 ZIP。

## 0.6.3 · 构建 47

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.6.3) · [打包源码 0f1c02e4ab04](https://github.com/styxyyc/Kazumi-Native/tree/0f1c02e4ab048bf729e9c8f2705f2c56daeaca0b) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.6.3/SHA256SUMS.txt)

双来源图片分路限制并发，首页手动刷新可重试临时网络故障导致的加载失败，无图片地址仍显示占位图。Mac 详情页头图衔接原生侧栏，宽屏下集中展示播放操作。验证使用模拟故障、少量公开图片和隔离窗口样本，未覆盖全部网络环境或移动真机。iPhone 和 iPad 共用未签名 IPA，Mac 提供临时签名的 DMG 与 ZIP。

## 0.6.2 · 构建 46

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.6.2) · [打包源码 87fd0816e075](https://github.com/styxyyc/Kazumi-Native/tree/87fd0816e0753dab7bc8db00e17ca1acfeddf9d3) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.6.2/SHA256SUMS.txt)

Emby 原文件打开后播放失败时，可点「切换到兼容流」尝试从提示位置继续播放，每次打开限一次。服务器需提供同源点播 HLS。仅用模拟服务验证，未实测真实 Emby 服务器、真实解码失败样本或移动真机。iPhone 和 iPad 共用未签名 IPA，Mac 提供临时签名的 DMG 与 ZIP。

## 0.6.1 · 构建 45

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.6.1) · [打包源码 b5a34ee266c9](https://github.com/styxyyc/Kazumi-Native/tree/b5a34ee266c921b763ef644ed29848fcc0538f9d) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.6.1/SHA256SUMS.txt)

在 Emby 媒体库首页点「搜索」或按回车提交关键词，刷新和分页沿用已提交的词，清空恢复原列表与分页位置。仅用模拟服务验证，未实测真实 Emby 服务器或移动真机。iPhone 和 iPad 共用未签名 IPA，Mac 提供临时签名的 DMG 与 ZIP。

## 0.6.0 · 构建 44

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.6.0) · [打包源码 f54a44db446f](https://github.com/styxyyc/Kazumi-Native/tree/f54a44db446fce817e972e656a339f09d12b1707) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.6.0/SHA256SUMS.txt)

自动模式可在 Bangumi 与公开镜像之间切换。系统明确允许直发且原站连接失败等条件满足时，可对限定的公开请求尝试 ECH。镜像仍可能超时，未验证整机纯直连或应用自动触发。iPhone 和 iPad 共用未签名 IPA，Mac 提供临时签名的 DMG 与 ZIP。

## 0.5.9 · 构建 43

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.5.9) · [打包源码 7f16a5cb7434](https://github.com/styxyyc/Kazumi-Native/tree/7f16a5cb743463a2b599b925343009af277ef3c1) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.5.9/SHA256SUMS.txt)

修复部分 MKV 换封装时 AC-3 和 E-AC-3 音轨配置不完整的问题。短片验证分别检查静音 AVPlayer 定位和独立 PCM 解码，未验证扬声器输出、移动真机、长片同步或 Atmos。iPhone 和 iPad 共用未签名 IPA，Mac 提供临时签名的 DMG 与 ZIP。

## 0.5.8 · 构建 42

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.5.8) · [打包源码 eefb036ef766](https://github.com/styxyyc/Kazumi-Native/tree/eefb036ef76648d865e909521fcfba3ac795dd33) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.5.8/SHA256SUMS.txt)

Emby 媒体库初版支持使用公开 HTTPS 域名和服务器本地账号浏览媒体库，播放限同源受控 MP4 和同源点播 HLS。仅用模拟服务验证协议与状态，未用真实服务器、账号或真机实测，未验证跨设备进度同步。iPhone 和 iPad 共用未签名 IPA，Mac 提供临时签名的 DMG 与 ZIP。

## 0.5.7 · 构建 41

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.5.7) · [打包源码 546ccd905318](https://github.com/styxyyc/Kazumi-Native/tree/546ccd9053187dcdf1391864d09bb08a1ab7db91) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.5.7/SHA256SUMS.txt)

本版整理网络请求、资料保存、选源界面和播放会话的内部结构，现有操作方式与资料格式不变。iPhone 和 iPad 共用未签名 IPA，Mac 提供临时签名的 DMG 与 ZIP。

## 0.5.6 · 构建 40

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.5.6) · [打包源码 c6c68298595e](https://github.com/styxyyc/Kazumi-Native/tree/c6c68298595ecbf2e0714c2f8635a6fe4b33a330) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.5.6/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 使用临时签名的 DMG 或应用 ZIP。可离线使用且未受保护的系统 HLS 包支持尝试静音拖动预览，无法取图时只显示时间。指定代理下连播到可唯一确定的下一集 MP4 时，需按当集重新确认。手动选集可切到同一来源中已列出目标集的线路核对，切换不会开始播放。

## 0.5.5 · 构建 39

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.5.5) · [打包源码 8d65f0d02173](https://github.com/styxyyc/Kazumi-Native/tree/8d65f0d0217348a78c29942f5828a40b6c35a986) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.5.5/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 使用临时签名的 DMG 或应用 ZIP。可从官方 Kazumi 2.5.2 的文件或同一 HTTPS WebDAV 目录主动读取历史快照。快照可能落后于当前进度，需手填本季集号，逐条确认后只保存到本机。

系统离线包挂载前先选择已存轨道，不提供离线包预览。本机点播拖动相差至少 10 秒时可短暂返回原位置。追番查找与单来源改词可使用已有别名，自动匹配范围不变。

## 0.5.4 · 构建 38

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.5.4) · [打包源码 6e977bdca981](https://github.com/styxyyc/Kazumi-Native/tree/6e977bdca98142b18258022990d6bf36d96355fd) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.5.4/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 使用临时签名的 DMG 或应用 ZIP。连接 WebDAV 后可在作品详情对照各集进度，按更新时间合并本作记录。待看集查询只核对列表，列出后可点按播放或继续观看。Apple 芯片 Mac 可为符合条件的低清 SDR HLS 选择实验性 Anime4K，默认关闭画面增强。离线包大小统计不全时会提示。已有 TMDB 季度关联无法读取时，阻止手选或清除操作覆盖原记录。

## 0.5.3 · 构建 37

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.5.3) · [打包源码 d5dc2f470e79](https://github.com/styxyyc/Kazumi-Native/tree/d5dc2f470e7907b8fc71faf8c6d289326fd64c3a) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.5.3/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 使用临时签名的 DMG 或应用 ZIP。可查询在看作品的待看集、按作品恢复本机取消的追番，手动选源可单独改词并恢复上一组结果。Mac 在符合条件的正片明确失败时尝试从原进度接续。已有仓库书签无法读取时阻止保存，避免覆盖原数据。

本版首次 Mac 无窗口验收中，验证进程在 CoreMedia 磁盘读取回调处崩溃，原因未定。同一提交沿用原编译缓存，完整续验一次通过，未更改代码、断言或验收条件。此次通过不能排除问题再次出现。

## 0.5.2 · 构建 36

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.5.2) · [打包源码 96834ecfbf70](https://github.com/styxyyc/Kazumi-Native/tree/96834ecfbf70c7aa43a67f7b931f5b6c3bb28bb4) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.5.2/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 使用临时签名的 DMG 或应用 ZIP。规则安装结果单列跨源提交片名的限制，重试只处理可恢复的失败项。可继续查看规则和离线检查样本。

## 0.5.1 · 构建 35

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.5.1) · [打包源码 ab35e3c00f23](https://github.com/styxyyc/Kazumi-Native/tree/ab35e3c00f2336e4803b97fe3df0a44849ef3f7a) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.5.1/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 使用临时签名的 DMG 或应用 ZIP。手动选源时可向一家补查当前片名，保留已有结果和顶部搜索范围。播放失败后可按原顺序手动切换同集线路，跳过缺集及重复地址，到末尾再回到前面。

## 0.5.0 · 构建 34

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.5.0) · [打包源码 186b3382bd79](https://github.com/styxyyc/Kazumi-Native/tree/186b3382bd79d4c5890a8f98368c3a28a95e1589) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.5.0/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 使用临时签名的 DMG 或应用 ZIP。手机和平板可在播放选项中调节播放器相对音量，支持的音频输出还提供系统音量控件。三端可从指定集只播放本机副本，或在在线播放失败时手动接续当前集。仅限制本次视频队列，其他服务仍按原设置运行。

## 0.4.9 · 构建 33

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.4.9) · [打包源码 648371e6fa2b](https://github.com/styxyyc/Kazumi-Native/tree/648371e6fa2b6b451a54d9e7d32381cb5ff26ee0) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.4.9/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 使用临时签名的 DMG 或应用 ZIP。自动找源最多同时查三家，有空位时按顺序补查。多个同名结果由用户手选。播放选项显示当前画面是否增强。系统播放项就绪后可识别部分无后缀 HLS 流，仍沿用原来的预览条件。

## 0.4.8 · 构建 32

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.4.8) · [打包源码 bcd296c97304](https://github.com/styxyyc/Kazumi-Native/tree/bcd296c9730409d39b7d2db1ee03951ec939c36d) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.4.8/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 使用临时签名的 DMG 或应用 ZIP。三端均可在随附规则详情离线安装当前一条。主动检测时，只有示例片名唯一匹配才核对分集列表是否含第 1 集，不请求视频。离线测试可查看 XPath 匹配行、线路和分集统计，改选来源只重新解析分集。

## 0.4.7 · 构建 31

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.4.7) · [打包源码 798535c67f4f](https://github.com/styxyyc/Kazumi-Native/tree/798535c67f4f113d7b11191eeb74ee07bc29ca12) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.4.7/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 使用临时签名的 DMG 或应用 ZIP。拖动进度条或横滑定位时，支持的影片可显示对应画面。普通 HLS 点播预览可能额外读取视频分片。手机和平板可在画面左侧竖滑调亮度、右侧调播放器音量，从顶部下拉收起。搜索可重试失败页，下载可跨页选中当前线路失败的分集，确认后重试。

## 0.4.6 · 构建 30

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.4.6) · [打包源码 4b2d4d987fd3](https://github.com/styxyyc/Kazumi-Native/tree/4b2d4d987fd3090eb9f3e569d1ea918212ca3e63) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.4.6/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 使用临时签名的 DMG 或应用 ZIP。三端可用同一 Bangumi 账号同步追番，默认关闭，可选普通分集已看标记。新增追番查找，观看历史区分上次观看与下一次播放目标。排行榜只在本次打开期间按周期保留浏览位置。

## 0.4.5 · 构建 29

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.4.5) · [打包源码 0e54ebd5b1b7](https://github.com/styxyyc/Kazumi-Native/tree/0e54ebd5b1b7b9f22d45105e08638f8d9530642d) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.4.5/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 使用临时签名的 DMG 或应用 ZIP。修正 iPhone 排行榜中间竖线。可在支持的内容区左右滑动切换相邻栏目，仍可点按。Mac 表格优先横滚，文本编辑区保留原操作。季度时间表可按需加载更多。

## 0.4.4 · 构建 28

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.4.4) · [打包源码 789db268a475](https://github.com/styxyyc/Kazumi-Native/tree/789db268a475aaaaf0139721492d84c660864135) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.4.4/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 使用临时签名的 DMG 或应用 ZIP。手动搜索多个来源时，可先使用已返回的结果、给没找到的一家换片名，或单独重试失败的一家。手选分集遇到支持排查的连接问题时，可核对公开内容代理设置后手动重试。

## 0.4.3 · 构建 27

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.4.3) · [打包源码 5e958393f974](https://github.com/styxyyc/Kazumi-Native/tree/5e958393f9742a8a2c89812c145c0ed47ab9a390) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.4.3/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 使用临时签名的 DMG 或应用 ZIP。可按作品暂停多集下载，继续本作时也会恢复单独暂停的分集。重开应用接回系统任务时，按最后一次选择处理。

## 0.4.2 · 构建 26

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.4.2) · [打包源码 313818ed63f5](https://github.com/styxyyc/Kazumi-Native/tree/313818ed63f57d12c9756ac5222e5d89a5c729ad) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.4.2/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 使用临时签名的 DMG 或应用 ZIP。仓库中可勾选要安装或更新的规则，按目录顺序核对后确认。首次安装后可返回原集，站点是否可用仍需另行确认。

## 0.4.1 · 构建 25

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.4.1) · [打包源码 4bd1fd407d45](https://github.com/styxyyc/Kazumi-Native/tree/4bd1fd407d45bad1c5cffe92fd90f25493e8b021) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.4.1/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 使用临时签名的 DMG 或应用 ZIP。三端可在进度条旁显示本机弹幕分布，默认关闭。分布沿用偏移和过滤设置，空白时段暂停逐帧刷新。

## 0.4.0 · 构建 24

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.4.0) · [打包源码 efe946507529](https://github.com/styxyyc/Kazumi-Native/tree/efe9465075295dc8498ec86710bdfc79e0502e76) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.4.0/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 使用临时签名的 DMG 或应用 ZIP。手动选源支持筛选已有结果和查找当前线路的分集，播放标题区分目录、本季与来源编号。旧关联若依赖程序补出的显示序号，可能需要重选。

## 0.3.9 · 构建 23

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.3.9) · [打包源码 9c3e9e60182d](https://github.com/styxyyc/Kazumi-Native/tree/9c3e9e60182daf91fbe0a2179104e762f5fcac59) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.3.9/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 使用临时签名的 DMG 或应用 ZIP。连接 WebDAV 后，可从观看历史主动读取并对照最近三条可见的分集进度差异。确认后才写入。

## 0.3.8 · 构建 22

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.3.8) · [打包源码 7e1d12d44712](https://github.com/styxyyc/Kazumi-Native/tree/7e1d12d44712cb1901e0899af62bcc0ad24e298e) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.3.8/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 使用临时签名的 DMG 或应用 ZIP。复制视频和暂存 MKV 时可查看进度并取消。文件夹导入逐集检查所选字幕，检查失败时整批回滚。外部文件提供方阻塞时，取消可能延迟。

## 0.3.7 · 构建 21

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.3.7) · [打包源码 4a89e818e091](https://github.com/styxyyc/Kazumi-Native/tree/4a89e818e0913ed8d09ba6b10e282d673c66bf9a) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.3.7/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 使用临时签名的 DMG 或应用 ZIP。可按目录排期定位分集，手动检查上次来源。目录明确时排除与其他集总集号重合的误选。排期和列出记录均不保证可播。

## 0.3.6 · 构建 20

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.3.6) · [打包源码 e0afc6d8b85b](https://github.com/styxyyc/Kazumi-Native/tree/e0afc6d8b85bbf7e8fb4df96bcde9dcb138d5246) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.3.6/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 使用临时签名的 DMG 或应用 ZIP。有明确分集目录时，自动匹配、续播和连播避开同线路编号冲突。缺少目录时请手动核对。遇到相关连接错误可检查公开内容代理，返回后手动重试。

## 0.3.5 · 构建 19

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.3.5) · [打包源码 2e83cdce4c63](https://github.com/styxyyc/Kazumi-Native/tree/2e83cdce4c63a509023d239d3a3de250d25d8d20) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.3.5/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 使用临时签名的 DMG 或应用 ZIP。三端可离线查看随附规则的来源与许可，逐条安装。安装后仍需确认原集，在线播放依赖可用站点。

## 0.3.4 · 构建 18

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.3.4) · [打包源码 e9d99d0397c8](https://github.com/styxyyc/Kazumi-Native/tree/e9d99d0397c86190a18ed697a7f731856c2a87f9) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.3.4/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 使用临时签名的 DMG 或应用 ZIP。有分集资料时显示目录集号，续播沿用本季进度。手选线路时可核对唯一明确的正片编号。

## 0.3.3 · 构建 17

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.3.3) · [打包源码 8c52ad73a5be](https://github.com/styxyyc/Kazumi-Native/tree/8c52ad73a5be0442216635fab1d95afb2287a141) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.3.3/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 使用临时签名的 DMG 或应用 ZIP。HLS 下载尽量匹配首选语言，离线播放只列出实际保存的可用轨道。本地媒体显示分集观看进度。

## 0.3.2 · 构建 16

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.3.2) · [打包源码 5c1038a1374a](https://github.com/styxyyc/Kazumi-Native/tree/5c1038a1374a0109740a30f48b13143429e1114d) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.3.2/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 使用临时签名的 DMG 或应用 ZIP。指定代理下可手选满足区间、版本和出口校验条件的 HTTPS MP4。自动匹配仍优先同集 HLS。

## 0.3.1 · 构建 15

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.3.1) · [打包源码 2ec6382904be](https://github.com/styxyyc/Kazumi-Native/tree/2ec6382904bed3c246bd7aac8f6edb6feb856d3b) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.3.1/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 使用临时签名的 DMG 或应用 ZIP。时间表可筛选在看与已收藏作品。自动匹配在首帧前退出时保留原续播来源。

## 0.3.0 · 构建 14

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.3.0) · [打包源码 c0330d5e86af](https://github.com/styxyyc/Kazumi-Native/tree/c0330d5e86af60612929cde99d409c1f6ce9c442) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.3.0/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 使用临时签名的 DMG 或应用 ZIP。可只为未匹配的一家换片名，在本机保存多个仓库。更新同名规则时请核对来源。移除书签不会删除已装规则。

## 0.2.9 · 构建 13

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.2.9) · [打包源码 51ce4a56f4f4](https://github.com/styxyyc/Kazumi-Native/tree/51ce4a56f4f46457f19bad5c4237cf960d5c917d) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.2.9/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 使用临时签名的 DMG 或应用 ZIP。加载本集已解析的外挂文字字幕后，可在本机查找台词，按字幕偏移跳转并保留暂停状态。换集或更换字幕后请重新查找。

## 0.2.8 · 构建 12

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.2.8) · [打包源码 c024c6044a5c](https://github.com/styxyyc/Kazumi-Native/tree/c024c6044a5cfd9f6091570d8fa4a8b161e163b7) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.2.8/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 使用临时签名的 DMG 或应用 ZIP。移动端横滑时上移可精细定位，外接键盘用 ⌘← 或 ⌘→ 按列表切集。Mac 滑块获得焦点时优先处理按键。

## 0.2.7 · 构建 11

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.2.7) · [打包源码 9d8f537e0cd0](https://github.com/styxyyc/Kazumi-Native/tree/9d8f537e0cd0fce794fe8e808bf47864ebf9a612) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.2.7/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 使用临时签名的 DMG 或应用 ZIP。暂停期间断网再恢复后，点播放尝试续播。遇到可恢复的播放失败且有明确同集备选时，可点「换线路」。指定代理仍不支持直接播放普通 MP4。

## 0.2.6 · 构建 10

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.2.6) · [打包源码 8028c7424eab](https://github.com/styxyyc/Kazumi-Native/tree/8028c7424eabd2977dfaf5c8063aa01521e15f30) · [附件校验清单](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.2.6/SHA256SUMS.txt)

iPhone 和 iPad 共用未签名 IPA，Mac 选择临时签名的 DMG 或应用 ZIP。安装规则后，请先核对片名和集号，再确认匹配。指定代理仍只支持受控 HTTPS HLS 点播。详见[首次选源](../使用说明.md#获取视频源规则)。

## 0.2.5 · 构建 9

[Apple 统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.2.5) · [打包源码 2143e9942263](https://github.com/styxyyc/Kazumi-Native/tree/2143e994226300b1aff44ad4bad639568edea7f9) · [全部附件校验值](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.2.5/SHA256SUMS.txt)

iPhone 与 iPad 共用一个未签名 IPA。Mac 的 DMG 与应用 ZIP 是同一份临时签名应用。若要从源码构建，请使用名称以 `-Source.zip` 结尾的附件或检出上述提交。后续下载页维护提交不属于该版本源码。

## 早期真机试用记录

维护者曾在 iPhone 和 iPad 真机试用，未反馈明显问题。[原记录](https://github.com/styxyyc/Kazumi-Native/blob/2143e994226300b1aff44ad4bad639568edea7f9/README.md#参与维护)没有注明构建号，不能作为 0.2.5 构建 9 的真机验收依据。

## 0.2.4 历史包

**Mac 0.2.4 曾挂在 [v0.2.3 发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.2.3)。该页自动生成的源码属于移动端 0.2.3。** 复现 Mac 时请选择 [macos-v0.2.4](https://github.com/styxyyc/Kazumi-Native/tree/macos-v0.2.4) 或附件中名称带 Source 的 Mac 压缩包。旧标签原样保留。

| 平台与安装包 | 版本和构建号 | 对应源码提交 | 最低系统和架构 | 签名 | SHA-256 |
| --- | --- | --- | --- | --- | --- |
| [iPhone / iPad · IPA](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.2.4/Kazumi-0.2.4-build8-Unsigned.ipa) | 0.2.4 (8) | [0874876840b137070dd2972c91b07dc9f4853ac4](https://github.com/styxyyc/Kazumi-Native/tree/0874876840b137070dd2972c91b07dc9f4853ac4) | iOS / iPadOS 27.0，arm64 | 未签名 | 4998178f7e4bc4d2284de7ddaed14193c61bb1260dd31cf23c7ec23ff5e4a433 |
| [Mac · DMG](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.2.3/Kazumi-macOS-0.2.4.dmg) | 0.2.4 (7) | [d72d556700e5aab981873a798c380e8d12196d63](https://github.com/styxyyc/Kazumi-Native/tree/d72d556700e5aab981873a798c380e8d12196d63) | macOS 26.0，arm64 和 x86_64 | ad hoc，未公证 | 6b8a6382289b42855093ec721e035f356cab6aaea17fb0884a080df507b888ca |
| [Mac · ZIP](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.2.3/Kazumi-macOS-0.2.4.zip) | 0.2.4 (7) | [d72d556700e5aab981873a798c380e8d12196d63](https://github.com/styxyyc/Kazumi-Native/tree/d72d556700e5aab981873a798c380e8d12196d63) | macOS 26.0，arm64 和 x86_64 | ad hoc，未公证 | 503657d0a1f0d9dd8f1b8a008084f0e52e8d3c8f97af8e696209c3ed5c511adf |

历史 [Mac 源码附件](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.2.3/Kazumi-macOS-0.2.4-Source.zip) 的 SHA-256 为 c938b55502b87d7f6cb53e54b1ccb4d6434b5f4d60ddf6f1bcb203e42918c4f0。历史校验清单见 [IPA](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.2.4/Kazumi-0.2.4-build8-Unsigned.ipa.sha256) 和 [Mac](https://github.com/styxyyc/Kazumi-Native/releases/download/v0.2.3/Kazumi-macOS-0.2.4-SHA256SUMS.txt)。

## 选择和核验新包

1. iPhone 和 iPad 共用 iOS-iPadOS 的 Unsigned.ipa。用自己的有效签名安装，先校验原包，重签后文件摘要会改变。Apple 芯片 Mac 选择名称含 macOS-arm64 的 AdHoc.dmg 或 AdHoc.zip，退出旧版后将 Kazumi 拖入「应用程序」。
2. 用终端运行 shasum -a 256 文件名，与发布说明相同文件名的摘要逐字比对。如已下载全部附件，将它们放入同一个目录后运行 shasum -a 256 -c SHA256SUMS.txt。如果摘要不符请停止安装。
3. 「设置 → 关于」显示实际版本和构建号，由发布脚本构建时还显示提交前 12 位。完整 SHA 在 Release.json、发布说明及应用 Info.plist 的 KazumiSourceCommit 字段中。源码 ZIP 来自同一提交。
4. **Mac 仅支持 Apple 芯片，使用临时签名，未经 Apple 公证。** 系统可能阻止启动。保持系统防护开启，可从可信源码构建。若要正式分发，维护者须单独准备 Developer ID 身份、评估沙盒权限和强化运行时、签名应用及内嵌组件、完成 Apple 公证与票据附加，再在干净系统验证 Gatekeeper。当前脚本只接受临时签名和未签名 IPA，不接触发布证书。

## 升级前后

- 全新安装先检查媒体库和历史为空，偏好为默认值。导入自己的两集视频，收藏作品，切到第 2 集，记录播放位置，切换一个播放偏好并重启。
- 升级前导出媒体库并保留视频原件、当前安装包及重要偏好的记录。先在隔离资料库试导入，预览追番、喜爱、分组和历史的差异，再按需合并。备份刻意排除本机文件、播放地址、搜索历史和来源绑定。账号、规则、系统偏好、下载包及同步记录需另行管理。
- 使用相同的应用标识、签名身份与原有容器覆盖安装，勿先卸载。复查作品、追番、文件是否可播放、续播集数与位置、偏好。Mac 关闭后重开再查一次。新签名或标识可能创建新容器。
- 本轮沿用原有媒体库格式。回退前先停止同步、退出应用并另存当前数据。优先恢复升级前的副本。只在独立容器中尝试旧版本读取新数据，不要直接用旧版覆盖唯一副本。备份不会还原已删除的视频，也不会撤销已写入外部服务的更改。

## 开发者验证

当前源码的本地封版检查和打包演练须先按[原站 ECH 与封版构建](../DEVELOPMENT.md#原站-ech-与封版构建)准备固定归档。打包脚本会在解出的隔离源码内生成三切片，准备失败时停止，不回退到普通开发配置。

[Versions.xcconfig](../Config/Versions.xcconfig) 是两端共用的营销版本与构建号配置。构建号递增，开发演练不占用发布标签。单独发布选择 ios-vX.Y.Z 或 macos-vX.Y.Z。只有相同提交同步发布时才使用 vX.Y.Z。保留所有旧标签，避免移动或覆盖。所有标签均要求三段 ASCII 十进制版本号。

在包含完整标签和历史的干净检出中操作。下例仅作本地演练，不创建 Git 标签。检查程序会拒绝覆盖已有输出目录。

```sh
python3 Scripts/CI/release.py build --tag v0.2.5 --rehearse
python3 Scripts/CI/release.py verify --tag v0.2.5 --rehearse
```

脚本用 git archive 导出目标提交，逐文件比对 Git 树，解压到全新的临时目录，生成资源并从中构建。完成后抽查程序集和资源，检查绝对构建路径泄露，验证可执行文件、签名、版本、构建号、最低系统、设备系列、实际架构和提交。ZIP 与 DMG 均解包核对，清单不允许未列明文件。输出位于 .builds/rehearsal，指定 --output 可另选目录。

正式标签校验省略 --rehearse，要求标签解析到当前提交。GitHub 同时检查事件中的标签和 SHA。输出位于 .builds/release。CI 只保存校验后的短期附件。维护者复核 ReleaseNotes.md 后可将说明作为发布正文，附上全部安装包、对应源码、Release.json、ReleaseNotes.md 和 SHA256SUMS.txt。

从发布记录重建时，先核对完整提交，独立检出该 SHA 并取回对应标签。重复构建到不同的空目录，核对来源、目标、最低系统、权限和资源。构建时间、签名及磁盘映像标识可能不同，不要求独立构建出的压缩包逐字节相同。各次构建分别依据对应清单校验。

实际测试覆盖与缺项见[测试报告](../TEST_REPORT.md)。

## 复现覆盖升级

运行前在完整检出中核对旧标签的 SHA 与上方表格一致，并确认有空间存放两套编译结果。以下示例从工程根目录执行，要求 Xcode 27、兼容的模拟器运行时和两种设备类型。临时工作树不共用当前开发目录的生成资源。

### iPhone 与 iPad

```sh
(
set -e
mkdir -p .builds
scratch=$(mktemp -d "$PWD/.builds/upgrade-baseline.XXXXXXXX")
git worktree add --detach "$scratch/mobile" v0.2.4
(cd "$scratch/mobile" && python3 Scripts/PrepareAssets.py)
python3 Scripts/PrepareAssets.py
for source in "$scratch/mobile" "$PWD"; do
    (cd "$source" && xcodebuild -project Kazumi.xcodeproj -scheme Kazumi -configuration Debug \
        -destination 'generic/platform=iOS Simulator' ARCHS=arm64 -jobs 2 -disableAutomaticPackageResolution \
        -derivedDataPath "$source/.builds/upgrade-dd" build-for-testing)
done
for family in phone pad; do
    python3 Scripts/CI/upgrade.py "$family" --previous-version 0.2.4 --previous-build 8 \
        "$scratch/mobile/.builds/upgrade-dd/Build/Products/Debug-iphonesimulator/Kazumi.app" \
        .builds/upgrade-dd/Build/Products/Kazumi_iphonesimulator*.xctestrun
done
git worktree remove "$scratch/mobile"
rmdir "$scratch"
)
```

脚本核验两个包的标识、设备平台、版本与构建号，按设备创建一次性模拟器。先启动新版核对默认偏好和空库，卸载这次临时新装，再用旧版导入两集本机样片、记录追番、进度和一项非默认偏好。保留容器覆盖安装新版，核对资料库和视频摘要、追番、设置以及冷启动续播。三次启动分别要求选中的用例实际通过，结果保存在 .builds/upgrade。工作结束只删除本次临时设备。升级链使用旧版和新版的 Debug 模拟器应用，真机重签和系统安装仍需单独确认。

### Mac

旧版 macos-v0.2.4 已包含图标，直接使用其自带的 CheckMac.sh。整合版及提供资源生成脚本的其他基线要先生成图标。

```sh
(
set -e
mkdir -p .builds
scratch=$(mktemp -d "$PWD/.builds/mac-baseline.XXXXXXXX")
git worktree add --detach "$scratch/mac" macos-v0.2.4
(
    cd "$scratch/mac"
    if [ -f Scripts/PrepareAssets.py ]; then python3 Scripts/PrepareAssets.py; fi
    bash Scripts/CheckMac.sh
)
python3 Scripts/PrepareAssets.py --mac
bash Scripts/CheckMac.sh
bash Scripts/CheckMacUpgrade.sh "$scratch/mac" 0.2.4 7
git worktree remove "$scratch/mac"
rmdir "$scratch"
)
```

此检查各自链接两个版本的 Debug 应用动态库。用临时目录和独立偏好域核对空库默认值、两份视频字节、追番、喜爱、分组和续播。旧版导出可携备份，在空库预览并恢复。新版改写进度后，再由旧版读取副本。不会安装应用、启动图形宿主或覆盖个人资料库。此结论限于本次数据格式，实际拖放安装、系统权限迁移和公证仍需独立验证。

更换升级基线时，在命令中同步更换标签、旧版本号和构建号。脚本拒绝更高的基线版本及大于等于当前构建号的旧包。若旧版测试接口或数据格式有变化，先在副本上核对兼容性。

## 发布后同步下载区

在干净的主线检出上建立下载维护分支。核对草稿附件与摘要后，执行 `python3 Scripts/CI/publish.py v0.2.5`（替换为实际标签）。命令使用已登录的 `gh` 公开指定草稿，按发行 ID 确认正式版，再用同一身份分页读取发行清单。列表有延迟时，优先使用按 ID 确认的发布记录。

**若正式版已公开但同步中断，只运行 `python3 Scripts/CI/downloads.py --gh` 补齐本地下载区，不要重发。** 若发布状态未知，先核对对应标签的发布页。单独刷新只读取清单，若清单仍缺少该版本，保留原入口，待该版本可见后再刷新。登录读取失败时不会自动切换到匿名请求。

需要独立核对公开清单时，运行不带参数的 `python3 Scripts/CI/downloads.py` 匿名读取。两种刷新方式都只更新本地文档。另行匿名核对实际附件和摘要，检查下载区差异后按正常 PR 快检合入。

生成器仅写入标记区，按平台、三段版本和构建号比较，跳过草稿与预发布。附件缺失或版本回退时保留已有可用入口。按钮指向具体发布页，文件和校验链接取自实际附件。按钮图片不包含版号。历史版本清单与功能介绍独立维护。
