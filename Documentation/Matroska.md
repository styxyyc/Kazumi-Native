# 在本机导入 MKV

从首页点“＋”，选择视频或整个文件夹。也可以从“文件”交给 Kazumi 打开。确认导入后，应用在本机生成 MP4 播放副本，保留原文件和原文件名。等待处理时请让应用留在前台。点“取消导入”可以放弃这一批。播放时点字幕按钮，同时选择配音与内嵌字幕。片单和进度仍按原来的作品、集号保存。

## 导入前先检查轨道

选择 MKV 后，应用读取文件头和轨道配置，先确认视频及音轨是否可用。预检不读取整部影片的帧。若一条视频和至少一条音轨可以保留，其他启用的音轨或字幕不兼容，面板会列出文件名、轨道号、类型、原始编码和原因。点“跳过所列副轨并继续”只对当前文件的播放副本生效。点“取消整批导入”会撤销本批未登记的文件。下一次遇到不兼容轨道仍需确认。

直接打开的文件在确认后复制。系统拖放的临时授权只在接收时有效，因此在预检后先暂存原文件。两种路径在正式转封前都重新比对轨道号、标识、编码配置、文件长度与确认清单。原文件不会被修改。

## 能打开哪些文件

| 文件内容 | 当前处理方式 |
| --- | --- |
| 一路 H.264、HEVC（含 Main10）或 AV1 | 保留压缩视频。AV1 限硬件解码可用的设备、Main Profile 8/10 位 4:2:0。最终按系统验证结果判断。 |
| 原本无音轨，或最多六条兼容音轨 | 可以导入原本静音的文件。有音轨的影片必须保留至少一条，不能通过跳轨变成静音。 |
| AAC-LC、FLAC | 保留压缩包。FLAC 限 16/24 位、单声道或立体声、8 至 192 kHz、固定块长，末帧可短。 |
| Opus | 单声道或立体声，声道映射族为 0。由系统按 48 kHz 解码，处理预跳过、增益和首尾裁剪，再用 Apple Lossless 保存，所需空间可能增加。 |
| AC-3、E-AC-3 | 保留独立同步帧，按首帧写入 MP4 所需的 `dac3` 或 `dec3` 配置。暂不处理依赖子流、多节目、声道布局或每包采样数中途变化。 |
| 最多十二条 UTF-8、WebVTT、ASS 或 SSA 文字字幕 | MP4 副本保留对白与起止时间，重叠对白分行显示。忽略字体、位置、动态效果和绘图。 |
| 图片字幕、DTS、TrueHD、轨道压缩、加密或不兼容音频配置 | 只有兼容主视频和音轨均存在时，才提供跳过不兼容副轨的选择。源文件中已停用的轨道保持停用。 |
| 封面、附件、章节、字体和标签 | 本机播放副本不包含这些信息。 |

只处理用户选取的本地文件，包含从文件服务取回的完整文件。在线视频直链不会先下载整部影片再换封装。导入期间需要临时空间存放输入文件及输出文件，普通完成和取消会清除中间文件。写入 MP4 前根据压缩音视频的总量检查[设备可用空间](https://developer.apple.com/documentation/foundation/checking-volume-storage-capacity)。估计值不含封装与文字额外开销，可用空间也可能变化。空间不足时可到“媒体库 → 本地媒体 → 管理空间”移除旧副本。

## 实现与保护

- 参考 [Matroska 规范](https://www.rfc-editor.org/rfc/rfc9559.html)和[编码映射](https://www.matroska.org/technical/codec_specs.html)。本地 Swift 包只读取有界文件，索引单个 Segment、簇和数据包。识别三种合包方式。拒绝无法重建的时间轴、截断帧和未知长度的子结构。不会加载外部片段或执行附件。
- 单文件限 128 GiB，最多 200 万个包，单帧限 24 MiB。按帧读取图像与声音。对白在转换前按时间边界分段，单轨输出限 8 MiB，所有轨道的字幕总量限 16 MiB、18 万个样本。输入侧还有结构、字符长度和重叠数限制。
- 使用 [AVAssetWriter](https://developer.apple.com/documentation/avfoundation/avassetwriter) 与 [SampleBufferReceiver](https://developer.apple.com/documentation/avfoundation/avassetwriterinput/samplebufferreceiver) 写入各轨，标记同步帧并重建解码时间，用[互斥组](https://developer.apple.com/documentation/avfoundation/avassetwriterinputgroup)表达可选音轨和字幕。系统写入如持续 25 秒无进展，只重试一次。完成后检查可播放标志、轨道数量和首帧解码，再把完整副本登记到媒体库。
- 视频保留显示顺序，处理非零起点和负相对时间戳。首包不是独立帧或有画面需要早于首个独立帧显示时，拒绝无法安全重建的片头。音频时钟按每帧实际样本数还原毫秒时间戳的取整误差。[Apple 对 AAC 前导采样的处理](https://developer.apple.com/documentation/quicktime-file-format/the_timing_and_synchronization_problem)会影响最终可读的 PCM 样本数。验证时分别比对压缩音频与解码结果。
- FLAC 按 [RFC 9639](https://www.rfc-editor.org/rfc/rfc9639.html) 读取 STREAMINFO 和帧头，核对编号、声道、采样率、帧头校验和、末帧长度及可用的采样总数。按 [Xiph 的 MP4 映射](https://github.com/xiph/flac/blob/master/doc/isoflac.txt) 仅把 STREAMINFO 放入 dfLa。输出前通过系统读回各 FLAC 音轨的首段 PCM。这里不对整部片的每个音频样本做解码验证。

- [Opus 帧与时长](https://www.rfc-editor.org/rfc/rfc6716.html)和[预跳过与增益](https://www.rfc-editor.org/rfc/rfc7845.html)按解码后采样处理。对照 [Matroska 轨道映射](https://www.matroska.org/technical/codec_specs.html)校验 CodecDelay。仅接受位于首块开头或尾块结尾的 [DiscardPadding](https://www.matroska.org/technical/elements.html)，不能安全还原时会停止。一个包对应一个独立的[杜比同步帧](https://www.etsi.org/deliver/etsi_ts/102300_102399/102366/01.04.01_60/ts_102366v010401p.pdf)。[AV1 的 MP4 映射](https://aomediacodec.github.io/av1-isobmff/)使用 av1C 与按长度分隔的 OBU。
- 预检无法发现全部帧损坏、跨包时间错误或设备的实际解码失败。转换阶段继续检查包边界、时序、输出视频与轨道数量，试解首帧和新增类型的音轨。任何失败都会取消导入，不会在后台追加跳过轨道。

## 如何复测

在 Xcode 的 Kazumi scheme 里运行 KazumiTests 中的 MatroskaTests 和 KazumiUITests 中的 MatroskaUITests。测试仅在调试模拟器里生成输入文件，不依赖公网片源或个人媒体。在 Mac 上也可以复验 H.264 和 HEVC。以下命令使用 Xcode 27.3 的 Swift 包构建目录，在工程根目录执行。

```sh
xcrun swift test --package-path Core --scratch-path .builds/core
xcrun swiftc -swift-version 6 -parse-as-library -DDEBUG -module-cache-path .builds/swiftCache \
  -I .builds/core/out/Products/Debug -I .builds/core/out/Products/Debug/include \
  -Xcc -fmodule-map-file=.builds/core/out/Intermediates.noindex/GeneratedModuleMaps/CXPath.modulemap \
  -L .builds/core/out/Products/Debug -lKazumiCore -lxml2 -lc++ -framework SystemConfiguration \
  Kazumi/Services/Matroska*.swift Scripts/VerifyMatroska.swift -o .builds/VerifyMatroska
.builds/VerifyMatroska
.builds/VerifyMatroska --hevc
.builds/VerifyMatroska --side-tracks
.builds/VerifyMatroska --main10
.builds/VerifyMatroska --main10 --episode --flac
.builds/VerifyMatroska --flac16 --mono
.builds/VerifyMatroska --flac16
.builds/VerifyMatroska --flac --mono
.builds/VerifyMatroska --hevc --flac
.builds/VerifyMatroska --episode --flac
.builds/VerifyMatroska --episode --hevc --flac16 --mono
```

`--main10` 使用随包短片生成 [HEVC Main10](https://developer.apple.com/documentation/videotoolbox/kvtprofilelevel_hevc_main10_autolevel) 测试流，要求主机支持该编码。先验输入影片，再检查 MKV 和导出文件的 HEVC 配置。三处均须为 4:2:0 且亮度与色度各 10 位。编码后与转封后各核对一次 BT.709 色彩信息和第 0 秒画面。本例限 SDR，不能据此判断原生 10 位画质、HDR 或硬件解码路径。

`--side-tracks` 在前两条声音外再加入一条包含 CodecDelay 与尾部 DiscardPadding 的 Opus 数字静音轨和一条不支持的 PGS 测试轨。脚本先确认默认拒绝，再明确只跳过第 6 轨，核对输出的三条声音、一条字幕及 Opus 的解码采样数。

加上 `--episode` 会复用原始视频的 36 组带重排帧的画面和字幕，连续编码完整的 24 分钟数字静音，检查 34,560 个视频包、16 个乱序取帧点和两条轨道的完整 PCM 计数。用于验证时间轴和封装，不会强制实时播放 24 分钟。

输入来自随应用提供的原创短片《暮色湖畔》。两条不同语言标签的音轨均为数字静音。第一条是 AAC，第二条默认使用 AAC，传入 `--flac16` 或 `--flac` 后改用 16 或 24 位 FLAC，`--mono` 把 FLAC 改为单声道。主机上的 HEVC 用例由系统从该短片另行生成。上述测试覆盖写入、解码、跳转、音轨与字幕选择，无法评价真实配音的听感、长片的音画同步或真机耗电。

## 可选的逐声道短片复测

在干净的独立工作树中，若本机已有支持 libopenh264、AAC、AC-3 和 E-AC-3 编码的 ffmpeg，可在构建前执行 `python3 Scripts/DolbyPulseFixture.py /path/to/ffmpeg`。脚本先检查所有目标路径，拒绝覆盖同名文件。十份离线样片均生成且非空后，才把 [选测源码](../Scripts/DolbyPulseTests.swift) 复制到 KazumiTests。常规 CI 不包含这项测试。随后仅运行 KazumiTests 或 KazumiMacTests 下的 `DolbyPulseTests/testPlaybackAndRemux`。启用后缺少任一测试片会明确失败。

测试后从 KazumiTests 移除本轮生成的 DolbyPulseTests.swift 副本、pulse{aac,ac3,eac3}{2,6}.mp4 和 pulse{ac3,eac3}{2,6}.mkv，保留 Scripts 中的原件。若中途失败，只清理本次新生成的文件。不要提交副本或媒体。

每片 6 秒、48 kHz，首轮从 0.25 秒起每隔半秒在下一声道发出短音，低频声道用 75 Hz，其余用 600 Hz。第二轮从 3.25 秒起重复。画面每半秒闪白。测试在应用播放器静音状态检查时钟和前后定位，从所载资源单独读取 PCM，检查各通道首次过阈时间和两轮闪帧前后的明暗。系统通道顺序可随编码不同，按时间排序判断独立脉冲，不能据此确认扬声器接线、外设延迟或实际听感。
