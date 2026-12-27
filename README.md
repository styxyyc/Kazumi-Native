# Kazumi Android 0.3.1

[音轨、字幕与弹幕](docs/ACCEPTANCE-031.md)

[本地媒体导入与验收](docs/ACCEPTANCE-030.md)

[连续观看功能和测试状态](docs/ACCEPTANCE-021.md)

2026-12-27 · Android 手机版 · Android 8.0（API 26）及以上。独立 Kotlin 工程，Compose、Media3 与系统文件选择器。独立维护于 android 分支。

## 直接使用

首页齿轮可导入并启用规则，详情选源时进入「规则搜源与线路管理」。见[规则说明](docs/SOURCES-020.md)和[0.2.0 验收](docs/ACCEPTANCE-020.md)。

按下方步骤构建后，执行 `adb install -r app/build/outputs/apk/debug/app-debug.apk`。调试签名仅供本地试用。

1. 首页看「今日放送」及「动画精选」。搜索输入片名后按键盘搜索或放大镜，点海报进入详情。爱心打开或取消收藏，「片库」可切换收藏与已配来源。「历史」按作品最近观看时间排序。
2. 点某一集或右边的菜单。没有来源时可选本地视频，或填入你有权使用的 HTTPS 媒体直链。网页链接、需登录的地址和 DRM 媒体不适用。应用不内置视频、站点规则或账号。
3. 导入整季时，在系统文件选择器长按多选。建议命名为「片名 S01E02.mp4」「片名 第03话.mp4」。只有片名或原名和集号都明确时才建议批量映射，未确认的行留空跳过。单文件默认给当前集，保存前可改集号。显示公开集号与本季顺序不同时，以本季序号绑定。
4. 默认只保留选中文件的读取权。系统拒绝长期授权时，可取消或确认「复制并播放」，后者额外占用设备空间。移除或替换来源不会删除外部原件，应用内副本在失去引用时清理。卸载应用会清除应用内数据。
5. 轻触画面显示控制条，可暂停、拖动和切集。全屏时系统返回先退出全屏，再返回详情。后台暂停。首页「续播」直达最近一部未看完的作品，历史与详情也可播放。单集换源保留进度。

## 构建

本机在工程目录运行以下命令。脚本使用独立工具目录中的 JDK、SDK 和 Gradle 缓存，在子进程内简化 PATH，避免 Windows 旧守护进程继承含引号的路径。

```powershell
pwsh -NoProfile -File .\build-local.ps1
```

其他电脑需要 JDK 17 或 21、Android SDK Platform 35、Build Tools 34.0.0，设置 JAVA_HOME 和 ANDROID_HOME。首次构建需要连接 Google Maven、Maven Central 与 Gradle 分发站。

```powershell
.\gradlew.bat assembleDebug testDebugUnitTest lintDebug --no-daemon --max-workers=2
```

默认产物为 `app/build/outputs/apk/debug/app-debug.apk`。Gradle Wrapper 8.10.2 已固定校验和。AGP 8.7.3，Kotlin 2.0.21，Media3 1.5.1。源码压缩包排除本机缓存、工具链、调试签名、测试视频和生成目录。

## 联网与存储

在线搜索会向 Bangumi 发送关键词，打开详情会请求条目及分集，封面由图片服务提供。网络受限时先检查系统网络，无法刷新会提示重试，仍可查找本机作品和精选索引。可为 Bangumi 资料 API 单独设置 HTTP 代理，封面、规则和播放仍走系统网络。媒体地址及本地引用按集保存在应用私有区，不要粘贴密码或长效令牌。仅使用网络、网络状态和 AndroidX 应用自身的接收器权限，不要求全盘存储、相机、麦克风或账号。

见[开发路线](docs/ROADMAP.md)、[iOS 功能对照](docs/IOS-GAPS.md)、[参考与取舍](docs/PORT.md)、[首版验收记录](docs/ACCEPTANCE.md)、[第三方归属](app/src/main/assets/NOTICE.txt)及 [GPL v3](LICENSE)。本软件按现状提供，不保证外部服务持续可用。
