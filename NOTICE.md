# 项目声明与素材归属

**Kazumi Native · HarmonyOS 0.1.0**　2026 年 12 月 28 日

© 2026 Kazumi Native 贡献者。本项目独立维护，与 Kazumi 官方团队没有隶属或背书关系。HarmonyOS 分支使用 ArkTS、ArkUI、Stage 和系统 AVPlayer 实现界面、检索、媒体库、规则检查、选集和续播，独立提供构建工具、主机测试和说明。各平台对照见[参考版本](docs/IOS.md)。

## 软件

- [Kazumi](https://github.com/Predidit/Kazumi/tree/3f28ae8b90579a71b5d28e3c7e588fb578c78566) 由 Predidit 及贡献者维护。项目参考其功能、规则格式及交互流程。上游软件采用 GNU GPL v3。
- HarmonyOS 分支程序采用 **GNU General Public License, version 3**，随附 [LICENSE](LICENSE)。程序按现状提供，不提供担保。[发布标签](https://github.com/styxyyc/Kazumi-Native/tree/harmonyos-v0.1.0)包含相应源代码、测试与构建脚本。
- [KazumiRules](https://github.com/Predidit/KazumiRules/tree/c825b5b49d1628c4d56687f619da5ce740a17cae) 为独立的规则仓库。© 2024 Predidit，采用 [MIT 许可](Licenses/KazumiRules-MIT.txt)。应用通过用户操作读取公开 JSON，HAP 中不预装可用站点规则、用户规则或会话。请遵守各来源的许可与访问条件。

## 图标、服务和示例

- 使用 Kazumi Native 自行设计的[项目图标](https://github.com/styxyyc/Kazumi-Native/blob/7633653d235522a36d50de9b00715af31bb9a9ee/docs/screenshots/icon.png)、HarmonyOS 系统字体及符号。未打包上游官方角色形象、官方图标或额外字体。项目美术背景见[移动版声明](https://github.com/styxyyc/Kazumi-Native/blob/23f317de65828b7ae7922dd7d03d8de41d276b0e/NOTICE.md)。
- [Bangumi](https://github.com/bangumi/api) 提供公开片目、分集、评分和封面。[AniList](https://anilist.co/) 提供可选的作品横幅。作品资料、图片、标志等权利归相应权利人。截图仅用于界面说明和测试，应用运行时按需加载资料。
- 《暮色湖畔》是 Kazumi Native 制作的静音片段。播放器预览使用该片的静帧和模拟控制状态。未将测试片、剧集、海报快照或测试入口打包到 HAP。
- 构建使用本机华为工具链，HAP 不含开发者私钥、签名证书或计算机端运行服务。
