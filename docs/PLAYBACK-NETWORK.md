# Windows 规则播放线路

官方 Kazumi 的[分集控制器](https://github.com/Predidit/Kazumi/blob/6e894bedd02c73e99e92dfcc17101af613dbc485/lib/pages/video/video_controller.dart#L589-L643)按所选线路解析视频并传递请求头。[播放器控制器](https://github.com/Predidit/Kazumi/blob/6e894bedd02c73e99e92dfcc17101af613dbc485/lib/pages/player/controller/player_playback_controller.dart#L367-L386)在打开媒体前设置播放代理。搜索、网页解析、媒体分片是不同请求，搜索成功并不保证首帧可用。

Windows 版保留 WebView2 和 LibVLC。开启跟随时，从系统对 Bangumi 的代理选择中识别免认证的本机 HTTP 回环代理，用于规则请求、网页解析、探测、正式播放和故障切换。显式公开资料代理仍优先处理规则查询。没有匹配的代理时使用直连。此功能不完整模拟按域名分流的 PAC，也不控制 VPN、TUN 或代理软件的出口选择。

多规则自动选源最多并行检查三路。主线路和备用线路都有候选时，连续安排两条主线路后给备用线路一次机会。仍以实际出画为依据。

## 实测记录

使用真实仓库、独立配置和播放器窗口，测试《世界顶尖的暗杀者转生为异世界贵族》（328313）。音量设为零，核对视频呈现计数、音频解码计数和时间进度，不验证扬声器输出。

| 场景 | 应用直连 | 启用本机 HTTP 代理 |
| --- | --- | --- |
| 第 1 集，mifun 和 DM84 自动选源复测 | DM84 线路 2，30.5 秒 | DM84 线路 2，30.3 秒 |
| 第 2 集，单独启用 mifun | 线路 2，4.5 秒 | 线路 3，4.5 秒，线路 2 返回 403 |
| 第 2 集，单独启用 DM84 | 线路 2，4.8 秒 | 线路 2，4.7 秒 |

第 1 集首次对照未通过，直连未出画，代理组测试抛出异常。复测取消隐藏启动并增加播放器状态采样。第 2 集是开播检查。上述两组在调整多规则排队前执行。代理组进程同时存在回环和外部 HTTPS 连接，无法从连接数证明每个媒体分片的路径。

调整排队后，第 1 集同时启用 DM84、Fantuan、mifun、AGE、cyfz、dalvdm、LMM、lzizy、xzh、zakoway、guangsu、mdzy。直连选中 Fantuan，10.2 秒首帧，播放到 30.3 秒，呈现 730 帧。代理组选中 DM84 线路 2，11.4 秒首帧，播放到 30.0 秒，呈现 694 帧。此前代理组一次选到 mdzy 后未达到 30 秒。单次成功无法证明所有来源稳定。

在 Windows 上构建 tests/Kazumi.Smoke 后分别运行以下命令。每次使用新进程。省略 --together 可逐条测试。将 --first 换成 --second 可测试第 2 集。

```powershell
Kazumi.Smoke.exe --live-rules --window --first --together --sustain mifun DM84
Kazumi.Smoke.exe --live-rules --window --first --together --sustain --proxy mifun DM84
```
