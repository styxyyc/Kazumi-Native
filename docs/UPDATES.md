# Windows 版本与更新

Windows 使用单独的 `windows-v主.次.修订` 标签。Windows 预发行版不修改仓库的 Latest。仅从 [Kazumi Native 的 Releases](https://github.com/styxyyc/Kazumi-Native/releases) 获取 x64 MSI 或便携 ZIP，其他平台的包与分支源码都不会被选中。

## 从旧版升级

建议先退出正在播放的窗口再更新。若旧版曾在切换画质后失声，Windows 可能会保留 Kazumi 的静音状态。播放时按提示点扬声器或按 M 即可恢复。系统总音量保持不变。若固定的任务栏图标仍带旧白底，可在退出后取消固定，再从新版开始菜单重新固定。

## 首次安装

首次安装遇到回滚目录不可用提示时，请选择其他磁盘或使用便携 ZIP。不要自行删除 Config.Msi、修改其权限或禁用回滚。安装器不会改变系统目录权限。

[下载 x64 安装包](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.8/Kazumi-1.0.8-win-x64.msi) · [MSI 校验值](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.8/Kazumi-1.0.8-win-x64.msi.sha256) · [便携 ZIP](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.8/Kazumi-1.0.8-win-x64.zip) · [ZIP 校验值](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.8/Kazumi-1.0.8-win-x64.zip.sha256) · [预发行说明](https://github.com/styxyyc/Kazumi-Native/releases/tag/windows-v1.0.8)

- **安装版**　双击 MSI，在「安装位置」输入路径或点「浏览…」。默认值为 `%LOCALAPPDATA%\Programs\Kazumi Native`。点击「安装」，完成后可直接打开 Kazumi。
- **便携版**　完整解压 ZIP 到独立可写目录，运行 `Kazumi.exe`。保留 `Kazumi.portable`、运行时和全部随附文件。退出后可以移除这个目录。
- 从便携版迁移时，先退出并备份 `%LOCALAPPDATA%\Kazumi.Native`，再运行 MSI。两种版本共用这一数据目录，保留播放进度和片单。安装和卸载均不清除用户媒体库。

## 选择安装位置

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="screenshots/installer-dark.png">
  <img src="screenshots/installer-light.png" alt="Kazumi 安装位置、浏览和恢复默认按钮" width="596">
</picture>

- 键入完整的本地路径，如 `D:\Apps\Kazumi Native`，支持中文和空格。可指定尚未创建的目录。选择空文件夹时会直接使用。浏览到磁盘根目录或普通非空父目录时，向导会建议使用其中的 `Kazumi Native` 子目录。点击安装前以输入框显示的最终路径为准。
- 向导会显示所需空间和磁盘可用空间。首次安装需要可写的新目录或空文件夹。请避开网络共享、目录链接、便携版和媒体库。若路径过长，请改用较短路径。
- 安装后，打开「设置 → 软件更新 → 安装位置」即可在资源管理器中查看程序。便携版对应「程序位置」。同一版本的 MSI 可修复原位置缺失的文件。升级也会沿用原位置。

**已有安装想换盘**　请先退出 Kazumi，在 Windows「设置 → 应用」中卸载 Kazumi Native，再运行新版 MSI 选择新位置。卸载会保留媒体库、设置和视频。程序目录与数据目录 `%LOCALAPPDATA%\Kazumi.Native` 分开存放。

## 在应用里更新

在主窗口按 Ctrl + 逗号，选择「软件更新 → 检查更新」。可以在检查期间切换设置分类，检查结束时不会打断正在编辑的其他表单。默认包含预发行版，可关闭。启动时检查默认关闭，启用后按 24 小时间隔查询。关闭自动检查仍可手动检查。应用不需要 GitHub 账号或访问令牌。

1. 查看新版本的说明与包大小，点击「下载更新」。可以取消，未通过校验的包不会用于安装。
2. 先关闭播放器。安装版选择「退出并安装」，应用重新校验摘要、产品系列和版本，打开 Kazumi 安装向导。完成后可直接打开应用。安装版保留当前更新包供修复，下一版本启动后仅清理已核实的旧安装缓存。
3. 便携版选择「退出并更新」。检查清单和组件版本后，应用将原程序目录保留到同级备份目录，更新后在原路径重新启动。目录内有额外文件、缺少清单或没有写入权限时，改为从发布页下载并单独解压。请勿将旧版程序直接覆盖到新版目录。

## 下载中断时

0.6.0 起，下载途中连接中断或连续 45 秒没有响应时，更新器最多重新连接三次。支持分段响应的服务器需要返回与当前位置、总大小一致的字节范围。若服务器只提供完整文件，会从头下载。同一次操作最长 30 分钟。取消时丢弃临时包，下次手动下载从头开始。每次完整下载后校验整个文件。

旧版客户端若长时间停在同一百分比，可点「取消」后重新下载，或到发布页选择对应的安装包或便携包。

## 版本索引和完整性

[Windows 更新索引](https://github.com/styxyyc/Kazumi-Native/blob/windows/updates/windows.json) 只收录本仓库公开的 Windows 版本。更新器还可查询 GitHub 的[发布接口](https://docs.github.com/en/rest/releases/releases)。索引记录与发布包关联的 [GitHub 资产摘要](https://docs.github.com/en/rest/releases/assets)，并使用发布页下同名的 `.zip.sha256` 或 `.msi.sha256` 文件交叉校验。未签名预览版的 SHA-256 用于验证内容完整性，不等同于 Windows 代码签名。

更新连接只请求版本资料和用户选定的 Windows 资产，不上传本机文件、规则和观看记录。关闭应用后可先备份 `%LOCALAPPDATA%\Kazumi.Native`。若需回退程序，同时恢复对应版本的媒体库副本，避免旧版误读新格式。

0.9.0 起，存在导入副本或未完成的 BITS 任务时，媒体库使用格式 4，防止旧版覆盖这些记录。没有这些记录时继续写格式 3。若回退到更早的客户端，请先完成或取消系统下载，保存新版数据目录的备份，使用与目标版本匹配的资料库。跨平台导出文件仍采用 v1。

手动核对下载文件时，在下载目录运行下列命令，把输出同发布页校验值逐字比对。

```powershell
Get-FileHash .\Kazumi-*-win-x64.msi -Algorithm SHA256
Get-FileHash .\Kazumi-*-win-x64.zip -Algorithm SHA256
```
