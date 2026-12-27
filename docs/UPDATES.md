# Windows 版本与更新

Windows 使用单独的 `windows-v主.次.修订` 标签。Windows 预发行版不修改仓库的 Latest。仅从 [Kazumi Native 的 Releases](https://github.com/styxyyc/Kazumi-Native/releases) 获取 x64 便携包，其他平台的包与分支源码都不会被选中。

## 在应用里更新

从 0.2.1 起，在「设置 → 软件更新」点「检查更新」。默认包含预发行版，可关闭。启动时检查默认关闭，启用后按 24 小时间隔查询。关闭自动检查仍可手动检查。应用不需要 GitHub 账号或访问令牌。

1. 查看新版本的说明与包大小，点击「下载更新」。可以取消，未通过校验的包不会用于安装。
2. 退出播放器，在「软件更新」确认「退出并更新」。安装前会校验文件清单、组件版本及更新包 SHA-256。
3. 应用将原程序目录保留到同级备份目录，更新后在原路径重新启动。目录内有额外文件、缺少清单或没有写入权限时，改为从发布页下载并单独解压。请勿将旧版程序直接覆盖到新版目录。

## 下载中断时

0.6.0 起，下载途中连接中断或连续 45 秒没有响应时，更新器最多重新连接三次。支持分段响应的服务器需要返回与当前位置、总大小一致的字节范围。若服务器只提供完整文件，会从头下载。同一次操作最长 30 分钟。取消时丢弃临时包，下次手动下载从头开始。每次完整下载后校验整个 ZIP。

旧版客户端若长时间停在同一百分比，可点「取消」后重新下载，或到发布页选择 Windows ZIP。

## 版本索引和完整性

[Windows 更新索引](https://github.com/styxyyc/Kazumi-Native/blob/windows/updates/windows.json) 只收录本仓库公开的 Windows 版本。更新器还可查询 GitHub 的[发布接口](https://docs.github.com/en/rest/releases/releases)。索引记录与发布包关联的 [GitHub 资产摘要](https://docs.github.com/en/rest/releases/assets)，并使用发布页下同名的 `.zip.sha256` 文件交叉校验。未签名预览版的 SHA-256 用于验证内容完整性，不等同于 Windows 代码签名。

更新连接只请求版本资料和用户选定的 Windows 资产，不上传本机文件、规则和观看记录。关闭应用后可先备份 `%LOCALAPPDATA%\Kazumi.Native`。若需回退程序，同时恢复对应版本的媒体库副本，避免旧版误读新格式。

手动核对下载文件时，在下载目录运行下列命令，把输出同发布页校验值逐字比对。

```powershell
Get-FileHash .\Kazumi-*-win-x64.zip -Algorithm SHA256
```
