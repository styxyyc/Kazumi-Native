# Mac 构建、测试和发布

[项目首页](README.md) · [开发交接](HANDOFF.md) · [验证记录](TEST_REPORT.md)

## 准备

本版本使用 Apple 芯片 Mac、macOS 26.7.4、Xcode 27.3、Swift 6.4.4 和 macOS SDK 27.3 验证，应用部署下限为 macOS 26.0。准备完整 Xcode、其命令行开发工具和 Python 3。工程只引用本地 [KazumiCore](Core/Package.swift) 与系统 SDK，主图标、静音示例和隐私清单均随源码提供。

继续开发可检出 `macos` 分支。复现 0.2.2 时，从[统一发布页](https://github.com/styxyyc/Kazumi-Native/releases/tag/v0.2.2)解压 `Kazumi-macOS-0.2.2-Source.zip`，或运行 `git clone --single-branch --branch macos-v0.2.2 https://github.com/styxyyc/Kazumi-Native.git`。独立 Mac 工程只有原生 Mac 目标。需要实窗调试时在独占测试桌面打开 `Kazumi.xcodeproj`，选 `KazumiMac` 和“我的 Mac”。

## 日常后台检查

```sh
bash Scripts/CheckMac.sh
bash Scripts/CheckMac.sh /Applications/Kazumi.app
python3 Scripts/CheckDocumentation.py
```

第一条低优先级运行核心测试，以 `build-for-testing` 编译 Debug 应用和宿主测试，再用 AVFoundation 解码四帧。命令行程序链接同一次编译生成的 Debug 动态库，在临时目录运行真实的导入、播放、选源和进度保存逻辑。程序禁用外部播放、系统媒体命令和防休眠，仅读取无音轨的自制样片。第二条核对现成应用的双架构、签名和样片，省略 Xcode 编译及动态库检查。均不启动 Kazumi、XCTest 宿主或键鼠自动化。

第一条通过后可选以下复测。修改应用代码后应先重新运行上面的第一条。

```sh
# 复测已编译的播放逻辑，无需窗口
bash Scripts/CheckMacPlayback.sh
# 使用临时回环端口，专门检验真实断流
python3 Scripts/VerifyMacRecovery.py
```

[回环检查](Scripts/VerifyMacRecovery.py) 将 40 秒静音片临时切成十段，只提供本机可访问的测试响应。第三段延迟发送，一轮验证切换，一轮验证原流恢复。检查结束会停止监听。两项均无需联网到外部站点。像素取自播放器自己的视频输出，不捕获桌面。命令行无法证明窗口焦点、鼠标命中和系统全屏动画正确。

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
