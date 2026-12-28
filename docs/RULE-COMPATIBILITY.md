# Windows 规则兼容性记录

## 1.0.6 在线播放验证

本轮新增实际视频和音频解码检查，使用网络规则、真实分集与播放器，单独记录短片、网页超时和首帧失败。查看[结果与复测命令](VERIFICATION.md)。以下 1.0.5 记录保留当时的检查范围。

## 1.0.5 的选源标准

点击播放时，程序按已启用的规则搜索本集，并对片名和集号都能唯一确定的线路做静音试播。**先解出画面的一路先播放**。点击「切换来源」时，只有通过本轮试播的备选才会出现。已保存但未通过试播的绑定仍可在「更多来源 → 管理本集来源」中处理。

未能播放时可以先判断在哪一步出错。

| 看到的情况 | 如何判断 |
| --- | --- |
| 有搜索结果，没自动开播 | 两个同名条目、集号重复、只有特别篇或编号偏移都可能需要手选。 |
| 能看见分集，没有播放地址 | 网站可能改了页面结构、依赖脚本，或需要先完成人工验证。 |
| 拿到清单，没有画面 | 清单可能过期、分段访问失败或视频不能解码。仅凭这一步无法定位到某个解码器。 |
| 能出画但画面偏糊 | 从「更多 → 画面与画质」看实际尺寸和放大倍数。多档流可选「优先最高画质」。单档流请换到分辨率更高的来源。 |

## 对照的官方实现

- [规则执行与验证识别](https://github.com/Predidit/Kazumi/blob/c1fcb9ce791d1a3420cb6ac6226a7c5fe7aa5381/lib/services/plugin/rule_engine.dart#L216-L259)分别处理搜索、分集、验证页与请求错误。[官方验证流程](https://github.com/Predidit/Kazumi/blob/c1fcb9ce791d1a3420cb6ac6226a7c5fe7aa5381/lib/pages/info/source_captcha_flow.dart)包含多种站点交互。Windows 仅为声明了相应验证方式的同站网页搜索提供用户操作入口，不执行规则内的验证脚本。
- [Windows 网页播放器](https://github.com/Predidit/Kazumi/blob/c1fcb9ce791d1a3420cb6ac6226a7c5fe7aa5381/lib/webview/video/impl/video_webview_windows_impl.dart#L47-L86)监听媒体和清单。[底层 WebView2 实现](https://github.com/Predidit/flutter-webview-windows/blob/742668be8b0ff3c6990431d5cd89c4fd521b598c/windows/webview.cc#L504-L595)检查响应类型、文件信息和清单开头。Windows 版先处理直接地址和标准媒体标签，再在受限 InPrivate 页面中检查嵌套播放器请求。参照[官方后台视口](https://github.com/Predidit/flutter-webview-windows/blob/742668be8b0ff3c6990431d5cd89c4fd521b598c/windows/webview.cc#L231-L243)，网页解析固定使用 1280 × 720，避免桌面缩放导致站点切到小屏布局。
- [网页清单处理](https://github.com/Predidit/Kazumi/blob/c1fcb9ce791d1a3420cb6ac6226a7c5fe7aa5381/lib/webview/video/video_webview_controller.dart#L76-L97)说明为何不能把 POST 得到的清单当作 GET 地址重放。Windows 将受支持的公开点播清单改写为绝对 HTTPS 地址，通过 [LibVLC 的内存输入](https://docs.videolan.me/libvlcsharp/api/LibVLCSharp.Shared.StreamMediaInput.html)播放，临时清单不写入媒体库或磁盘。
- [播放请求头](https://github.com/Predidit/Kazumi/blob/c1fcb9ce791d1a3420cb6ac6226a7c5fe7aa5381/lib/pages/video/video_controller.dart#L620-L651)与规则的 User-Agent、Referer 有关。Windows 只传递符合限制的公开字段，不导出个人浏览器数据。
- [官方来源面板](https://github.com/Predidit/Kazumi/blob/c1fcb9ce791d1a3420cb6ac6226a7c5fe7aa5381/lib/pages/info/source_sheet_view.dart)按规则分组。Windows 将分组搜索放在「更多来源」里，点播放默认直接试播。

## 公开站点抽测

2026-12-28 在一台 Windows 10 22H2 x64 电脑上检查了[官方索引的 14 条规则](https://github.com/Predidit/KazumiRules/blob/c825b5b49d1628c4d56687f619da5ce740a17cae/index.json)。所选公开条目为《世界顶尖的暗杀者转生为异世界贵族》（Bangumi 328313）。只统计索引列出的启用版本。规则库中的历史文件、私有规则和其他作品不在此样本里。

以下是同一轮第 1 集检查。分母为该规则返回并检查的线路数，分子为能再次打开清单或媒体响应头的线路数。**9 个来源至少有一条通过元数据检查，不能据此推断有 9 个能完整播放。** 提示短片也可能返回正常的视频响应头。

| 规则 | 版本 | 第 1 集 | 本轮观察 |
| --- | --- | --- | --- |
| 7sefun | 1.3 | 1/2 | 原选择器未取到结果，同站点、同作品编号的详情和分集链接可恢复第 2 路。 |
| AGE | 1.6 | 1/2 | 第 1 路仅返回约 766 KiB 的文件头信息，需排除提示片。 |
| cyfz | 1.1 | 4/4 | 两份清单的首分段 HEAD 成功，另两路指向较小的视频。 |
| dalvdm | 1.2 | 2/3 | 第 1 路返回完整时长的清单，第 2 路返回视频头，第 3 路超时。 |
| [DM84](https://github.com/Predidit/KazumiRules/blob/c825b5b49d1628c4d56687f619da5ce740a17cae/DM84.json) | 1.5 | 3/3 | 第 1、2 路首分段 HEAD 为 200，第 3 路为 502。 |
| Fantuan | 3.0 | 5/7 | 第 2 路仅标明 1080 × 608，第 3 路标明 1920 × 1080。第 6、7 路超时。 |
| giriGiriLove | 2.7 | 1/1 | 成功读取视频响应头，网页解析用了约 13 秒。 |
| LMM | 2.7 | 需验证 | 返回搜索验证页。 |
| lzizy | 1.0.2 | 1/2 | lzm3u8 清单有效，另一条未能确认为直接媒体。 |
| [mifun](https://github.com/Predidit/KazumiRules/blob/c825b5b49d1628c4d56687f619da5ce740a17cae/mifun.json) | 1.1 | 3/3 | 第 1 路返回视频头，另外两路的清单均标明 1080 × 608。 |
| moonci | 1.1 | 域名不可达 | 本机网络未能解析站点域名。 |
| mutefun | 1.6 | 需验证 | 拒绝请求并返回验证信号。 |
| xzh | 1.0 | 需验证 | 拒绝请求并返回验证信号，规则未启用站内验证。 |
| zakoway | 1.2 | 0/1 | 取得 12 集目录，播放页未在时限内返回有效媒体。 |

### 重测第 1、2 集

两条规则各返回 3 条线路，每条 12 集。另一轮逐集重测取得了 11/12 份媒体响应头或有效清单。

| 来源 | 两集的第 1 路 | 两集的第 2 路 | 两集的第 3 路 |
| --- | --- | --- | --- |
| DM84 | 两份分集清单，首分段 HEAD 200 | 两份分集清单，首分段 HEAD 200 | 两份 1080 × 608 清单，首分段 HEAD 502 |
| mifun | 第 1 集一次超时，第 2 集返回视频头 | 两份 1080 × 608 清单，首分段 HEAD 502 | 两份 1080 × 608 清单，首分段 HEAD 502 |

清单中的 1080 是宽度，608 是高度。单档 1080 × 608 放大到 1920 × 1080 约为 1.78 倍。没有尺寸的清单无法从文件名判断画质。播放器会在能确认实际尺寸时显示解码结果。

随后两轮结果分别为 10/12 和 11/12。单独追踪 DM84 第 2 路时，前两集的页面和嵌套播放器都能打开，但提交请求都返回 HTTP 502，故障发生在解码前。第三轮这两个请求恢复为 200，DM84 取得 6/6 份清单，mifun 取得 5/6 份媒体响应头或清单，超时的是第 2 集第 1 路。

mifun 超时的这条线路已加载页面，但后续读取在约 6 秒时连接中断。因此对公开页面和媒体 GET 的短暂连接故障或 502、503、504 增加一次重试，不延长原有总时限。遇到站点要求等待或验证时不重试。再次单独复查 mifun 第 1 路，两集均能重新打开 MP4 响应头，约用了 8.7 秒和 7.2 秒。这一轮首次请求就成功了。超时后第二次请求成功的情况由本地模拟站点验证。

检测时不自动重放失败的 POST。嵌套播放器提交或媒体请求失败后，若没有进行中的请求，程序再等 2.5 秒让页面自行尝试其他地址，仍无进展就把检测位置留给其他线路。

### 复查方法和限制

```powershell
./verify.ps1 -WebPages
./verify.ps1 -RuleCatalog
```

只追踪单条线路时可以运行 `dotnet run -c Release --project tests/Kazumi.Smoke -- --web-pages --diagnose --line=2 DM84`。诊断中站点以编号代替，记录请求方法、状态、类型和耗时，省略地址与请求内容。

上面的两个 `verify.ps1` 命令需要主动联网，分别重测以上两条规则的前两集，以及当前索引各规则首集的前 8 条线路。测试不导入用户媒体库，不使用账号，不保存临时播放链接。服务器返回的内容会变化。单条规则的网络问题会在全索引诊断中逐项列出。

在线检查只读取网页、清单、媒体响应头和必要的文件签名。对 HLS 首分段只发 HEAD，不下载分段。部分服务器不支持 HEAD，200 也不能证明后续分段可读。真实解码、换线、暂停、声音与时长核对由[本机合成媒体测试](VERIFICATION.md)另行覆盖。未在真实网站代替用户完成验证或登录。
