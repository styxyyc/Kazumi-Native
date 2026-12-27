# 非官方版本声明与许可

**Kazumi Native 0.2.1 · 2026-12-27 · iOS / iPadOS**

这是由 Kazumi Native 贡献者独立维护的 Swift 原生实现。项目参考 [Predidit 及贡献者维护的 Kazumi](https://github.com/Predidit/Kazumi) 的功能设计、规则格式和交互流程。与 Kazumi 官方团队没有隶属关系，未获其背书。需要原版客户端请访问 [kazumi.app](https://kazumi.app/)。本项目的问题请在本仓库反馈，避免把本版本的行为归因于上游。

## 来源和改动

| 对象 | 依据与处理方式 |
| --- | --- |
| Kazumi | 参考 [2.5.1 的固定版本](https://github.com/Predidit/Kazumi/tree/3f28ae8b90579a71b5d28e3c7e588fb578c78566) 和 [GPL 第 3 版许可](https://github.com/Predidit/Kazumi/blob/3f28ae8b90579a71b5d28e3c7e588fb578c78566/LICENSE)。原项目权利归各贡献者所有。 |
| Kazumi Native | © 2026 Kazumi Native 贡献者。2026-12-27 的移动版使用 SwiftUI 重建导航与界面，采用 AVFoundation、AVKit 和 VideoToolbox 处理播放与画面，重新实现媒体库、分集、数据同步和规则解析。0.2.0 增加首页轮换和按启用顺序自动匹配来源。0.2.1 改进剧照匹配、自动选源、续播入口与日期切换。具体差异见[功能对照](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/FEATURE_PARITY.md)和[变更记录](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/CHANGELOG.md)。 |
| KazumiRules | [独立规则仓库](https://github.com/Predidit/KazumiRules/tree/c825b5b49d1628c4d56687f619da5ce740a17cae)采用 [MIT 许可](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Licenses/KazumiRules-MIT.txt)，© 2024 Predidit。本仓库未附带可用站点规则合集、用户安装的规则或站点会话。 |
| 图标与字体 | [上游美术说明](https://github.com/Predidit/Kazumi#美术资源)列明官方图标归 Yuquanaaa 所有，需单独获得授权。本项目使用自行设计的[分层图标](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Kazumi/Kazumi.icon)及系统字体，不打包官方角色插画、图标或 Mi Sans 字体。 |
| 演示及界面截图 | 《暮色湖畔》为本项目制作的静音演示片。播放截图使用《Big Buck Bunny》无声节选，© 2008 Blender Foundation，详见[素材归属和许可](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/THIRD_PARTY_LICENSES.md)。画面中出现的番剧海报、剧照、标志与条目资料等第三方内容，权利归各自权利人所有。 |

## 软件许可和再分发

本项目程序采用 **GNU General Public License, version 3**。随附的 [LICENSE](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/LICENSE) 为完整英文许可文本。以下提示方便维护者核对，不增加额外许可条件。

- 分发源代码时，随附许可全文，保留适用的版权、许可及无担保声明。提供修改版本时，醒目标明修改内容和日期，依 GPLv3 授予接收者相应权利，并遵守适用的交互界面声明要求。参阅第 4、5 条。
- 向他人分发 IPA 或其他二进制前，按第 6 条选择适用的方式提供该版本完整的对应源代码及必要的构建脚本，并在适用时提供安装信息。若通过网络提供下载，应确保接收者也能按相应条件取得源码。单独给出接收者无权访问的私有仓库链接，无法让对方取得源码。
- 不把个人开发证书、私钥、授权令牌或用户数据库作为源码交付。对照[第三方归属](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/THIRD_PARTY_LICENSES.md)逐项核实实际随包分发的资源、许可与声明。软件许可不授予任何第三方内容、商标、服务接口或账号的使用权。
- 在适用法律允许的范围内，软件按现状提供，不保证满足特定用途、持续可用或完全无误。无担保及责任限制见 GPLv3 第 15 至 17 条。适用法律规定的不可排除权利不受影响。

## 媒体、缓存与隐私

应用不托管番剧正片，不提供付费账号或视频访问权限。Bangumi 提供条目资料。媒体由使用者选择，规则只描述如何读取相应来源。请遵守所在地法律、服务条款和权利人的授权范围，仅播放、缓存、下载和分享有权使用的内容。请勿利用本工具规避访问控制、付费限制或数字版权管理。

[上游 README 的免责声明](https://github.com/Predidit/Kazumi#免责声明)另有关于使用所产生数据与缓存的提示，要求在 24 小时内清理，延长使用应取得相关权利人授权。这是上游对内容使用的提示，与 GPLv3 的软件许可分别适用。**24 小时不构成未经许可使用内容的宽限期。** 本客户端没有统一的 24 小时自动删除功能。可按[清理操作](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/使用说明.md#清理海报和缩略图)分别移除网络缓存和本地视频副本。

本地播放无需账号。浏览目录、启用第三方来源、投屏、在线识别及同步等操作可能将对应信息发送给外部服务。详见[本机数据与联网说明](https://github.com/styxyyc/Kazumi-Native/blob/d4ee954dd1da470211fb71e52f7a3b03073e1b79/Documentation/Privacy.md)。反馈问题时请去除账号、媒体链接参数、凭据、设备标识和私人文件名。权利人如对仓库内容有异议，可通过仓库维护者的 GitHub 联系渠道提供相关文件路径和权利依据，请勿公开敏感资料。
