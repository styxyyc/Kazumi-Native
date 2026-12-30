# 超分辨率与画面处理

## 原版的实际处理

查阅 Kazumi 2.5.1 的[模式定义](https://github.com/Predidit/Kazumi/blob/3f28ae8b90579a71b5d28e3c7e588fb578c78566/lib/pages/player/controller/player_super_resolution.dart)、[着色器数组](https://github.com/Predidit/Kazumi/blob/3f28ae8b90579a71b5d28e3c7e588fb578c78566/lib/utils/constants.dart#L132-L178)、[播放器调用](https://github.com/Predidit/Kazumi/blob/3f28ae8b90579a71b5d28e3c7e588fb578c78566/lib/pages/player/controller/player_playback_controller.dart#L501-L551)与[实际的 GLSL 文件](https://github.com/Predidit/Kazumi/tree/3f28ae8b90579a71b5d28e3c7e588fb578c78566/assets/shaders)。

| 档位 | 上游传入 mpv 的处理链 |
| --- | --- |
| 仅锐化 | Anime4K Restore CNN S |
| 效率 | Clamp Highlights、Restore CNN M、Restore CNN S |
| 质量 | Clamp Highlights、Restore CNN VL |

上游有片段和计算着色器两套实现，计算模式还会针对 Android 选择移动版。抽查 Restore CNN S 与 VL 的输出宽高指令和卷积依赖，其特征图从输入的 MAIN 尺寸继承，负责画面修复。原版还有播放器自身的画面显示缩放。Mac 端只移植了 bloc97 Anime4K 的 Upscale CNN x2 S 着色器与权重。播放器仍使用系统框架，没有引入 mpv。

## 本地文件的硬件超分

- 以 [AVVideoCompositing](https://developer.apple.com/documentation/avfoundation/avvideocompositing) 接入现有 AVPlayerItem。开启时使用 [VideoToolbox 低延迟超分处理器](https://developer.apple.com/documentation/videotoolbox/vtlowlatencysuperresolutionscalerconfiguration) 提供的机器学习模型，按系统对当前尺寸返回的实际倍率选择大于 1、最多 2 倍的输出。保留原音轨、字幕、播放速度、时间轴和文件本身。参考 [Apple 关于机器学习视频效果的技术介绍](https://developer.apple.com/videos/play/wwdc2025/300/)。
- [处理器](../Kazumi/Playback/ResolutionPipeline.swift)在独立 actor 中加载会话，准备好之后才替换原画合成路径。输入缓冲区有足够扩展边缘时直接使用，否则用 VTPixelTransferSession 传入满足模型要求的缓冲池。按请求顺序处理，输出池使用当前配置要求的宽高、像素格式和扩展边缘，保留原色彩附件。撤销操作后等待已取消的请求结束。
- [开关](../Kazumi/Playback/ResolutionControl.swift)默认关闭。仅在选项支持时出现，首次收到模型输出后才显示已启用。正在播放时连续 6 秒没有得到首帧、处理报错、设备温度达到系统 serious 或 critical 级别、画中画或外接播放时恢复原画。切集后重新判断，退出播放器后清除本次偏好。
- 范围限本机、无保护、单条视频轨、恒等变换、最高约 30 fps 的兼容 H.264 或 HEVC 视频。还需满足系统的视频合成与像素格式要求。网络流、HLS、带 HDR 或透明通道的内容、模拟器和系统未提供倍率的尺寸均沿用原画。SDK 直接在模拟器目标排除了这组类型。
- Metal 可以针对动画迁移卷积、纹理采样、色彩转换与中间缓存，需要单独核对模型权重与开源许可、分辨率变化、帧时和功耗。普通 Core Image 缩放和锐化只能作为常规图像过滤。Apple 的低延迟模型适用于实时需求，其风格与上游 Anime4K 不同。没有声称两者画质一致，未触发额外大模型下载。

## 在线低清 SDR 画面增强

播放 HLS 时，在三端的[播放选项](../Kazumi/Playback/PlaybackOptions.swift)打开“低清画面增强”。开关默认关闭，只在本次播放会话中保留。切集时再次判断当前画面能否放大。只改变显示效果，清晰度上限和本地 VideoToolbox 设置各自独立。

### 输入和显示

- [媒体入口](../Kazumi/Playback/SDRUpscaling/SDRVideoSource.swift)接收播放器已获授权的本地文件或 HLS 媒体项。不重新解析网址，不切换码率，不发起额外下载。只处理短边至多 720、长边至多 1280 的偶数尺寸。带保护、已使用视频合成、正在显示内嵌字幕、检测到 HDR 或无法安全识别的帧使用原画。
- [媒体时钟](../Kazumi/Playback/SDRUpscaling/SDRVideoFeed.swift)按帧率与倍速安排回调。HLS 缺少帧率时，先以最多每秒 60 次查询起步，取前几帧时间戳估计实际帧间隔。仅当[有新像素缓冲区](https://developer.apple.com/documentation/avfoundation/avplayeritemvideooutput/hasnewpixelbuffer%28foritemtime%3A%29)时取帧。暂停、等待和跳转时撤掉旧画面。[MTKView](https://developer.apple.com/documentation/metalkit/mtkview/) 采用显式绘制，不创建独立的显示刷新循环。
- [恢复规则](../Core/Sources/KazumiCore/Playback/SDRScalePlan.swift)由系统通知和媒体项的画面尺寸变化触发。进入低电量模式、温度严重或危急、HLS 切到超出范围的画面时，立即退回原画，移除取帧输出与媒体时钟。电源和温度恢复后等待 5 秒，分辨率回到范围内等待 1 秒。两个条件同时变化时取较晚的时间，避免频繁闪切。一次只安排一个唤醒任务，恢复前重新核对媒体项和播放环境。
- [窗口状态](../Kazumi/Playback/SDRUpscaling/SDRVideoSurface.swift)来自影片所在的窗口。Mac 窗口完全遮挡、iPad 或 iPhone 的对应场景失去活跃状态、画面移出窗口或当前显示模式无需放大时，移除取帧输出并停掉媒体时钟。可见性、窗口像素尺寸或裁切方式变化后重新判断。没有额外计时器。
- [帧映射](../Kazumi/Playback/SDRUpscaling/SDRVideoFrame.swift)直接把 8 位 NV12 的 IOSurface 亮度与色度平面映射成 Metal 纹理，兼容设备压缩形式。应用侧无 CPU 像素复制或回读。按 [Core Video 的生命周期要求](https://developer.apple.com/documentation/corevideo/cvmetaltexturecachecreatetexturefromimage%28_%3A_%3A_%3A_%3A_%3A_%3A_%3A_%3A_%3A%29)，持有原帧和两张纹理直至命令完成。换源和尺寸变化时清理缓存，每次最多提交一帧。
- 色彩转换保留帧声明的 SDR RGB 色彩空间。SMPTE C 与 EBU 3213 标清片源若只有原色和传递函数，则用 Core Video 合成配置，避免一律按 BT.709 显示。无法确定对应配置、使用扩展范围或只有色彩空间中标有 PQ、HLG 时保留系统原画。
- [计算着色器](../Kazumi/Playback/SDRUpscaling/SDRBicubicFilter.swift)使用 Catmull-Rom 双三次亮度重采样、双线性色度采样以及 BT.601 或 BT.709 矩阵。只在需要放大时绘制，单边倍率最多 2 倍，整幅输出最多 2560 × 1440 个像素。采用[同一套取景计算](../Core/Sources/KazumiCore/Playback/SDRScalePlan.swift)处理完整画面与居中裁切。
- 双三次是默认的空间重采样算法。iPhone 和 iPad 沿用这条路径。Apple 芯片 Mac 播放符合条件的在线 HLS 时，可在「播放选项」开启「低清画面增强」，再切换「增强算法 → Anime4K（实验性）」。[Mac 实现](../KazumiMac/Anime4KFilter.swift)将 bloc97 Anime4K v4.0.1 的 Upscale CNN x2 S 着色器与权重移植到 Metal，仅包含这一种模型。版权与 MIT 许可见[第三方声明](../THIRD_PARTY_LICENSES.md)。
- 切换算法只改变显示，沿用同一播放项、时间轴和下载内容。暂停显示原画，恢复后查看控制栏的实际状态。GPU 计算可能增加耗电。无需放大、内嵌字幕、外接播放或温度限制等情况下会回到原画。本地文件的 VideoToolbox 设置和 Matroska 导入方式保持不变。
- Mac 调试窗口用自制 HLS 在同一播放项上从原画切到双三次、Anime4K，再切回双三次与原画。程序切换应用状态时图层收到 320 × 180 到 640 × 360 的画面。此次未验证鼠标操作、长时间播放、主观画质或能耗。

### 手机、平板与桌面播放器

[手机和平板](../Kazumi/Playback/SystemPlayback.swift)与 [Mac](../KazumiMac/MacVideoSurface.swift) 的视频容器各保留一个[挂载对象](../Kazumi/Playback/SDRUpscaling/SDRVideoMount.swift)。只有开启增强且当前 HLS 媒体项就绪后，才按需异步创建 [Metal 视图](../Kazumi/Playback/SDRUpscaling/SDRVideoOverlay.swift)。它覆盖在原生视频层上方，外挂字幕、弹幕、手势和控制栏继续在其上显示。

- 媒体项就绪后调用 `display(in:video:source:picture:)`，传入容器、当前 AVPlayerLayer、已确认的媒体类型和对应画中画控制器。裁切取自原生层。不能同时启用两条增强路径。
- 换源、切集或替换视频层时停止旧的帧驱动，卸载额外输出。旧的异步准备结果不能覆盖新的绑定。相同媒体项的布局刷新只更新裁切。
- 关闭、切换普通视频、转向投屏或显示恢复界面时传入空媒体类型，撤销准备并释放增强资源。离开容器时调用 `remove()`。原生视频层的安装和移除仍由宿主管理。

保持系统播放器[正常渲染](https://developer.apple.com/documentation/avfoundation/avplayeritemoutput/suppressesplayerrendering)。开启内嵌字幕、画中画或外接播放，或应用进入后台时，移除取帧输出并停止媒体时钟。只保留对当前媒体项和环境变化的观察。回到前台或关闭字幕后，重新检查其他限制、窗口和画面尺寸。所有条件都满足且新帧成功绘制后才显示增强画面。

换源、受保护输出、解码格式不支持或 GPU 出错时结束绑定，移除观察与额外输出。后续的布局和恢复通知不会重试旧媒体项。

### 已验证和待验证

定向结果见[验证记录](../TEST_REPORT.md)。已验证本机回环 HLS 的分辨率变化，以及 Mac 离屏切换内嵌字幕后的取帧恢复。真机还需验证前后台、外接屏幕、画中画、字幕显示、真实网络下的动态码率与 HDR 变化。运行中原视频层仍在工作，需实测两条显示路径的总能耗。

## 复测

在支持此模型的 Apple 芯片 Mac 上，先从仓库根目录执行以下命令。原始和增强视频均使用项目自制静音短片，硬件差异会影响可选倍率。测试输出写入未跟踪的 .builds 目录。

```sh
mkdir -p .builds
xcrun swift Scripts/PlaybackFixture.swift .builds/Dusk-360.mp4 --360p
xcrun swift Scripts/PlaybackFixture.swift .builds/Dusk-480.mp4 --480p
xcrun swiftc -swift-version 6 -target arm64-apple-macos26.0 -O -D VERIFY_RESOLUTION -parse-as-library Kazumi/Playback/ResolutionPipeline.swift Kazumi/Playback/ResolutionControl.swift Scripts/VerifyResolution.swift -o .builds/VerifyResolution
.builds/VerifyResolution
.builds/VerifyResolution --480p --exercise-copy
.builds/VerifyResolution --soak
.builds/VerifyResolution --soak --480p
```

首次生成影片时目标文件应不存在。测试在实际的 AVPlayerItemVideoOutput 上采集输出，检查像素尺寸、不同帧的亮度采样、跳转时间及切回原画。单次测量代表本机运行记录。真机还需测试温控、接入与退出系统画中画、隔空播放和电池续航。
