# Kazumi for Windows 1.0.6

[下载 Windows x64 安装包](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.6/Kazumi-1.0.6-win-x64.msi) · [MSI 校验值](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.6/Kazumi-1.0.6-win-x64.msi.sha256) · [便携 ZIP](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.6/Kazumi-1.0.6-win-x64.zip) · [ZIP 校验值](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.6/Kazumi-1.0.6-win-x64.zip.sha256)

## 1.0.6 · 公开资料加速与真实线路选源

- 「设置 → 代理与图片」新增公开资料「仅直连」，可与图片、资料镜像分开设置。原站慢时，资料等 800 毫秒、公开图片等 600 毫秒即尝试备用，只有通过内容校验的结果才会写入缓存。
- 默认规则仓库增加 GitCode，显示索引实际来自哪里。离线时可查看七天内的上次有效索引。自定义仓库与已指定的代理保持独立。
- 自动选源排除明显短于本集的提示视频。缺少时长资料时，不自动选取已知不足五秒的规则视频，仍可手动确认。试播结果区分网页超时、站点拒绝、媒体无效和没有出画。
- 新增真实在线测试入口，逐集记录候选、首帧、播放进度和音视频解码。网络与站点状况会变化，个别线路仍有超时或播放中断。

### 使用提示

应用默认沿用已有连接配置。若需要停用公开资料和图片的系统 HTTP 代理，可在「设置 → 代理与图片」选择「仅直连」。镜像开关、系统 VPN、账号、下载和视频连接保持独立。

公开素材和默认仓库可向备用服务发送公开路径，启用的规则会收到搜索词。自动选源会使用网络流量。请只启用可信且有权使用的服务。

本次用同一部番剧抽测了官方仓库的 14 条规则。mifun 与 DM84 的第 1、2 集均有出画和音频解码记录，也出现过超时。仅拿到播放清单、响应头或提示短片不计为成功。详情见[实测记录](https://github.com/styxyyc/Kazumi-Native/blob/windows-v1.0.6/docs/VERIFICATION.md)。

适用于 Windows 10 1809 及以上、Windows 11 x64。测试机为 Windows 10，尚未在独立无代理宽带和 Windows 11 真机完成全流程验证。动态网页需要 WebView2 Runtime。两种包均未签名，请核对 SHA-256。安装版可自选首次安装目录，升级沿用原位置。便携版请解压到独立可写目录。
