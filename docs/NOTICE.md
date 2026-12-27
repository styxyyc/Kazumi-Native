# Kazumi Native for Windows

本作基于 [Kazumi Native](https://github.com/styxyyc/Kazumi-Native) 的设计、图标与原创样片，由 Kazumi Native 贡献者于 2026-12-27 为 Windows 独立开发。此版本以 C# 和 WPF 重写客户端、资料与本机媒体管理、规则解析和播放集成。程序依 [GNU GPL v3](https://github.com/styxyyc/Kazumi-Native/blob/windows/LICENSE) 分发，不提供担保。与 [Kazumi](https://github.com/Predidit/Kazumi) 及其官方团队没有隶属关系，不内置番剧正片或站点规则。

- 图标和 40 秒静音短片《暮色湖畔》来自 Kazumi Native。文档截图包含运行时取得的公开封面，仅用于界面说明，权利归原权利人。上游原始声明见源代码 docs/Native-NOTICE.md 和 docs/Native-THIRD_PARTY_LICENSES.md。
- 使用 [LibVLCSharp 3.10.2](https://www.nuget.org/packages/LibVLCSharp.WPF/3.10.2) 和 [LibVLC Windows 3.0.24](https://www.nuget.org/packages/VideoLAN.LibVLC.Windows/3.0.24)。版权归 VideoLAN 及其贡献者。[LibVLCSharp 源码](https://code.videolan.org/videolan/LibVLCSharp)、[VLC 源码与许可](https://www.videolan.org/vlc/download-sources.html)。二者采用动态链接，随附插件各有相应许可。
- [KazumiRules](https://github.com/Predidit/KazumiRules) 为规则格式参考。原规则仓库 © 2024 Predidit，MIT。
- [Bangumi](https://bangumi.tv) 的公开接口和 [AniList](https://anilist.co) 的图片服务在运行时提供资料。条目、海报和横幅归各自权利人。请仅使用有权访问的视频和可信规则。Windows 源码在 windows 分支独立维护。

- [Html Agility Pack 1.13.2](https://github.com/zzzprojects/html-agility-pack) 用于解析 HTML，随附 [MIT 许可](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/HtmlAgilityPack-LICENSE.txt)。
- [Microsoft.Web.WebView2 1.0.4258.31](https://www.nuget.org/packages/Microsoft.Web.WebView2/1.0.4258.31) 用于隔离网页文档。SDK 声明位于发布包的 WebView2-LICENSE.txt 和 WebView2-NOTICE.txt。系统 WebView2 Runtime 不随程序分发。

- 本地文字识别使用 [TesseractOCR 5.5.11](https://www.nuget.org/packages/TesseractOCR/5.5.11) 和简体中文、日语、英语语言包 1.0.0，Apache License 2.0。其原生 Tesseract 与 Leptonica 组件的许可随发行包提供，文件名为 OCR-tesseract.txt 与 OCR-leptonica.txt。[三语模型来源](https://github.com/tesseract-ocr/tessdata_fast)。
- Microsoft.Extensions.DependencyInjection.Abstractions、Microsoft.Extensions.Logging.Abstractions、Microsoft.Extensions.ObjectPool © Microsoft Corporation 及 .NET Foundation 贡献者，MIT 许可见包内 Microsoft.NETCore.App 许可文件，各自的附加声明随包提供。
- 用户可选 [trace.moe](https://trace.moe/) 识别预览图、[弹弹play](https://www.dandanplay.com/) 获取授权弹幕、[TMDB](https://www.themoviedb.org/) 获取剧照。This product uses the TMDB API but is not endorsed or certified by TMDB. TMDB 标志取自 Kazumi Native 上游声明。各在线服务及资料归相应权利人。
- Windows 系统媒体服务通过 [Microsoft.Windows.SDK.NET.Ref](https://www.nuget.org/packages/Microsoft.Windows.SDK.NET.Ref/10.0.19041.57) 和 WinRT.Runtime 接入，© Microsoft Corporation。参见 [Windows SDK 许可](https://aka.ms/WinSDKLicenseURL)。
- Windows 安装包使用 [WiX Toolset 4.0.6](https://www.nuget.org/packages/wix/4.0.6) 构建。WiX 命令行工具只用于打包，安装与卸载交给 Windows Installer。
- [mpv](https://mpv.io/) 和 [Syncplay](https://syncplay.pl/) 为可选外部程序或服务。本项目提供交接或协议支持，发布包不含这些程序。可选图片加速由 [wsrv.nl](https://wsrv.nl/) 提供。
