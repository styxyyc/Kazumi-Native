# Android 0.2.0 验收记录

调试版 versionCode 2。assembleDebug、testDebugUnitTest、lintDebug 通过，15 项测试全部通过。Lint 无错误，保留两条方向相关警告。

## MuMu Android 12L（API 32）

- 从 0.1.0 覆盖升级，收藏、HTTPS 来源和历史保留。检查了 390dp 和 360dp 布局。
- 文件导入三集 JSON，默认禁用。启用并开启自动匹配后第 2 集播放，第 4 集缺失时提示手选。将来源第 1 集绑定到第 13 集，后续映射至 14、15。
- 用受控 HTTPS 响应实测 API 10 搜索、分集、静态 HTML 解析及媒体播放。素材为授权短片，与目录条目无关。首选线路返回 404 后自动切换，进度从 29.706 秒继续至 31.692 秒。删除规则后其他来源与进度保留。
- 最终安装包多选本地 H.264 文件，第 2 集在 80.024 秒退出，强停重启后续播至 81.171 秒，诊断显示首帧成功。切至第 3 集从头播放，第 2 集仍保存约 81 秒。
- 关闭系统代理后仅启用资料代理，Bangumi 搜索返回两季，部分封面未加载。代理仅覆盖目录 API。

## 验证边界

未在实体手机或实际第三方番剧站点验收。粘贴导入、跨站并发搜索、HLS 和音频焦点仍需专项回归。规则格式见[使用说明](SOURCES-020.md)。

[导入](screenshots/import020-thumb.png) · [偏移](screenshots/mapped020-thumb.png) · [网络播放](screenshots/apiPlay-thumb.png) · [故障切换](screenshots/fallback020-thumb.png) · [续播](screenshots/v2resume-thumb.png) · [切集](screenshots/v2next-thumb.png)
