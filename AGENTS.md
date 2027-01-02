# Kazumi Native 工程说明

## 接手顺序

1. 先读[开发入口](DEVELOPMENT.md)、[工程规范](ENGINEERING_STANDARDS.md)、[已知问题](KNOWN_ISSUES.md)、[验证记录](TEST_REPORT.md)和当前工作树变更。用户可见文案默认使用简体中文。
2. 本工程支持 iOS / iPadOS 27+ 和搭载 Apple 芯片（arm64）的 macOS 26+ 设备。优先验证 iPhone 17 Pro Max 与 iPad Air 11 英寸 (M4)，常规字号。桌面专属窗口在 [KazumiMac](KazumiMac)。两个应用共用一份核心，参见[合并记录](Documentation/AppleIntegration.md)。
3. 功能范围见[功能对照](FEATURE_PARITY.md)和[变更记录](CHANGELOG.md)。用户可见改动同步更新 README 与使用说明。下载区由[发布流程](Documentation/Releases.md)维护。
4. 每个小阶段结束及提交前，如本地存在 `.local/review_feedback.md`，读取新增评审建议，按代码、实测和产品目标判断取舍。保留作者原文，不把意见箱纳入 Git。可在[测试记录](TEST_REPORT.md)中简记结论。

## 合入与发布

- 一项目标用一个独立分支和一个 PR。等 [Linux 快检](Documentation/CI.md) `Documentation and validation` 通过再合入。等待时在独立本地分支推进无冲突工作，上一单合入后再基于新主线提下一单。
- `main` 在合入后异步运行 Swift 与手机、平板、Mac 检查。若编译或测试实际失败，下一笔优先修复或回退。未分配运行器按未执行记录。
- 正式发版前最多等待托管机分配 15 分钟。仅容量不足时按同一提交的本机标准验收结果放行，记录缺项。保留发布授权、签名、产物与升级回退要求。

## 修改与检查

- 共享业务逻辑在 [Core](Core)，系统框架和交互在 [Kazumi](Kazumi)。改动前阅读[架构](ARCHITECTURE.md)、[工程规范](ENGINEERING_STANDARDS.md)、[设计约定](DESIGN_SYSTEM.md)及对应专题文档。
- 首次构建应用前运行 `python3 Scripts/PrepareAssets.py`，然后按 [开发指南](DEVELOPMENT.md)运行受影响的测试和构建。核心包默认离线，联网、真实服务、外部设备、签名安装按条件单列。保留跳过原因，区分模拟器和真机结果。
- 更新操作入口时同步[使用说明](使用说明.md)和界面索引。临时截图、对比图和构建产物放在 `.builds/`。选择可复现、无个人数据的截图后再更新文档。执行 `python3 Scripts/CheckDocumentation.py` 检查链接和遗漏图片。
- 接手前查看 [项目声明](NOTICE.md) 与 [第三方归属](THIRD_PARTY_LICENSES.md)。沿用许可、版权和改动记录，避免把上游美术素材、站点数据或密钥装进应用。
- 提交前核对暂存差异和新增二进制文件。不要提交凭据、签名材料、本地账号、设备标识、个人媒体、播放直链、导出备份、下载的规则或原始测试日志。检查截图内容及元数据。
