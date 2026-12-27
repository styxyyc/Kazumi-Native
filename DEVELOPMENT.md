# Mac 构建、测试和发布

[项目首页](README.md) · [开发交接](HANDOFF.md) · [验证记录](TEST_REPORT.md)

## 准备

本版本使用 Apple 芯片 Mac、macOS 26.7.4、Xcode 27.3、Swift 6.4.4 和 macOS SDK 27.3 验证，应用部署下限为 macOS 26.0。准备完整 Xcode、其命令行开发工具和 Python 3。工程只引用本地 [KazumiCore](Core/Package.swift) 与系统 SDK，主图标、静音示例和隐私清单均随源码提供。

```sh
git clone --single-branch --branch macos https://github.com/styxyyc/Kazumi-Native.git
cd Kazumi-Native
bash Scripts/CheckMac.sh
```

复现发布版时改用 `--branch macos-v0.2.1`。如要在 Xcode 调试，打开 `Kazumi.xcodeproj`，选 `KazumiMac` 和“我的 Mac”。这个分支只有原生 Mac 目标。

## 日常后台检查

```sh
bash Scripts/CheckMac.sh
bash Scripts/CheckMac.sh /Applications/Kazumi.app
python3 Scripts/CheckDocumentation.py
```

第一条低优先级运行核心测试，以 `build-for-testing` 编译 Debug 应用和宿主测试，并用 AVFoundation 解码四帧。第二条直接核对现成安装包、双架构、签名和随包样片，省略 Xcode 编译。均不启动 Kazumi、XCTest 宿主或键鼠自动化。命令行结果不能代替窗口交互测试。

干净目录默认跳过两个网络用例与两个本地规则样本用例。可选项分别如下。后者需要另行准备的规则样本目录，不要把样本加入源码版本。

```sh
KAZUMI_NETWORK_TESTS=1 xcrun swift test --package-path Core --scratch-path .builds/mac-background/Core --jobs 2
KAZUMI_RULES_DIR="$PWD/.reference/KazumiRules" xcrun swift test --package-path Core --scratch-path .builds/mac-background/Core --jobs 2
```

## 独占桌面的回归

只有在可独占的测试环境中才运行本节。先在一个终端准备本地静音 MP4、HLS、同步与接收端回环服务。端口为 18374、18376、18377。可按 Control-C 结束，参数 5400 表示最多运行 90 分钟。

```sh
mkdir -p .builds
xcrun swift Scripts/SegmentFixture.swift Kazumi/Resources/Dusk.mp4 .builds/hls
xcrun swift Scripts/AlternateTracks.swift .builds/hls
python3 Scripts/OfflineFixture.py 5400
```

另一个终端运行宿主测试。该操作会启动测试宿主，部分测试会创建窗口。缺少服务的测试根据条件跳过。整季导入测试在没有独立演示包时使用自制测试素材。

```sh
xcodebuild -project Kazumi.xcodeproj -scheme KazumiMac -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath .builds/desktop \
  -parallel-testing-enabled NO test
```

`KazumiMacUI-Foreground` 是独立的前台界面方案。仅在专用测试桌面从 Xcode 选中该方案并运行 Test。多次激活窗口和模拟按键可能引起输入法授权提示。遇到系统授权提示或其他应用正在使用焦点时停止，不要代为批准。导出旧测试结果使用 `python3 Scripts/ExportScreenshots.py 结果包路径 Mac .builds/Screenshots/Mac`。发布前逐张检查并移除无关窗口与元数据。

## 打包

```sh
bash Scripts/PackageMac.sh --dmg
```

脚本输出一个新的 `.builds/KazumiMac.*` 目录，包含应用、ZIP、DMG 和 SHA-256 清单。省略 `--dmg` 可只生成应用和 ZIP。脚本不安装、不上传、不使用开发者账号。它检查两种架构、沙盒权限、资源、ZIP 解压后签名和文件一致性。临时签名不等同于 Apple 公证。

在输出目录执行 `shasum -a 256 -c SHA256SUMS.txt`。发布前另行只读挂载 DMG，检查 Applications 链接及应用内容。校验清单可以随版本命名，文件内所列的安装包名称保持不变。

## 发布清单

- 保持生产应用标识 `app.kazuminative.viewer.mac`、Debug 标识 `app.kazuminative.viewer.mac.debug` 相互独立。检查项目两套配置中的版本和构建号。
- 核对 Git 提交者为隐私邮箱。检查待提交树，排除本机路径、账号、用户媒体、规则快照、访问参数、构建目录、截图元数据和签名材料。保留许可原文及公开归属。
- 推送 `macos`，用 `macos-v版本号` 标记对应提交。保留移动版分支及标签。发布附件前比对 SHA-256，公开后重新下载核验。
- 同步更新首页、用户指南、[记录](TEST_REPORT.md)与[交接](HANDOFF.md)，区别构建验证与实际运行验证。
