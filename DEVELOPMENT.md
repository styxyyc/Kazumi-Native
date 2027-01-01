# Kazumi Native 开发指南

[项目首页](README.md) · [用户安装说明](使用说明.md#安装到设备) · [贡献指南](CONTRIBUTING.md) · [测试报告](TEST_REPORT.md)

以下内容供修改源码和运行测试的开发者使用。安装请参阅[当前正式版下载与校验](README.md#安装到设备)。iPhone 和 iPad 的 IPA 需重签后侧载。

## 原站 ECH 与封版构建

普通开发可直接使用 SwiftPM，不下载第三方依赖。未准备静态库时仍有 URLSession 和公开镜像，界面隐藏 ECH 说明。需要原站加密握手时，先关闭已打开的工程，在 Apple 芯片 Mac 上把 [Darwin SDK v0.1.2](https://github.com/ech-research/libechhttp-darwin-build/releases/tag/v0.1.2) 的三份 libechhttp-deps 归档放入 Core/.builds，再执行 `python3 Scripts/ECH/prepare.py`。显式加 `--download` 才允许补取缺失的固定归档。脚本核对[固定摘要来源](https://github.com/ech-research/ech_http/blob/main/lib/src/build_support/dependencies.json)和三份许可，在解压副本中等长映射上游构建路径，再由本地 SDK 编译桥接并检查 Mac、iOS 真机和模拟器的 arm64 切片。归档和约 101 MiB 的 Core/.builds/KazumiECH.xcframework 均不入 Git。

封版时在各条本机检查命令前设 `KAZUMI_SEAL=1`，例如 `KAZUMI_SEAL=1 bash Scripts/CI/check.sh core`。可用 `KAZUMI_ECH_ARCHIVES` 指定固定归档所在目录。此模式在 SwiftPM 解析前重新准备三切片，Core 检查禁用清单缓存并要求 ECH 边界用例实际通过。若之前已解析过无库版本，请重新解析 Xcode 包，定向验证使用 `xcrun swift test --manifest-cache none --package-path Core --filter echRespectsOriginProxyAndPrivacyBoundaries`，确认执行一项。不要把无匹配测试当成通过。

正式打包和本地演练均从归档源码独立编译桥接，不复制工作区的生成库。本地只读固定归档，托管标签构建允许按固定地址补取缺件。缺件、验哈希失败、许可缺失或准备失败均中止。应用包核对 ECH 链接标识和[第三方许可](THIRD_PARTY_LICENSES.md)。

## Apple 三端检查

版本与构建号集中在 [Versions.xcconfig](Config/Versions.xcconfig)。参见[发布演练和校验步骤](Documentation/Releases.md#开发者验证)及[新装、升级与回读](Documentation/Releases.md#复现覆盖升级)。

从同一提交打开 [Kazumi.xcodeproj](Kazumi.xcodeproj)。移动端选择 Kazumi，桌面端选择 KazumiMac 和运行 macOS 26+ 的 Apple 芯片 Mac。桌面应用和测试目标仅构建 arm64。首次打开前执行下列资源生成命令。[整合记录](Documentation/AppleIntegration.md)说明了基线、分歧和自动检查条件。

```sh
python3 Scripts/PrepareAssets.py
python3 Scripts/CheckDocumentation.py
python3 -m unittest discover -s Scripts/CI -p 'test_*.py'
bash Scripts/CI/check.sh core
bash Scripts/CI/check.sh phone
bash Scripts/CI/check.sh pad
bash Scripts/CI/check.sh mac
```

组合验收中，`core` 运行 Core 离线测试并核对 Debug 和 Release 导出符号，`mac` 只执行 Mac 专项检查。手机和平板检查在本机创建临时设备并在结束时移除。Mac 命令编译应用和 XCTest，再在独立进程中用随包静音短片校验播放和回环 HLS。[CI](Documentation/CI.md) 只在 GitHub 托管隔离运行器并明确启用 KAZUMI_MAC_XCTEST 时，复用 .builds/mac-background 下唯一的测试计划运行宿主。自托管或缺少授权的 Actions 作业会报缺项并失败，个人桌面不启动宿主。KazumiMacUI-Foreground 会接管前台输入，只适合专用环境。额外的公开服务抽检可单独运行 bash Scripts/CI/check.sh network。

播放器改动请按[播放安全回归](Documentation/PlaybackSafety.md)复测可控事件、30 次切集释放和两组回环断流。每端保留首次结果及内存趋势。

两个应用均使用 Xcode 27 编译共享的 `Kazumi.icon`。Mac 的最低部署目标为 macOS 26.0。只编译 Mac 时可用 `python3 Scripts/PrepareAssets.py --mac` 生成主图标蒙版。桌面设置页使用随源码提供的四套深浅色预览。手机和平板的启动图与设置页预览在单独的 HomeIcons.xcassets 中，需要 Xcode 27 生成，Mac 目标不编译该资源目录。从旧分支切换时，若旧目录 Assets.xcassets/HomeIcons 仅剩本地生成的图片，可将这些图片移到工程外，避免 Xcode 报告未分配的资源。

## 从源码构建

使用装有 iOS 27 SDK 的 Mac。验证环境为 Xcode 27.3。克隆后，**先从仓库根目录生成应用图标**。脚本使用本机 Xcode 的 Icon Composer 和项目中的矢量设计生成分层蒙版、设置页缩略图和启动页的深浅色图标。首次生成后即可正常开发。

```sh
python3 Scripts/PrepareAssets.py
```

然后打开 [Kazumi.xcodeproj](Kazumi.xcodeproj)，选择共享方案 **Kazumi** 和 iOS 27+ 模拟器，按 **⌘R** 运行。核心逻辑位于本地 Swift 包 [KazumiCore](Core/Package.swift)，无需配置服务密钥。真机安装需单独签名，步骤见[设备验收](Documentation/DeviceValidation.md)。

在仓库根目录执行离线测试和无签名设备构建。

```sh
xcrun swift test --package-path Core --scratch-path .builds/core --jobs 2
xcodebuild -project Kazumi.xcodeproj -scheme Kazumi -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath .builds/Device -jobs 2 \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= \
  AD_HOC_CODE_SIGNING_ALLOWED=NO DEPLOYMENT_POSTPROCESSING=YES build
```

打包时将 `.builds/Device/Build/Products/Release-iphoneos/Kazumi.app` 放在 ZIP 顶层的 `Payload/` 目录下，保留主程序执行权限，扩展名用 `.ipa`。分发构建开启 `DEPLOYMENT_POSTPROCESSING` 以去除调试符号。签名前请复查产物中没有本机路径、测试参数、签名材料或描述文件。

Mac 发行包须保留资源中的 [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md)，包括 Anime4K 着色器与权重的两处版权声明和完整 MIT 许可。封版时核对 ZIP 和 DMG 中的应用资源。

## 运行含真实系统播放器的测试

先在工程根目录准备用于验证 HLS、下载和同步的本机回环服务。保持终端运行，在 Xcode 选一台模拟器执行 **Product → Test**。本轮常规字号回归的具体筛选参数见[测试命令](TEST_REPORT.md#使用常规字号复测)。

```sh
xcrun swift Scripts/SegmentFixture.swift Kazumi/Resources/Dusk.mp4 .builds/hls
xcrun swift Scripts/AlternateTracks.swift .builds/hls
python3 Scripts/OfflineFixture.py 5400
```

复测自动选源时，保持上述回环服务运行。用 Xcode 在项目专用模拟器上运行 `KazumiTests/AutomaticPlaybackTests`、`KazumiTests/MediaSelectionTests`、`KazumiTests/RuleStoreTests` 和 `KazumiUITests/KazumiUITests/testAutomaticRecoveryDisplaysNewRoadAndResumesVideo`。验证复用分集查询、限速选源、预备和接管、拖动与取消。界面测试核对线路与带宽，并在切换前后检查样片画面，防止时间码前进时出现黑屏。样片和限速响应均由本机提供，带宽数值不代表公网表现。断流用例依赖同一个回环服务，请关闭并行测试。

单测 N06 时可只选 `KazumiTests/MediaSelectionTests/testFirstSegmentFailureLosesToPlayableGETDespiteHEADStatus`。主源清单接受 HEAD，首段 GET 返回 410。备用清单对 HEAD 返回 405，收到主源首段请求后才提供正常的 GET。检查实际出画、集号和记住的来源。静音样片不能验证声音。

测试端口为 18374、18376 和 18377。Syncplay 用例利用系统 openssl 在本机生成临时证书。服务 90 分钟后关闭，可用 Control-C 提前结束。缺少必要服务时部分用例会跳过。公开目录的界面测试需要网络。

<details>
<summary>可选的联网测试、外部规则样本和代码检查</summary>

仅在需要复测公开接口时启用第一条命令。第二条需要先在本地准备 [KazumiRules](https://github.com/Predidit/KazumiRules) 目录。

```sh
KAZUMI_NETWORK_TESTS=1 xcrun swift test --package-path Core --scratch-path .builds/core
KAZUMI_RULES_DIR="$PWD/.reference/KazumiRules" xcrun swift test --package-path Core --scratch-path .builds/core
xcrun swift-format lint --strict --recursive Kazumi Core/Sources/KazumiCore Core/Tests KazumiTests KazumiUITests Scripts
python3 Scripts/CheckDocumentation.py
```

</details>

## 已验证的范围

0.2.4 和历史版本的测试范围见[验证记录](TEST_REPORT.md)。`MediaSelectionTests` 覆盖同集试播、拖动后重新定位、短暂缓冲和断流接续。`CatalogPagerTests` 验证缓存、翻页与刷新竞态，`BrowseContinuityTests` 覆盖首页、搜索、榜单、日期切换和详情返回。启动页资源由 Icon Composer 从项目现有图标渲染。给不同设备安装同一个模拟器包时请使用 `generic/platform=iOS Simulator` 构建，以保留两个设备系列的图像资源。

0.2.0 的专项结果见[验证记录](TEST_REPORT.md#首页轮换与自动选源)。以下表格保留上一版的完整回归基线。

| 环境 | 结果 |
| --- | --- |
| iPhone 17 Pro Max · 27.3 模拟器 | 常规字号 135 项通过，跳过 5 项 iPad 专用操作 |
| iPad Air 11 英寸 (M4) · 27.3 模拟器 | 常规字号 140 项通过，包括窗口变化、侧栏和键盘 |
| 脱敏工程 | 70 项离线核心测试通过，4 项按条件跳过。通用 iOS arm64 Release 未签名构建通过 |

双端数字来自 [0.1.0 回归记录](TEST_REPORT.md#交付版验证摘要)。真机上的画中画、锁屏、后台、发热耗电，以及外部服务和实际接收设备仍需[逐项验证](KNOWN_ISSUES.md)。当前的三端检查记录见[测试报告](TEST_REPORT.md)。

## 文档用图

[设备对照图](Documentation/Brand/AppleDevices.svg)嵌入 [Mac 首页](Documentation/Screenshots/Mac-Home.jpg) 和两张模拟器截图。iPad 横屏和 iPhone 竖屏分别使用 [Pad-Detail.jpg](Documentation/Screenshots/Pad-Detail.jpg) 和 [Phone-Detail.jpg](Documentation/Screenshots/Phone-Detail.jpg)。设备边框为示意，屏幕内为原始画面。后续换图先复核画面及元数据，再替换 SVG 的三处 JPEG 内容并运行 `python3 Scripts/CheckDocumentation.py`。不要提交整个测试目录、凭据、私人文件或观看记录。

[本地对照页](Documentation/Preview.html)下载到本机后可离线打开。请保留旁边的 `Screenshots` 和 `Brand` 目录。方向键切换场景，点截图放大。[横屏预览](Documentation/Brand/Player.svg)对应[实际播放截图](Documentation/Screenshots/Phone-Playback.jpg)。两端播放截图使用有明确授权的影片片段，更新前请核对[素材来源及署名](THIRD_PARTY_LICENSES.md)。应用内置试播视频单独用于功能测试。

## 后续开发

| 任务 | 从这里开始 |
| --- | --- |
| 了解项目和下一步 | [AGENTS.md](AGENTS.md) · [架构](ARCHITECTURE.md) · [已知问题](KNOWN_ISSUES.md) |
| 修改播放器或规则 | [架构](ARCHITECTURE.md) · [规则引擎](RULE_ENGINE.md) · [MKV](Documentation/Matroska.md) · [播放复测](Documentation/PlaybackChecks.md) |
| 调整界面 | [设计规范](DESIGN_SYSTEM.md) · [图标源文件与界面对照](Documentation/Review.md#主屏图标) |
| 追查已知问题 | [功能对照](FEATURE_PARITY.md) · [决策](DECISIONS.md) · [验收](TEST_REPORT.md) · [变更](CHANGELOG.md) |
