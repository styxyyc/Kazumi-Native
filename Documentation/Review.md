# 五设备界面与操作核对

[项目首页](../README.md) · [使用说明](../使用说明.md) · [本地对照页](Preview.html) · [测试报告](../TEST_REPORT.md)

移动端六张图记录 0.1.0 的界面，来自 iOS 与 iPadOS 27.3 模拟器。首页和详情页显示从 Bangumi 公开目录加载的海报与条目。横屏截图来自应用在两台模拟器上播放的《Big Buck Bunny》无声节选。

## Apple 开发版网络与缓存

以下入口以三端统一源码构建为准。旧版截图和 0.2.4 安装包不包含全部新选项。实测结果见[验证记录](../TEST_REPORT.md)。

| 入口 | 检查项 |
| --- | --- |
| 设置 → 网络与缓存 → 在线番剧资料与海报 | 关闭后停止资料、目录、搜索和海报请求。缓存和本地内容继续可读，恢复开启后能正常刷新。 |
| 设置 → 网络与缓存 → 公开内容代理 | “测试公开时间表”只测草稿，取消不改原设置。配置损坏时不能自动按系统设置测试。 |
| 设置 → 网络与缓存 → 网络诊断 | 按需分别检查时间表、固定原图、已允许的加速、规则索引和文件、最近播放。核对实网与缓存、出口未知、预览及复制脱敏报告、清除记录。 |
| 播放器 → ··· → 低清画面增强 | 使用 720p 及以下的 HLS 样片。检查默认关闭、放大与裁切、切集后重新判断，开启内嵌字幕和画中画时恢复原画。退出本次播放后再次进入，开关应关闭。 |
| 播放器 → 切换视频源 | 查看当前来源、已确认的分辨率和同集试播结果。失效或未经验证的候选不能标为就绪。 |
| 播放失败 → 换线路 | 从第一集切至第二集，暂停后模拟断流，换线仍停在第二集原位置。无明确同集备选、地址重复、离线或授权失败时隐藏。窄屏仍能操作“重试”和“换源”。 |
| 规则站点 → 原站验证 | 仅手动完成验证，切网或关闭后不允许旧回调接管。 |
| 设置 → 网络与缓存 → 番剧条目加速 | 首次默认为自动。核对镜像 HTTPS 地址保存、移除、切回原站及原缓存恢复。搜索与账号只使用官方接口。 |
| 设置 → 网络与缓存 → 规则仓库加速 | 核对自动与五个单入口选项，手动固定后禁止换入口。自定义仓库不参与。 |
| 设置 → 网络与缓存 → 图片加速 | 首次说明公开服务。核对“自动（推荐）”“仅原图”“优先加速（wsrv.nl）”。旧版明确关闭仍有效。切换来源不更改代理。切网后旧图保持显示，未显示的图重试。 |
| 设置 → 视频源规则 → 规则仓库 | 核对规则来源设置与网络页一致。单条、批量和重试均先确认来源与版本，详情显示实际文件来源，恢复旧版时来源一起恢复。 |
| 规则仓库 → 刷新规则索引 | 成功后核对来源和时间。刷新失败时，检查有效快照的日期与失败提示。清理缓存后已安装规则仍可使用。 |
| Mac 首次安装规则 | 规则列表为空时可选择来源。核对预览和取消，确认后只安装缺少的规则。 |
| 首页、时间表、详情和目录 | 有可用的旧缓存时标明更新时间。刷新一个区域，检查其他区域仍显示自己的更新时间。 |
| 搜索 → 重新搜索 | 用无筛选的片名查询检查“精简结果”及本机匹配提示。重试成功后恢复完整结果，不混用两种查询的下一页。 |
| 媒体库 → 我的追番 → [查找追番](../使用说明.md#在追番里查找片名) | 海报视图中按片名或原名查找，切换「在看」「喜爱」核对数量。返回详情的上一级后保留筛选，清除片名后保留状态与排序。 |

## 0.2.4 操作核对

| 入口 | 检查项 |
| --- | --- |
| 设置 → 视频源规则 → 提前准备备用源 | 开启自动匹配后可见。默认仅非计费网络，可选允许蜂窝网络或关闭，重启保留设置。 |
| 播放器 → ··· → 当前来源 | 核对首帧与实测带宽。预备成功后可看到“备用源已就绪”及对应线路。 |
| 播放器 → 进度条 | 拖动后观察同集续播。短时卡顿自行恢复时保留原线路。 |
| 设置 → 外观 → 应用图标 | 冷启动时折纸前景与图标配色相符。浅色为柔影，深色为辉光，交点无闪光，回到前台不重播。 |

## 应用界面

[五设备主图](Brand/FiveDevices.svg) · [Android 首页](Screenshots/Android-Home.jpg) · [Android 搜索](Screenshots/Android-Search.jpg)

Android 画面来自 [0.1.0 分支实拍](https://github.com/styxyyc/Kazumi-Native/tree/7d0ee7bbebaa7c3478eca7c6c9343956fc4e1af9/docs/screenshots)，原始尺寸 390 × 844。手机外框为排版示意。

[四设备概览](Brand/AllDevices.svg) · [Windows 说明](Windows.md) · [浅色首页](Screenshots/Windows-Light.jpg) · [深色首页](Screenshots/Windows-Home.jpg)

| 场景 | Mac | Windows |
| --- | --- | --- |
| 首页 | [原图](Screenshots/Mac-Home.jpg) | [原图](Screenshots/Windows-Home.jpg) |
| 详情 | [原图](Screenshots/Mac-Detail.jpg) | [原图](Screenshots/Windows-Detail.jpg) |
| 媒体库 | [原图](Screenshots/Mac-Library.jpg) | [原图](Screenshots/Windows-Library.jpg) |
| 窗口播放 | [原图](Screenshots/Mac-Playback.jpg) | [原图](Screenshots/Windows-Playback.jpg) |
| 全屏 | [原图](Screenshots/Mac-Fullscreen.jpg) | [原图](Screenshots/Windows-Fullscreen.jpg) |


[三设备组合图](Brand/AppleDevices.svg)使用真实应用截图。MacBook Pro 为排版示意框，Mac 窗口来自 macOS 26.7.4 上的本地开发构建，可能与发布版有差异。选用深色首页搭配浅色移动详情，便于对比同一部作品的两种选集布局。媒体库仅在隔离环境中收藏公开条目，不含个人记录。

### Mac

[深色首页](Screenshots/Mac-Home.jpg) · [浅色首页](Screenshots/Mac-Light.jpg) · [作品详情](Screenshots/Mac-Detail.jpg) · [媒体库](Screenshots/Mac-Library.jpg) · [窗口播放](Screenshots/Mac-Playback.jpg) · [全屏播放](Screenshots/Mac-Fullscreen.jpg)

[![Mac 首页](Screenshots/Mac-Home.jpg)](Screenshots/Mac-Home.jpg)

### iPhone 与 iPad

在 iPad 上收起侧栏后，导航移到顶部，番剧详情铺满横屏。iPhone 把常用入口放在屏幕底部。点首页海报进入[作品详情](../README.md)，横屏 iPad 分两列显示剧集，竖屏 iPhone 为单列。

<p align="center">
  <a href="Screenshots/Pad-HomeLandscape.jpg"><img src="Screenshots/Pad-HomeLandscape.jpg" width="71%" alt="iPad 顶部导航与横屏首页"></a>
  <a href="Screenshots/Phone-Home.jpg"><img src="Screenshots/Phone-Home.jpg" width="22.7%" alt="iPhone 竖屏首页、今日放送和底部导航"></a>
</p>

| 场景 | iPhone 17 Pro Max | iPad Air 11 英寸 (M4) |
| --- | --- | --- |
| 首页 | [底部标签与精选](Screenshots/Phone-Home.jpg) | [横屏顶部导航](Screenshots/Pad-HomeLandscape.jpg) |
| 详情 | [追番、选集](Screenshots/Phone-Detail.jpg) | [简介与分集](Screenshots/Pad-Detail.jpg) |
| 播放器 | [旋转与进度控制](Screenshots/Phone-Playback.jpg) | [横屏播放](Screenshots/Pad-Playback.jpg) |

### 横屏播放

[![iPad 实际导入并播放 Big Buck Bunny，通过底部控制条定位进度](Screenshots/Pad-Playback.jpg)](Screenshots/Pad-Playback.jpg)

《[Big Buck Bunny](https://peach.blender.org/about/)》© 2008 Blender Foundation · [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/) · [片段来源与使用说明](../THIRD_PARTY_LICENSES.md)

## 辅助功能字号和窗口

iPad 在全屏和 375 点窄窗口间调整时，检查侧栏和标签切换，确认选集与字幕状态保留。本轮仅使用常规字号。早期适配结论见测试记录。

## 首页换一批

在 0.2.0 中让顶部精选保持可见，观察翻页后下方列表是否保持原位。点暂停，再点“换一批”，核对公开列表的预览起点和“继续观看”顺序。进入栏目后检查完整列表的原始顺序。

## 首次选源

从首页打开排行榜，逐一切换五种周期并核对各自的排序说明。进入热门、高分和最新页面，连续滚过第一页，再进详情滑动并停留数秒。返回后检查原海报的位置，搜索第二页也要复测。切换时间表日期时，注意日期行的高度与位置。冷启动和恢复前台分别核对图标与过渡，检查深色和减弱动态效果。

没有已启用的视频源时，从公开作品选一集，记下片名和集号。安装获授权的规则后应留在安装页。确认安装本身不会发起片名搜索。开启自动匹配且有可用规则时，核对底部提示和集号，点一次「自动匹配并播放」即可继续。进入播放器后核对原片名和集号，另行确认画面和声音。也可点「返回选源」手动挑选。关闭自动匹配时，安装页不应显示自动播放入口。

再次进入同一作品，确认应用优先查询上次成功的来源。在播放选项中检查本次试播首帧与下载速度，模拟持续缓冲后核对新线路、集号与进度。等待自动查找时，分别检查取消和改为手动选源。手动搜索时，故意保留一条失败的来源，确认可以只重试这一项。

## 片头片尾和连播

用当前位置标记片头结束和片尾开始，检查倒计时与单次取消。手动从头播放时应保留片头。切到未连续的集号之前应该停止。详见[播放操作](../使用说明.md#续播和片头片尾)。

## 选集下载

使用两段原创样片分别验证 MP4 和 HLS。先检查线路与选择范围，再核对下载列表，断网后从本地媒体打开。

## 搜索在线弹幕

受控样本测试从手动输入片名到选集并加载弹幕。真实服务另需许可。支持的本地格式见[弹幕说明](Danmaku.md)。

## 文件夹导入

先选择全部，再排除预告或多余的剧集。检查同名字幕和保留集号选项。在 iPad 上缩窄窗口后，核对已勾选的剧集与字幕，恢复全屏再核对一次。

## 两集样片

第一集有同名 SRT，第二集为带内嵌字幕和两条静音音轨的 MKV。核对集号、切集、退出和重启续播。见[样片制作与复测](Demo.md)。

## 移动端外接键盘

播放多集作品时，按 ⌘← 或 ⌘→ 切到播放列表的上一集或下一集。检查首集只有“下一集”，末集只有“上一集”，单集不提供切集快捷键。在选集搜索框里用这两个组合键移动光标，确认剧集不变。关闭面板后，核对方向键快退和快进、空格暂停和继续、Esc 退出。

## 手动横屏

iPhone 底栏有旋转按钮，切换方向应保持暂停状态和当前进度。iPad 跟随实际窗口尺寸。横屏也可从右上角打开播放选项。

## 字幕定位与双语样式

在字幕面板导入带定位和双语对白的外挂 ASS 文件，展开[“ASS / SSA 样式”](Danmaku.md)。分别调节两行字号和颜色，开关描边、阴影和底色。切换画面适应及填满，检查标牌是否跟随画面，缩窄窗口时自动折行是否保留原样式。另选两种样式的独立对白，在“次行对应样式”中选择其中一种，核对两条字幕错开出现、重叠和结束时的时间与配色，再切回“只按换行”。切到 SRT 后隐藏 ASS 专用选项。

## 锁定与解锁

打开右上角 **··· → 锁定控制**，再轻点画面。点中央的“解锁”应恢复进度条与选集操作。

## 本地 MKV

先用带图片字幕和兼容音轨的 MKV 核对轨道清单。取消后检查没有新副本，重新导入并确认跳过图片字幕。保留原文件。检查内嵌字幕、切换音轨和重新打开后的语言。详见 [MKV 支持范围](Matroska.md)。

## 管理空间

选择已看完的集数，先取消、再确认移除。重新启动后确认未选剧集、片单、进度和原文件仍在。[清理缓存](../使用说明.md#清理海报和缩略图)独立于媒体副本管理。

## 主屏图标

在 **设置 → 外观 → 应用图标** 中选择颜色。默认使用暖霞琥珀。正式图标在 [Kazumi.icon](../Kazumi/Kazumi.icon) 和 [AlternateIcons](../Kazumi/AlternateIcons)。仅在从源码开发时执行 `python3 Scripts/PrepareAssets.py`，生成应用图标所需的蒙版和设置页预览。历史设计需加 `--concepts`。

### 主屏配色

| 配色 | Icon Composer |
| --- | --- |
| 经典晴蓝 | [P1](IconConcepts/P1.icon) |
| 暖霞琥珀 | [P2](IconConcepts/P2.icon) |
| 深邃海青 | [P3](IconConcepts/P3.icon) |
| 暮色钴靛 | [P4](IconConcepts/P4.icon) |

白底沿用 G7d 的宽影，投影强度放大 1.56 倍。深色外观采用 G7f 的背光范围。每套图标使用同一组分层文件。修改设计后，执行 `python3 Scripts/IconPreviews.py` 更新设置页 2× 和 3× 预览。可用 `xcrun swift Scripts/IconGallery.swift "$(xcode-select --print-path)" --colors` 重建配色对照。

以下保留早期图标的设计笔记和分层源文件。历次对比图均可按对应命令重建，输出写到本地的 `.builds/IconGallery/Previews`。

### G7 折影与柔光

| 单侧与绒影 | 浅色浮雕 | 深色背光 |
| --- | --- | --- |
| [G7a 单侧折影](IconConcepts/G7a.icon) | [G7b 薄雾浮雕](IconConcepts/G7b.icon) | [G7c 月白微光](IconConcepts/G7c.icon) |
| [G7d 雾蓝绒影](IconConcepts/G7d.icon) | [G7e 浅灰宽带](IconConcepts/G7e.icon) | [G7f 午夜背光](IconConcepts/G7f.icon) |

上排使用偏向一侧的投影，G7a 的影子从折痕延伸至纸面外。下排加宽光带，G7f 在深色底和小尺寸上仍能分辨背光。前景保持约 56% 画布高度。亮缝通过去掉切面高光、在折痕下加单侧阴影处理。着色与透明模式下弱化投影，避免浅灰色拖影。

可用 [FacetMask.swift](../Scripts/FacetMask.swift) 重新生成独立蒙版。图标源文件内，折痕与上折面共用前景组，主体、下折面和背景投影各占一组。

```sh
for variant in a b c d e f
do
    xcrun swift Scripts/FacetMask.swift "$variant" "Documentation/IconConcepts/G7$variant.icon/Assets"
done
xcrun swift Scripts/IconGallery.swift "$(xcode-select --print-path)" --g7
```

### 第五轮折叠的 K

建议先看 G3 和 G7。G3 在 29 点和单色外观下较容易辨认出完整的 K。G7 在默认外观下可以看出折痕延伸出的字母，着色后会更接近 G1。

| 图标方案 | 图形构造 | Icon Composer 文件 |
| --- | --- | --- |
| [G1 晴蓝折页](IconConcepts/G1.icon) | 天蓝、钴蓝、深蓝三个平面，折线共用左侧中点 | [G1](IconConcepts/G1.icon) |
| [G2 月白折光](IconConcepts/G2.icon) | 深靛背景，用白色和冷灰阶表现纸张的正反面 | [G2](IconConcepts/G2.icon) |
| [G3 海蓝刻隙](IconConcepts/G3.icon) | 白底蓝色切面，露出 76 像素宽的 K 形留白 | [G3](IconConcepts/G3.icon) |
| [G4 环带放映](IconConcepts/G4.icon) | 上、下两段青蓝色缎带夹住白色播放键 | [G4](IconConcepts/G4.icon) |
| [G5 陶赤留白](IconConcepts/G5.icon) | 赤陶色底与象牙白切面，K 形留白宽 74 像素 | [G5](IconConcepts/G5.icon) |
| [G6 暮色琥珀](IconConcepts/G6.icon) | 深靛折面之间露出一束金色投影 | [G6](IconConcepts/G6.icon) |
| [G7 光影成 K](IconConcepts/G7.icon) | 两个折痕与左侧竖边各自延长，淡蓝投影在边缘前消失 | [G7](IconConcepts/G7.icon) |

这七款都单独保存在工程目标外。切面是 1024 点坐标系中的独立矢量路径。G7 另用一层手工计算的透明度蒙版，横向距离按高斯函数衰减，沿延伸方向平滑淡出，峰值不透明度为 34%。深色时独立改成蓝色背光，蒙版不使用玻璃折射。可以用 [FoldLight.swift](../Scripts/FoldLight.swift) 重建同一蒙版。

```sh
xcrun swift Scripts/FoldLight.swift Documentation/IconConcepts/G7.icon/Assets/Light.png
xcrun swift Scripts/IconGallery.swift "$(xcode-select --print-path)" --v5
```

### 第四轮几何图标

| 图标方案 | 图形构造 | Icon Composer 文件 |
| --- | --- | --- |
| [F1 三叶放映](IconConcepts/F1.icon) | 三支等宽圆端白色玻璃杆依次旋转 120°，中间留出播放键 | [F1](IconConcepts/F1.icon) |
| [F2 钛银棱晶](IconConcepts/F2.icon) | 炭黑底与三块共边的银色切面，水平棱线对准播放尖角 | [F2](IconConcepts/F2.icon) |
| [F3 赤陶折幕](IconConcepts/F3.icon) | 暖陶色衬底，两片象牙白折面共用横向中线，错位形成前进方向 | [F3](IconConcepts/F3.icon) |
| [F4 钴蓝取景](IconConcepts/F4.icon) | 深色取景框与前景蓝玻璃播放键叠合，深色模式下框架反白 | [F4](IconConcepts/F4.icon) |

已有四个独立候选，均未替换主图标。降低透光率到 0.07–0.14，调整投影到 0.35–0.43，保留系统折射。F3 以暖色和双层折角区分，F2 在单色下仍可看出三个面。29 点时细节较容易消失，暂不增加额外装饰或变体。

四个文档均可直接用 Icon Composer 打开。对比图使用 Xcode 的 iOS 27 渲染器，按 2× 模拟 60 点及 29 点。系统着色和壁纸会改变实际效果。在项目根目录运行 `xcrun swift Scripts/IconGallery.swift "$(xcode-select --print-path)" --v4` 可重新导出。

### 第三轮冷色玻璃

| 图标方案 | 设计变化 | Icon Composer 文件 |
| --- | --- | --- |
| [E1 冰弧流光](IconConcepts/E1.icon) | 保留双弧，收窄两端，拉长中间的交点 | [E1](IconConcepts/E1.icon) |
| [E2 双面棱镜](IconConcepts/E2.icon) | 两片以横轴对称，共用播放尖角，统一蓝青与靛色 | [E2](IconConcepts/E2.icon) |
| [E3 折光晶环](IconConcepts/E3.icon) | 空心播放键，内沿叠一片弧带 | [E3](IconConcepts/E3.icon) |
| [E4 月牙透镜](IconConcepts/E4.icon) | 两片旋转对称，中间留一弯透光的空隙 | [E4](IconConcepts/E4.icon) |
| [E5 极光折带](IconConcepts/E5.icon) | 三个折面共用相邻轮廓，两侧以相同曲率转折 | [E5](IconConcepts/E5.icon) |

E1 的轮廓在着色和透明模式下仍保留双弧，E3 更容易看出播放含义。五款均已单独通过 iOS 27 的 iPhone、iPad 资源编译。与实际主图标分开保存，避免改写主图标的本地调整。复现对比图可执行 `xcrun swift Scripts/IconGallery.swift "$(xcode-select --print-path)" --v3`。

### 浅底候选

| 玻璃片组合 | 图标源文件 |
| --- | --- |
| 蓝绿色叠光和磨砂银幕 | [C1 叠光棱镜](IconConcepts/C1.icon) · [C2 悬浮银幕](IconConcepts/C2.icon) |
| 双弧及暖色折带 | [C3 流光双弧](IconConcepts/C3.icon) · [C4 琥珀晚霞](IconConcepts/C4.icon) |
| 连续播放、投影光束与镂空 | [D1 连续两帧](IconConcepts/D1.icon) · [D2 飞行光束](IconConcepts/D2.icon) · [D3 空心晶体](IconConcepts/D3.icon) |

七份图标都使用两层矢量形状。参考 Apple 的[材质与折射控制说明](https://developer.apple.com/documentation/xcode/creating-your-app-icon-using-icon-composer)，通过 Icon Composer 保存独立测试文件核对字段，分别设置高光、折射深度及强度、透光与投影。默认底色接近瓷白，切换深色外观时使用深炭底。用 `xcrun swift Scripts/IconGallery.swift "$(xcode-select --print-path)" --v2` 重新导出。

### 首轮六款

所有方案均由[独立原件](IconConcepts)生成，已验证 iPhone 与 iPad 资源编译。

| 图标源文件 | 观察重点 |
| --- | --- |
| [A1 冰蓝折角](IconConcepts/A1.icon) | 蓝色的两翼给小播放键留出空间。白色竖笔针对深色模式单独设定。 |
| [A2 暮光丝带](IconConcepts/A2.icon) | 暮色渐变沿着 K 的走向过渡，适合突出名称。 |
| [A3 钛银切面](IconConcepts/A3.icon) | 字母中间镂空的播放符号在单色下保持轮廓。 |
| [B1 海光折带](IconConcepts/B1.icon) | 三片玻璃沿相同曲线收口，中间形成播放键。 |
| [B2 影院光圈](IconConcepts/B2.icon) | 六片光圈环绕播放键。小尺寸以中心和外环为主。 |
| [B3 落日银幕](IconConcepts/B3.icon) | 琥珀色落日和两道霞光映衬白色播放键。 |

在仓库根目录使用 `xcrun swift Scripts/IconGallery.swift "$(xcode-select --print-path)"` 重新生成。运行所需的 Icon Composer 位于 Xcode 27 的应用包内。

## 导出指定截图

在工程根目录运行。将报告路径替换为本次 Xcode 的结果包。iPhone 使用 `Phone`，iPad 使用 `Pad`。先输出到本地临时目录，核对画面后再更新文档。

```sh
python3 Scripts/ExportScreenshots.py .builds/Run.xcresult Pad .builds/Selected --only Home Detail Icons
```

省略输出目录时，预览默认进入 `.builds/Screenshots`。省略 `--only` 可导出全部已命名的 PNG。工具跳过系统自动截图与录屏，同名取拍摄时间最晚的一张。指定的名称缺失时会先报错。导出后只保留选中的文件，原始报告保持原样。
