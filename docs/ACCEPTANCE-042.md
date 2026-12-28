# Android 0.4.2 验收

本次以 [iOS 主分支 a20c306](https://github.com/styxyyc/Kazumi-Native/tree/a20c3062c3d99fed8170cc04ecd9e8a785ba0f69) 的 KazumiApp、ScheduleView、HomeView、RuleCatalogPage 与 CatalogInstaller 为参照。此前的功能勾选不能证明入口、默认行为或站点可用性一致。

<p align="center"><img src="screenshots/home.png" width="32%" alt="首页与独立搜索"><img src="screenshots/week.png" width="32%" alt="每周放送"><img src="screenshots/catalog.png" width="32%" alt="单条和批量安装"></p>

## 规则仓库

打开首页齿轮 → 规则仓库。也可从详情「剧集 → 选择视频源」进入。无启用来源时显示仓库入口。点名称或「预览」查看域名和版本，点「安装规则」确认。可直接点列表的「安装」或顶部「一键安装全部」。批量操作按名称跳过已有项，不覆盖用户停用的配置。替换同名规则需要核对，替换后需重新启用。搜源可选全部或单个来源。

- 0.4.1 只接受本地索引与部分 API 10 分隔式规则。新版增加 XPath 搜索与分集、接口搜索结合网页分集、嵌套数据和播放页地址模板。
- 使用默认 KazumiRules 仓库，模拟器通过临时网络代理联网。预览 7sefun 并确认安装，随后批量新增 13 条、跳过 1 条。进程重启后 14 条仍在，均为启用。360 dp 清空测试数据后，直接点一次「一键安装全部」，新增 14 条、跳过 0 条，重启复核 14 条启用。[安装结果](screenshots/installed.png)。批量操作会显示失败条数及原因。
- 仓库能装入和站点实际可播分开验收。未用真实第三方视频站点逐条验证。只解析支持的静态页面和接口，无脚本执行、登录、验证码或 DRM 处理。请只使用可信、获准访问的来源。搜索会向选定站点发送片名。

## 界面与测试

- 在独立 Android 15 模拟器覆盖安装，检查 390 dp 和 360 dp。验证独立搜索按钮、首页换一批、本周日历、周日放送、切换至 2027 年 1 月季度及详情选择视频源。未在 Android 14 实体手机运行。
- Gradle assembleDebug、testDebugUnitTest、lintDebug 成功。57 项单测通过，Lint 无错误，7 条版本提醒和 2 条方向警告。增加去重、保留停用状态、XPath 列表、嵌套分集测试。
- 独立命令行探针退出时出现模拟器原生错误。改在应用进程中使用 RuleSmokeTest 仪器测试，验证受控网页的搜索、分集和静态媒体解析，通过。可运行 assembleDebugAndroidTest，将调试包和测试包安装到测试设备，再执行 `adb shell am instrument -w net.kazumi.mobile.test/net.kazumi.mobile.RuleSmokeTest`。
- 旧版的[来源说明](SOURCES-040.md)仅描述当时版本。后续仍需验证真实授权站点，原有进度表作为历史记录。
