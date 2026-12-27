# Windows 版本与更新

Windows 使用单独的 `windows-v主.次.修订` 标签。Windows 预发行版不修改仓库的 Latest。仅从 [Kazumi Native 的 Releases](https://github.com/styxyyc/Kazumi-Native/releases) 获取 x64 MSI 或便携 ZIP，其他平台的包与分支源码都不会被选中。

## 首次安装

[下载 x64 安装包](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.0/Kazumi-1.0.0-win-x64.msi) · [MSI 校验值](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.0/Kazumi-1.0.0-win-x64.msi.sha256) · [便携 ZIP](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.0/Kazumi-1.0.0-win-x64.zip) · [ZIP 校验值](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.0/Kazumi-1.0.0-win-x64.zip.sha256) · [预发行说明](https://github.com/styxyyc/Kazumi-Native/releases/tag/windows-v1.0.0)

- **安装版**　双击 MSI 确认安装，从开始菜单打开 Kazumi Native。程序位于 `%LOCALAPPDATA%\Programs\Kazumi Native`，在 Windows「设置 → 应用」中卸载。
- **便携版**　完整解压 ZIP 到独立可写目录，运行 `Kazumi.exe`。保留 `Kazumi.portable`、运行时和全部随附文件。退出后可以移除这个目录。
- 从便携版迁移时，先退出并备份 `%LOCALAPPDATA%\Kazumi.Native`，再运行 MSI。两种版本共用这一数据目录，保留播放进度和片单。安装和卸载均不清除用户媒体库。

## 在应用里更新

从 0.2.1 起，在「设置 → 软件更新」点「检查更新」。默认包含预发行版，可关闭。启动时检查默认关闭，启用后按 24 小时间隔查询。关闭自动检查仍可手动检查。应用不需要 GitHub 账号或访问令牌。

1. 查看新版本的说明与包大小，点击「下载更新」。可以取消，未通过校验的包不会用于安装。
2. 先关闭播放器。安装版选择「退出并安装」，应用重新校验摘要、产品系列和版本，打开 Windows 安装向导。完成后从开始菜单打开。安装版保留当前更新包供修复，下一版本启动后仅清理已核实的旧安装缓存。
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
