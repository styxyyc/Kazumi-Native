# Kazumi Native for Windows

[版本记录](CHANGELOG.md) · [开发计划](docs/PLAN.md) · [跨平台功能对照](docs/Windows-Gaps.md) · [验证记录](docs/VERIFICATION.md) · [许可声明](docs/NOTICE.md)

Windows 10/11 x64 预览版 0.1.0。解压整个文件夹，运行 `Kazumi.exe`。请保留同目录的运行时、Assets 和 libvlc 子目录。无需安装 VLC、Rust 或 .NET SDK。预览版未签名。

## 第一次使用

- 点「添加媒体」中的「播放测试片」试播 40 秒静音短片《暮色湖畔》。试播不计入历史。也可以将一个视频、多个视频或单季文件夹拖入窗口，查看识别出的顺序和字幕后再入库。只扫描文件夹第一层，按一部作品处理。
- 本地媒体以原路径引用，不复制、不移动视频。请保留文件位置。支持同名字幕，例如 `S01E02.zh.srt`。在详情页可匹配番剧资料或换源，换源会替换整组来源，按集号沿用进度。
- 搜索或浏览时间表，在详情页点「追番」保存作品。「选择来源」可以绑定本地文件、HTTPS 直链或已导入的兼容规则。Bangumi 只提供资料，未自带任何正片或规则。
- 「设置」可关闭在线资料、调整续播与连播，或导入一条可信规则。当前支持 API 10、双 API 模式、GET 查询、delimited 格式、HTTPS 直链。网页解析、脚本、登录态和受保护视频均未接入。第三方站点随时可能变化。
- 播放器中可选集、切换字幕和音轨、载入本地字幕、调节速度。双击画面或按 F 切换全屏，空格暂停，左右键跳转 10 秒，上下键调音量，M 静音，Esc 返回。缺少相邻集数会停下。

## 桌面操作

Ctrl + O 选择视频，Ctrl + K / Ctrl + F 进入搜索，Ctrl + 1 到 4 切换主入口。Alt + 左键或鼠标侧键返回。F5 重新读取资料，仍使用有效期内的缓存。首页精选可以点圆点或左右箭头切换。已播放的未完成作品出现在继续观看片架。

## 数据与联网

媒体库、原文件路径、观看记录、规则和播放链接保存在 `%LOCALAPPDATA%\Kazumi.Native` 的 library.json 及上一版 .bak 中，未加密。不要导入敏感链接，不要公开该目录。移除来源不删除原视频。缓存目录为 bangumi 和 artwork。关闭程序后可以备份整个目录。

默认联网获取 Bangumi 资料和 AniList 横幅。手动在线搜索时发送输入的关键词。匹配资料时不会自动发送原始文件名。本地检索留在本机。调用规则前需主动搜索，第三方服务器可收到搜索词、请求和网络地址。播放链接与播放列表由 LibVLC 处理，只使用可信且有权访问的资源。关闭在线资料不会禁止手动播放网络视频或主动调用已安装的规则。

## 源码构建与复核

在 Windows x64 用 .NET 10 SDK 打开 `Kazumi.slnx` 或运行以下命令。首次还原需要访问 NuGet。

```powershell
dotnet build Kazumi.slnx -c Release
dotnet run --project tests/Kazumi.Tests -c Release
dotnet run --project tests/Kazumi.Smoke -c Release
dotnet run --project tests/Kazumi.Smoke -c Release -- --online
./publish.ps1
```

窗口测试需要交互桌面，独立测试目录在 `.builds`。联网测试取决于公开接口。构建产物位于 `out`。获取此分支的源码可运行 `git clone --branch windows --single-branch https://github.com/styxyyc/Kazumi-Native.git`。

![Windows 首页](docs/screenshots/home.png)
