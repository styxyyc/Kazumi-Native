# 其他平台（实验性）

[返回 Apple 客户端](../README.md)

以下版本独立发布。标注为预览或预发行的安装包仅供测试。请以各分支的构建说明、测试范围和已知限制为准。

<!-- release windows button init -->
<a href="https://github.com/styxyyc/Kazumi-Native/releases/tag/windows-v1.0.5"><img src="Brand/DownloadWindows.svg" width="210" alt="Windows 1.0.5 预发行版 x64 安装包 MSI"></a>
<!-- /release -->
<!-- release android button 0.5.5.0 -->
<a href="https://github.com/styxyyc/Kazumi-Native/releases/tag/android-v0.5.5"><img src="Brand/DownloadAndroid.svg" width="210" alt="Android 0.5.5 · APK 发布页"></a>
<!-- /release -->
<!-- release harmonyos button init -->
<a href="https://github.com/styxyyc/Kazumi-Native/releases/tag/harmonyos-v0.1.4"><img src="Brand/DownloadHarmonyOS.svg" width="210" alt="HarmonyOS 0.1.4 未签名预览版 HAP"></a>
<!-- /release -->

[Windows 使用指南](Windows.md) · [Android 源码与构建](https://github.com/styxyyc/Kazumi-Native/tree/android) · [HarmonyOS 工程](https://github.com/styxyyc/Kazumi-Native/tree/harmonyos)

## Windows · Windows 10 1809 及以上 / Windows 11 x64

<!-- release windows links init -->
[下载 x64 安装包](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.5/Kazumi-1.0.5-win-x64.msi) · [MSI 校验值](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.5/Kazumi-1.0.5-win-x64.msi.sha256) · [便携 ZIP](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.5/Kazumi-1.0.5-win-x64.zip) · [ZIP 校验值](https://github.com/styxyyc/Kazumi-Native/releases/download/windows-v1.0.5/Kazumi-1.0.5-win-x64.zip.sha256) · [预发行说明](https://github.com/styxyyc/Kazumi-Native/releases/tag/windows-v1.0.5) · [使用指南](Windows.md)
<!-- /release -->

双击 MSI 为当前账户安装，首次安装可输入路径或点「浏览」选择空文件夹。升级和修复沿用原目录。换盘时请先卸载再安装，媒体库和设置会保留。使用便携版时，将 ZIP 完整解压到独立的可写文件夹，再运行 `Kazumi.exe`。

两个包均已包含 .NET 和 LibVLC。历史 1.0.5 预发行版未签名，请先核对下载来源与校验值。暂无 ARM64 原生包。打开主窗口的 **设置 → 软件更新** 可检查 Windows 预发行版。

点播放后，Windows 会从已启用的来源中自动匹配本集，先解出画面的一路先播。点「切换来源」可查看已试播成功的备选。画面偏糊时，可在「更多 → 画面与画质」查看实际分辨率和放大倍数。[选源和画质说明](Windows.md#播放与声音)

首次使用 Windows 版，可从 **设置 → 视频源规则 → 直连规则** 选择 guangsu、mdzy 或 lzizy。三条规则可离线安装，启用后会把公开片名或搜索词发给对应站点。只使用可信且有权访问的来源。详见[选源与网络设置](Windows.md#直连规则与网络)。

## Android · Android 14+（API 34）

<!-- release android links 0.5.5.0 -->
[Android 0.5.5](https://github.com/styxyyc/Kazumi-Native/releases/tag/android-v0.5.5) · [APK](https://github.com/styxyyc/Kazumi-Native/releases/download/android-v0.5.5/Kazumi-Android-0.5.5.apk) · [源码 ZIP](https://github.com/styxyyc/Kazumi-Native/releases/download/android-v0.5.5/Kazumi-Android-0.5.5-source.zip) · [SHA-256](https://github.com/styxyyc/Kazumi-Native/releases/download/android-v0.5.5/SHA256SUMS.txt)
<!-- /release -->

日常安装请选择对应版本的 **Kazumi-Android** 标准 APK，核对 SHA-256 后覆盖安装。进入 **首页 → 设置 → 检查更新** 可以升级或选择历史回退。切换到旧版前请先备份重要数据。

**历史说明**　如果 0.5.5 无法打开，可选择对应的 [0.5.4 回退包](https://github.com/styxyyc/Kazumi-Native/releases/download/android-v0.5.5/Kazumi-Restore-0.5.4.apk) 或 [0.5.2 回退包](https://github.com/styxyyc/Kazumi-Native/releases/download/android-v0.5.5/Kazumi-Restore-0.5.2.apk) 覆盖安装，无需先卸载。两份回退包仅适用于 0.5.5 版本组。

从首页右上角的齿轮进入[规则仓库](https://github.com/styxyyc/Kazumi-Native/blob/android-v0.5.5/docs/ACCEPTANCE-042.md#规则仓库)，预览并安装可信且有权使用的规则。[更新方式与验证记录](https://github.com/styxyyc/Kazumi-Native/blob/android-v0.5.5/docs/ACCEPTANCE-055.md)

## HarmonyOS 7 · API 26

<!-- release harmonyos links init -->
[下载 0.1.4 未签名 HAP](https://github.com/styxyyc/Kazumi-Native/releases/download/harmonyos-v0.1.4/Kazumi-HarmonyOS-0.1.4-release-unsigned.hap) · [SHA-256](https://github.com/styxyyc/Kazumi-Native/releases/download/harmonyos-v0.1.4/Kazumi-HarmonyOS-0.1.4-release-unsigned.hap.sha256) · [版本说明](https://github.com/styxyyc/Kazumi-Native/releases/tag/harmonyos-v0.1.4) · [源码与构建指南](https://github.com/styxyyc/Kazumi-Native/tree/harmonyos)
<!-- /release -->

手机和平板共用一个未签名 HAP，**安装前需要自行签名**。已完成主机测试和 SDK 界面预览，真机安装与播放仍待验证。

[手机首页](https://github.com/styxyyc/Kazumi-Native/blob/harmonyos/docs/screenshots/Phone-Home-014.jpg)使用底部导航，[平板详情](https://github.com/styxyyc/Kazumi-Native/blob/harmonyos/docs/screenshots/Pad-Detail.jpg)使用双列选集。可从「＋」打开自己的文件或 HTTPS 媒体直链，也可[配置视频源](https://github.com/styxyyc/Kazumi-Native/blob/harmonyos/docs/SOURCES.md)。查看[与 iOS 的差异](https://github.com/styxyyc/Kazumi-Native/blob/harmonyos/docs/IOS.md)及[验收记录](https://github.com/styxyyc/Kazumi-Native/blob/harmonyos/docs/TEST_REPORT.md)。
[Windows 源码与构建](https://github.com/styxyyc/Kazumi-Native/tree/windows) · [测试与限制](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/VERIFICATION.md) · [来源与隐私](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/SOURCES.md) · [第三方许可](https://github.com/styxyyc/Kazumi-Native/blob/windows/docs/NOTICE.md) · [Android 工程](https://github.com/styxyyc/Kazumi-Native/tree/android)
