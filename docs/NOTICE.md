# Kazumi Native for Windows

本作基于 [Kazumi Native](https://github.com/styxyyc/Kazumi-Native) 的设计、图标与原创样片，由 Kazumi Native 贡献者于 2026-12-27 为 Windows 独立开发。此版本以 C# 和 WPF 重写客户端、资料与本机媒体管理、规则解析和播放集成。程序依 [GNU GPL v3](https://github.com/styxyyc/Kazumi-Native/blob/windows/LICENSE) 分发，不提供担保。与 [Kazumi](https://github.com/Predidit/Kazumi) 及其官方团队没有隶属关系，不内置番剧正片。三个可选规则随客户端提供，需在用户确认后才会启用。

- 图标和 40 秒静音短片《暮色湖畔》来自 Kazumi Native。Windows 版沿用原应用图标的折面，轮廓 [Foot.svg](https://github.com/styxyyc/Kazumi-Native/blob/89caa901c2b876e3f76fd20ceb3d924209bebebe/Kazumi/Kazumi.icon/Assets/Foot.svg) 和阴影 [Light.png](https://github.com/styxyyc/Kazumi-Native/blob/89caa901c2b876e3f76fd20ceb3d924209bebebe/Kazumi/Kazumi.icon/Assets/Light.png) 来自同一项目的 macOS 分支。文档截图包含运行时取得的公开封面，仅用于界面说明，权利归原权利人。上游原始声明见源代码 docs/Native-NOTICE.md 和 docs/Native-THIRD_PARTY_LICENSES.md。
- 使用 [LibVLCSharp 3.10.2](https://www.nuget.org/packages/LibVLCSharp.WPF/3.10.2) 和 [LibVLC Windows 3.0.24](https://www.nuget.org/packages/VideoLAN.LibVLC.Windows/3.0.24)。版权归 VideoLAN 及其贡献者。[LibVLCSharp 源码](https://code.videolan.org/videolan/LibVLCSharp)、[VLC 源码与许可](https://www.videolan.org/vlc/download-sources.html)。二者采用动态链接，随附插件各有相应许可。
- 可选的声明式规则来自 [Predidit/KazumiRules](https://github.com/Predidit/KazumiRules/tree/c825b5b49d1628c4d56687f619da5ce740a17cae) 的 lzizy 1.0.2 和 [JHeyzo/KazumiRules](https://github.com/JHeyzo/KazumiRules/tree/90aafd25a187673822a13d911b6b2e0b1c2fd1b9) 的 guangsu 1.2、mdzy 1.1。两个仓库均为 MIT，规则仅描述如何读取公开接口，站点内容不包含在许可中。
- [Bangumi](https://bangumi.tv) 的公开接口和 [AniList](https://anilist.co) 的图片服务在运行时提供资料。条目、海报和横幅归各自权利人。备用公开资料使用 [Kazumi 的公开接口](https://github.com/Predidit/Kazumi/blob/6f430470b87eef55362ee535b73ecb82981561d6/lib/request/config/api_endpoints.dart) 和 [bangumi-data](https://github.com/bangumi-data/bangumi-data) 的片名索引。索引在运行时获取。请仅使用有权访问的视频和可信规则。Windows 源码在 windows 分支独立维护。

- [Html Agility Pack 1.13.2](https://github.com/zzzprojects/html-agility-pack) 用于解析 HTML，随附 [MIT 许可](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/HtmlAgilityPack-LICENSE.txt)。
- [Microsoft.Web.WebView2 1.0.4258.31](https://www.nuget.org/packages/Microsoft.Web.WebView2/1.0.4258.31) 用于隔离网页文档。SDK 声明位于发布包的 WebView2-LICENSE.txt 和 WebView2-NOTICE.txt。系统 WebView2 Runtime 不随程序分发。

- 本地文字识别使用 [TesseractOCR 5.5.11](https://www.nuget.org/packages/TesseractOCR/5.5.11) 和简体中文、日语、英语语言包 1.0.0，Apache License 2.0。其原生 Tesseract 与 Leptonica 组件的许可随发行包提供，文件名为 OCR-tesseract.txt 与 OCR-leptonica.txt。[三语模型来源](https://github.com/tesseract-ocr/tessdata_fast)。
- Microsoft.Extensions.DependencyInjection.Abstractions、Microsoft.Extensions.Logging.Abstractions、Microsoft.Extensions.ObjectPool © Microsoft Corporation 及 .NET Foundation 贡献者，MIT 许可见包内 Microsoft.NETCore.App 许可文件，各自的附加声明随包提供。
- 用户可选 [trace.moe](https://trace.moe/) 识别预览图、[弹弹play](https://www.dandanplay.com/) 获取授权弹幕、[TMDB](https://www.themoviedb.org/) 获取剧照。This product uses the TMDB API but is not endorsed or certified by TMDB. TMDB 标志取自 Kazumi Native 上游声明。各在线服务及资料归相应权利人。
- Windows 系统媒体服务通过 [Microsoft.Windows.SDK.NET.Ref](https://www.nuget.org/packages/Microsoft.Windows.SDK.NET.Ref/10.0.19041.57) 和 WinRT.Runtime 接入，© Microsoft Corporation。参见 [Windows SDK 许可](https://aka.ms/WinSDKLicenseURL)。
- Windows 安装包使用 [WiX Toolset 4.0.6](https://www.nuget.org/packages/wix/4.0.6) 构建。WiX 命令行工具只用于打包，安装与卸载交给 Windows Installer。
- [mpv](https://mpv.io/) 和 [Syncplay](https://syncplay.pl/) 为可选外部程序或服务。本项目提供交接或协议支持，发布包不含这些程序。可选图片加速由 [wsrv.nl](https://wsrv.nl/) 提供。

## KazumiRules

MIT License

Copyright (c) 2024 Predidit

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
