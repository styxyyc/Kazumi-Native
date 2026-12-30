# 播放恢复与网络边界

三端使用同一份播放会话。对照[拆分前基线](PlaybackBaseline.md)、[可复现的安全回归](PlaybackSafety.md)和[验证记录](../TEST_REPORT.md)。记录判定以当前集号、画面、进度和音频分别为准。

## 从匹配到恢复

1. [PlaybackLookup](../Kazumi/Rules/PlaybackLookup.swift) 核对作品和集号。存在歧义时交给用户确认。自动匹配、解析、静音试播和首帧共享 25 秒，手动打开的准备预算为 30 秒。用户主动继续等待或重试可延长等待。单次搜索成功、HEAD 成功或读到清单均不能证明出画。点播试播时，即使播放时钟已推进、画面层已就绪，只要缓冲区间跳过起播点，就按媒体数据失败处理。HLS 清单暂未报告缓冲时，在原有预算内等候。
2. [PlaybackStartupCoordinator](../Kazumi/Playback/PlaybackStartupCoordinator.swift) 管理启动、切候选和超时。每次打开绑定作品、集号、代次和网络快照。[PlaybackSourceWork](../Kazumi/Playback/PlaybackSourceWork.swift) 共享本集已在进行的解析。页面最多三路，解码通常最多两路，受限网络或低电量时一路。取消最后一个使用者会停止旧任务。
3. [PlaybackRecoveryCoordinator](../Kazumi/Playback/PlaybackRecoveryCoordinator.swift) 独立监测进度。持续卡顿先给原路恢复机会。能刷新临时地址时先重新解析当前页面，再比较同集备用。一次故障最多自动换线两次，故障预算 45 秒。至少连续稳定 8 秒并推进 2 秒再清零。手动选择优先，自动接管要求集号、时长、落点、画面和缓冲都符合要求。保留用户音量、静音、倍速和字幕偏好。试播静音，不能证明实际有声。
4. [PlaybackCheckpoint](../Core/Sources/KazumiCore/Playback/PlaybackCheckpoint.swift) 负责进度和退役代次检查。[PlaybackIntent](../Core/Sources/KazumiCore/Playback/PlaybackIntent.swift) 分开处理用户意愿、弹层、拖动与系统中断。后台宽限期结束时复核前台状态与画中画，已主动暂停的播放保持暂停。[PlaybackTimers](../Kazumi/Playback/PlaybackTimers.swift) 随代次收回旧计时任务。
5. 普通系统播放稳定时，切换网络只更新缓冲目标和撤销过期的预备。需要撤销本机回环或切换到指定代理时才重新建立媒体出口，用户暂停、拖动或离线时会立即释放旧播放项和回环，保留已确认的位置和总时长。取消拖动不改变续播点。暂停时确认定位只保存进度，等到用户恢复播放再按当前网络重新打开。低数据模式、低电量模式或系统热状态达到严重及以上时，前向缓冲目标为 4 秒，计费网络 6 秒，非计费 Wi-Fi 或以太网 16 秒，未知交给系统。网络视频在[电源模式变化](https://developer.apple.com/documentation/foundation/nsnotification/name-swift.struct/nsprocessinfopowerstatedidchange)或[热状态变化](https://developer.apple.com/documentation/foundation/processinfo/thermalstatedidchangenotification)时就地更新[缓冲偏好](https://developer.apple.com/documentation/avfoundation/avplayeritem/preferredforwardbufferduration)，不暂停或重新打开。实际缓存量由系统决定。倍速保留 timeDomain。尚无有声对照数据，因此未加响度归一化或切换音高算法。

### 诊断计时

从目录自动查找来源时，匹配成功或失败都从首次发起查询计时。只有接收这次匹配结果的播放列表能沿用该起点，首帧耗时包含选源和媒体准备。切集、手动重开或匹配完成后发生切网会使用新的记录，未观测到的阶段保持未确认。下载选集不会覆盖最近播放记录。

## 指定代理下的能力

首次自动选源时，若解析结果明确为远程 `.mp4`，先核对规则、页面、媒体地址和 Referer。核对通过后跳过该文件，不请求 MP4。优先从已取得的线路中按明确集号选择同集 HLS，再按需沿用本次查找剩余的来源，原 25 秒总时限不变。HLS 仍须通过回环授权及逐请求代理检查。手动选择和刷新失效地址不走这条路径。仅匹配到编号明确的本集 MP4 且只缺手选时，在媒体请求前停下等待确认。点「使用这条线路」后重查规则、网络和播放项，再重新解析。代理或权限校验失败时停止。

| 环节 | 处理 | 仍待验证 |
| --- | --- | --- |
| 公开 HTTP 请求与站点网页 | 使用 [URLSession 代理配置](https://developer.apple.com/documentation/foundation/urlsessionconfiguration/proxyconfigurations) 与 [WebKit 代理配置](https://developer.apple.com/documentation/webkit/wkwebsitedatastore/proxyconfigurations-cdc1)，关闭 [allowFailover](https://developer.apple.com/documentation/network/proxyconfiguration/allowfailover)。每站临时隔离。网页主文档失败单独处理，第三方子帧不能把 Cookie 带回规则。 | 真机用自有代理核对成功和拒绝，另查跨站重定向、证书错误和断线。 |
| 用户主动原站验证 | 仅在原站页面手动完成，按规则、版本、站点和网络代次限制临时会话。只回收精确域名、未过期且符合范围的 Cookie。空闲 15 分钟淘汰。 | 站点如果要求跨域确认，可能需换源。 |
| [AVURLAsset](https://developer.apple.com/documentation/avfoundation/avurlasset) | 普通系统播放不推测真实出口。指定代理下，HTTPS HLS 点播通过会话回环，符合条件的手选 HTTPS MP4 通过原生资源加载器读取。不给系统播放器不受控的远程媒体地址。 | [事务指标](https://developer.apple.com/documentation/foundation/urlsessiontasktransactionmetrics/isproxyconnection)只能表明观察到代理连接。还需自有代理和原站两侧记录核对出口。 |
| [系统下载](https://developer.apple.com/documentation/avfoundation/avassetdownloadurlsession) | 指定代理下无全程出口保证，拒绝新下载，取消未完成的系统传输。已下载和本地文件保留。 | 实机复核切换时的在途任务、进程重启和后台交付。 |
| 其他服务 | 账号、同步和个人服务遵循各自连接设置，不向公共线路转发。 | 公开内容代理不代表设备全局代理。 |

## 手选 HTTPS MP4

仅对用户从已启用规则手动确认的条目或线路使用 [区间读取器](../Core/Sources/KazumiCore/Playback/MP4RangeReader.swift)。自动连播不继承手选。下一集和线路可唯一确定时仍需用户重新确认，再按原指定代理核对线路、出口及文件版本。探测文件长度和强 ETag 后，后续请求使用 If-Range，每段最多 256 KiB。逐次要求代理观测、HTTP 206、准确的 Content-Range、字节数、文件长度和版本。核实失败停止，不退回直连。

[原生资源加载器](../Kazumi/Playback/MP4ResourceLoader.swift)按播放器请求交付字节，不开回环端口，不将原地址交给外部播放、投屏或预览。取消定位会撤销相应读取，切集、关闭或网络失效时释放传输。指定代理下下载限制不变。

**实际指定代理，40 秒无声样片。** Mac 无窗口联合实测中，一份 40 秒无声样片在首个采样窗口内已读取全部 2,186,718 字节。定位到 14 秒时已在缓冲内，恢复后有画面。未证明缓冲外远跳节省流量，未验证在线音频、长片预读上限或所有真机。

**模拟受限网络，20 分钟无声样片。** 后续在 Mac 使用真实 AVPlayer 和本机文件模拟区间读取。缓冲充足时加载器暂缓新读取，已有请求可能仍在传输。这次暂停后的两秒内没有新增请求或交付字节，从缓冲区外跳到 900 秒后续播至 901 秒。该结果不代表实网远跳表现，也不保证暂停后流量为零。

## 受控回环

- [HLSGrant](../Core/Sources/KazumiCore/Playback/HLSOrigin.swift) 仅授权当前所选的 HTTPS 点播。主站的本集播放页可指定独立的公开 HTTPS 媒体站，清单可逐项列出其他公开 HTTPS 子清单和分片。跨站仅开放标准 HTTPS 端口。个人链接不获得跨站权限。跟随系统时，仅在清单需要规则声明的本站 Referer 时启用。指定代理还要求每次上游请求实际观察到代理，证据缺失就停止。未改动系统 TLS 校验。
- [PlaybackRelay](../Core/Sources/KazumiCore/Playback/PlaybackRelay.swift) 只绑定 IPv4 回环随机端口，同时限制本机接口、对端、Host 和路径。每次播放使用随机路径，只接受登记过的 GET / HEAD 和单段 Range。不能提交任意上游地址。本机请求头不会转交原站。最多同时保留六条连接。Mac 需要[沙盒监听权限](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.network.server)，必须另用签名构建核验。
- 只有规则主站内的连续同源请求能使用站内 Cookie。发往独立媒体站的请求仅使用规则指定的 User-Agent 和本站 Referer。若 Referer 带查询参数，跨站只发送站点根地址。媒体站再指回主站时也不恢复凭据。地址检查拒绝非 HTTPS、内网和回环字面地址、本地域名、嵌入账号和片段标识。域名最终解析到的地址受系统或指定代理控制，需在受控网络复核。
- 主清单、变体、初始化段、分片、音轨与字幕逐项验源。每跳重建必要请求头，最多两次同源跳转，以最终地址展开相对路径。[清单解析](../Core/Sources/KazumiCore/Playback/HLSManifest.swift)依据 [RFC 8216](https://www.rfc-editor.org/rfc/rfc8216.html) 的受限点播子集。校验后丢弃旧版 ALLOW-CACHE，保留 DISCONTINUITY。按内容判断 TS、分段 MP4 和 WebVTT。使用内存临时表与 no-store 响应。
- 拖动到正在预取的分片时，[回环登记表](../Core/Sources/KazumiCore/Playback/HLSRegistry.swift)让同一授权、同一登记路径的读取共用一次上游传输。完成校验后按各自的 Range 返回。最后一个读取取消时停止该传输，撤销授权时取消全部读取。不同播放会话、清单指定的不同字节范围或不同凭据范围各自隔离。
- 排队、重定向、传输和重试合计每个清单 9 秒、其他资源 12 秒。连接中断或无 Retry-After 的 502 / 503 / 504 只允许同址重试一次。禁止跨站重定向、密钥与加密媒体、任意扩展标签和未核实的非 GET 回放。未登记的 CDN 路径、直播、转封和自动删段均未启用。使用回环时关闭外部播放和投屏。切集、换源、退出、失败、结束或网络代次变更会撤销本机路由。
- 自动匹配的规则点播遇到分片 HTTP 410 时，本次回环记住失效路径。已缓冲画面继续播放。仅在确认进度停滞、自动恢复仍获准时，保存进度并重新解析当前集的原页面。每次故障只刷新一次，最多 15 秒，计入 45 秒故障预算。新地址必须重新通过回环授权和代理检查。续播先精确定位，按清单时长找到覆盖断点的视频分片，核对分片内容、断点缓冲和画面进度。音轨、字幕、预取后续分片或播放器时钟自行前进都不能单独证明恢复成功。再次失效时报告分片错误并保留断点。不会为回环静默试播其他站点。
- 诊断和问题反馈请只保留阶段、计数、耗时与错误类型。避免拷贝媒体链接、路径令牌、原站请求头和设备网络标识。
