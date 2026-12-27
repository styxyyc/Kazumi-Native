# Windows 版本记录

所有版本按提交保存在 [windows 分支](https://github.com/styxyyc/Kazumi-Native/tree/windows)。版本号对应 `Directory.Build.props`。此处记录可用能力与升级注意事项，详细测试环境见 [验证记录](docs/VERIFICATION.md)。

## 0.2.0 · 来源与分集

- 多条规则、仓库、文件和分享文本导入，启停排序、编辑、回退和离线测试。
- 新增 API 1 至 10、XPath 与 JSON 混合、模板、静态网页媒体识别、跨站检索和自动匹配。
- 多来源、单集绑定、偏移核对、解码试播、卡顿检测和失败回退。移除来源保留观看记录。
- 旧版规则升级后默认停用。详见 [来源使用说明](docs/SOURCES.md)。

## 0.1.0 · 桌面预览

- 建立 WPF 主窗口、首页、时间表、搜索、媒体库和设置，支持独立的离线本地检索。
- 支持单季目录、视频与同名字幕导入，手动关联 Bangumi 条目，追番、续看和相邻集连播。
- 通过 LibVLC 播放本地资源或 HTTPS 直链，提供音轨、字幕、倍速、全屏和键盘操作。
- 支持单条 API 10 双 API、GET、delimited 规则。包含自制静音测试片和自动化测试。
- [跨平台功能对照](docs/Windows-Gaps.md) 以此版本为基线。
