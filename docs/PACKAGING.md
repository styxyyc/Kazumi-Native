# Windows 打包与签名

发布仓库为 `styxyyc/Kazumi-Native`，分支为 `windows`。版本源为 `Directory.Build.props`。标签使用 `windows-v主.次.修订`。当前渠道为 Windows 预发行版，保留其他平台的 Latest。

## Windows 图标

在 PowerShell 7 的 STA 线程中运行 `./installer/Build-Icon.ps1`。脚本按 [Foot.svg](../installer/Brand/Foot.svg) 的轮廓显示 [应用原图](../src/Kazumi/Assets/AppIcon.png) 的播放键，使用 [Light.png](../installer/Brand/Light.png) 的原始透明度和日间颜色。前景和阴影统一缩放，保留折面比例与色彩。

应用、开始菜单、卸载项与安装向导共用 `src/Kazumi/Assets/Kazumi.ico` 的 18 档尺寸（16 至 256 像素）。向导正文的 `WindowsMark.png` 与随包 README 的 `docs/screenshots/icon.png` 直接复用 256 像素帧。使用 `./installer/Build-Icon.ps1 -Check` 在原环境检查所有输出。

## 本机打包

使用 Windows x64、PowerShell 7、.NET 10 SDK 和系统 Windows Installer。构建 MSI 还需要 Visual Studio 或 Build Tools 的 x64 C++ 桌面工作负载及 Windows 10 或 11 SDK。编译时静态链接 C++ 运行库，安装向导可独立于主程序运行。第一次运行要连接 NuGet。打包脚本把 [WiX Toolset 4.0.6](https://www.nuget.org/packages/wix/4.0.6) 放在项目的 `.builds/wix4`，不改全局工具。开发时可以单独构建解决方案。

```powershell
./publish.ps1
./verify.ps1 -Online -Recovery -Background -Stress -Installer
```

- `publish.ps1` 在新目录中构建，拷贝说明与许可，再生成两个独立的 x64 文件。MSI 内嵌安装所需的所有文件，ZIP 只包含可直接运行的程序和便携清单。`out` 中每种文件均附独立的 `.sha256`。同版本的原本机输出目录移动到 `.builds` 中保留。
- `verify.ps1 -Package` 核对版本、安装器身份、更新选择、ZIP 字节及便携清单，测试前一版本的替换与恢复（若有旧包），并用刚解压的运行时试播，检查网页解析和首帧选源。加上 `-Audio` 可在开发版和解压后的便携版分别检查音轨、输出和换线。`-Offline` 跳过还原，需要已经还原的 .NET 依赖和 WiX。
- `-Installer` 包含 `-Package`，需要交互桌面。使用 [Windows Installer 管理映像](https://learn.microsoft.com/en-us/windows/win32/msi/administrative-installation)展开实际 MSI，核对每个文件的 SHA-256。另用同一模板生成两个最小测试产品和一个完整的测试包，在当前账户临时登记随机测试标识，程序目录和菜单目录位于 `.builds/msi`。测试浅深色向导、目录输入、系统选取与取消、中文空格路径、修复、事务回滚、升级、拒绝降级、静默指定路径和卸载。完整测试包在安装进行中取消并检查提示只渲染一行，再安装到自选目录并核对全部文件。保留非产品文件，最后移除测试目录。失败时参考本地日志，勿公开含有个人路径的原始日志。

## Windows Installer

默认安装位置为当前用户的 `%LOCALAPPDATA%\Programs\Kazumi Native`，首次安装可修改。安装器创建开始菜单快捷方式，在 `HKCU\Software\styxyyc\KazumiNative\Installer` 下记录版本、目录和组件，同时在 Windows Installer 中登记安装位置。媒体库、规则、设置、视频与凭据不属于安装器。

[原生安装向导](../installer/ui/Wizard.cpp)使用 Windows Installer 的[内嵌界面](https://learn.microsoft.com/en-us/windows/win32/msi/using-an-embedded-ui)。资源只包括应用图标，两种外观跟随系统。界面和[执行阶段](../installer/ui/Validate.cpp)共享[目录检查](../installer/ui/Destination.cpp)。执行阶段只包含一个即时检查动作，按当前用户的权限校验目录并交给 Windows Installer 写入。未添加服务或计划任务。

首次静默安装可在 MSI 所在目录执行下列命令，示例目录可改成其他可写的新目录。后续升级无需指定路径。

```powershell
msiexec.exe /i "Kazumi-1.0.5-win-x64.msi" /qn /norestart INSTALLFOLDER="D:\Apps\Kazumi Native"
```

产品系列标识跨版本固定，每个版本有独立产品标识，每个文件按相对路径分配稳定组件。新版本安装完成后、事务结束前移除旧产品，保留 [Windows Installer 回滚](https://learn.microsoft.com/en-us/windows/win32/msi/removeexistingproducts-action)能力。不要复用已经公开的版本号替换文件。

## 正式签名

当前公开版本没有 Authenticode 签名。SHA-256 仅核对文件完整性。发布者拥有可信的代码签名证书和时间戳服务后，可使用 Windows SDK 的 [SignTool](https://learn.microsoft.com/en-us/windows/win32/seccrypto/signtool) 做带时间戳的签名及验证。私钥保留在本机证书存储或受信设备中，勿提交证书文件、私钥或口令。

```powershell
./verify.ps1 -Installer -RequireSignature -SigningThumbprint $env:KAZUMI_CERT_THUMBPRINT -TimestampServer $env:KAZUMI_TIMESTAMP_URL
```

指纹用于在当前用户的个人证书存储中选择证书。文件摘要和 RFC 3161 时间戳均使用 SHA-256。签署本项目的 `Kazumi.exe`、`Kazumi.dll`、`Kazumi.Core.dll`、`KazumiWizard.dll` 和 `KazumiDirectory.dll`，打包后再签署 MSI。签名检查会验证信任链、签名者一致性及时间戳。第三方文件保留原样。签名或验证失败将停止打包。

## 上传与更新索引

1. 先更新 README、CHANGELOG 及 `docs/releases/windows-v版本.md`。检查 Git 暂存内容，提交到 `windows` 并推送。从该提交重新构建，核对组件的版本和提交号。
2. 创建 Windows 专用预发行版，指定该提交、`--prerelease` 与 `--latest=false`。上传 MSI、ZIP 和两份校验文件。核对标签、文件大小、GitHub 摘要及其他平台 Latest。
3. 将已公开的实际资产信息写入 `updates/windows.json` 并推送。用本版更新器下载两种文件，核对摘要并验证解压。下载入口使用带版本的直接链接，主按钮指向 MSI。
4. 复核默认分支 README、Windows 按钮与使用指南，避免修改其他平台的版本或链接。
