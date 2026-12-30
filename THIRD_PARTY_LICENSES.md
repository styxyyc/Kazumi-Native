# 来源与归属

本客户端使用 [GNU GPL 第 3 版](LICENSE)。[项目声明](NOTICE.md)说明了参考版本、修改日期、上游美术授权边界及二进制再分发要求。外部服务按各自的条款运行。

- [Kazumi](https://github.com/Predidit/Kazumi/tree/2.5.1)，Predidit 及贡献者，GNU GPL v3。参考实现与协议，未打包原 Flutter 客户端、品牌形象或私有凭证。许可原文见 [LICENSE](LICENSE)。
- [KazumiRules](https://github.com/Predidit/KazumiRules)，© 2024 Predidit，MIT，许可见 [KazumiRules-MIT.txt](Licenses/KazumiRules-MIT.txt)。规则来自用户导入或远端仓库。
- [violetACER/kazumirules](https://github.com/violetACER/kazumirules/tree/cb9915999b16802cd47e0c8d4a9ed08e42c6cddf) 的 FQDM、blbl、yhdmat 和 [JHeyzo/KazumiRules](https://github.com/JHeyzo/KazumiRules/tree/90aafd25a187673822a13d911b6b2e0b1c2fd1b9) 的 guangsu 作为可选静态规则随 iPhone、iPad 和 Mac 应用提供。保留原字段并补充上游路径与版本，许可原文见 [MacRulePicks-MIT.txt](Kazumi/Resources/MacRulePicks-MIT.txt)。
- [Bangumi API](https://github.com/bangumi/api) 和 Bangumi 用户贡献的条目资料由公共网络接口运行时提供，图片与作品归各自权利人。界面截图仅用于功能说明和开发验收。
- 《[Big Buck Bunny](https://peach.blender.org/about/)》© 2008 Blender Foundation / [www.bigbuckbunny.org](https://www.bigbuckbunny.org/)，[CC BY 3.0](https://creativecommons.org/licenses/by/3.0/)。播放器截图来自在 Mac 客户端和移动设备模拟器中播放的无声节选，按文档尺寸缩放并保留应用控件。应用和仓库均未附带该影片。视频轨取自[克拉根福大学 ITEC 开放数据集](https://dash.itec.aau.at/dash-dataset/)。
- [Firecore](https://firecore.com/infuse) 的 Infuse 是可选外部应用。使用第三方播放 URL 协议，不使用其品牌图形与 UI 资产。
- 使用 Apple SDK 和随系统提供的 libxml2。未集成 Flutter、mpv、第三方跟踪或广告 SDK。
- [The Movie Database](https://www.themoviedb.org/about/logos-attribution) 剧照服务为可选项。设置和关于使用 TMDB 官方提供的 [Blue Short 标识原件](https://www.themoviedb.org/assets/v4/logos/v2/blue_short-8e7b30f73a4020692ccca9c88bafe5dcb6f8a62a4c6bc55cd9ba82bb2cd95f6c.svg)，标识及在线图片权利归原权利人。使用时需遵守 [TMDB 条款](https://www.themoviedb.org/api-terms-of-use)。This product uses the TMDB API but is not endorsed or certified by TMDB.
- [trace.moe API](https://github.com/soruly/trace.moe-api/blob/master/docs/docs.md) 用于可选的截图识别，候选片名使用其返回的 AniList 信息。受[服务条款](https://github.com/soruly/trace.moe-api/blob/master/docs/terms.md)约束，目前用于个人非商业使用。应用不加载或分发接口提供的片段。
- [弹弹play 开放弹幕网络](https://www.dandanplay.com/)为可选的弹幕搜索和分集匹配服务。使用方应先获得[接入许可](https://doc.dandanplay.com/open/)。工程不包含通用凭据或服务返回的弹幕数据。测试使用自制示例。

## Anime4K · Mac 可选画面增强

Mac 播放器将 bloc97 的 [Anime4K v4.0.1 Upscale CNN x2 S 着色器与权重](https://github.com/bloc97/Anime4K/blob/4029bf701ecaa15f163cdc49cffe5501c1acf410/glsl/Upscale/Anime4K_Upscale_CNN_x2_S.glsl)移植到 Metal，使用现有 SDR 颜色转换和画幅规划，并在输出时合并像素重排与缩放。[仓库许可](https://github.com/bloc97/Anime4K/blob/4029bf701ecaa15f163cdc49cffe5501c1acf410/LICENSE)和着色器文件均采用 MIT 许可。两处版权声明如下，许可正文相同。

```text
MIT License

Copyright (c) 2019 bloc97

Copyright (c) 2019-2021 bloc97
All rights reserved.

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
```
