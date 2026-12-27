import AppIntents
import KazumiCore
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("accent") private var accent: Accent = .ocean

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    RuleManager()
                } label: {
                    LabeledContent {
                        Text("\(app.ruleStore.enabled.count) 个已启用")
                    } label: {
                        row("视频源规则", "square.stack.3d.up.fill", .indigo)
                    }
                }.accessibilityIdentifier("settingsRules")
                NavigationLink {
                    PlayerPreferences()
                } label: {
                    row("播放", "play.fill", .blue)
                }
                .accessibilityIdentifier("settingsPlayer")
                NavigationLink {
                    Form {
                        Section("在线弹幕") { commentService }
                        BulletPreferences()
                    }.navigationTitle("弹幕")
                } label: {
                    row("弹幕", "text.bubble.fill", .teal)
                }
                .accessibilityIdentifier("settingsDanmaku")
                NavigationLink {
                    ReminderList()
                } label: {
                    row("放送提醒", "bell.fill", .red)
                }
                .accessibilityIdentifier("settingsReminders")
            }
            Section("外观") {
                Picker(selection: $appearance) {
                    Text("跟随系统").tag("system")
                    Text("浅色").tag("light")
                    Text("深色").tag("dark")
                } label: {
                    row("显示模式", "circle.lefthalf.filled", .gray)
                }
                Picker(selection: $accent) {
                    ForEach(Accent.allCases, id: \.self) { item in Text(item.label).tag(item) }
                } label: {
                    row("强调色", "paintpalette.fill", accent.color)
                }
                .accessibilityIdentifier("settingsAccent")
                #if os(iOS)
                HomeIconLink()
                #endif
                NavigationLink {
                    HomeCustomization()
                } label: {
                    row("自定义首页", "rectangle.3.group.fill", .indigo)
                }.accessibilityIdentifier("settingsHome")
            }
            Section("账号与服务") {
                NavigationLink {
                    AccountSettings()
                } label: {
                    LabeledContent {
                        Text(app.services.profile?.nickname ?? "未连接").lineLimit(1)
                    } label: {
                        row("Bangumi", "person.crop.circle.fill", .pink)
                    }
                }.accessibilityIdentifier("settingsBangumi")
                NavigationLink {
                    ArtworkSettings()
                } label: {
                    LabeledContent {
                        Text(app.services.artwork == nil ? "关闭" : "已启用")
                    } label: {
                        row("TMDB 剧照", "photo.on.rectangle.angled", .teal)
                    }
                }.accessibilityIdentifier("settingsArtwork")
                commentService
                if let issue = app.services.issue {
                    Text(issue).font(.footnote).foregroundStyle(.secondary)
                    Button("重新读取钥匙串") { Task { await app.services.restore() } }
                }
            }.disabled(app.services.restoring)
            Section("数据") {
                NavigationLink {
                    WebDAVSettings()
                } label: {
                    row("WebDAV 同步", "arrow.triangle.2.circlepath", .blue)
                }
                .accessibilityIdentifier("settingsWebDAV")
                NavigationLink {
                    BackupView()
                } label: {
                    row("导入与导出", "externaldrive.fill", .orange)
                }
                NavigationLink {
                    NetworkSettings()
                } label: {
                    row("网络与缓存", "network", .green)
                }
                .accessibilityIdentifier("settingsNetwork")
            }
            Section {
                NavigationLink {
                    PlaybackDiagnostics()
                } label: {
                    row("播放诊断", "waveform.path.ecg", .mint)
                }
                .accessibilityIdentifier("settingsDiagnostics")
                NavigationLink {
                    AboutView()
                } label: {
                    row("关于 Kazumi", "info", .gray)
                }.accessibilityIdentifier("settingsAbout")
            } footer: {
                Text("番剧资料由 Bangumi 提供。请仅播放有权访问的视频。")
            }
        }
        .navigationTitle("设置")
        .accessibilityIdentifier("settingsForm")
    }

    private var commentService: some View {
        NavigationLink {
            DanmakuSettings()
        } label: {
            LabeledContent {
                Text(app.services.comments == nil ? "关闭" : "已启用")
            } label: {
                row("弹弹play 弹幕", "text.bubble.fill", .cyan)
            }
        }.disabled(app.services.restoring).accessibilityIdentifier("settingsComments")
    }

    private func row(_ title: String, _ symbol: String, _ color: Color) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white).frame(width: 29, height: 29)
                .background(color.gradient, in: .rect(cornerRadius: 8))
        }
    }
}

struct PlayerPreferences: View {
    @AppStorage("defaultSpeed") private var speed = 1.0
    @AppStorage("skipSeconds") private var step = 10
    @AppStorage("videoHeight") private var height = 0
    @AppStorage("autoNext") private var autoNext = true
    @AppStorage("resumePlayback") private var resume = true
    @AppStorage("backgroundAudio") private var background = false
    @AppStorage("showPlaybackInfo") private var playbackInfo = true
    @AppStorage("autoPiP") private var pip = false
    @AppStorage("swipeToSeek") private var swipe = true
    @AppStorage("holdToSpeed") private var hold = true
    @AppStorage("subtitleSize") private var subtitleSize = 19.0
    @AppStorage("subtitleOutline") private var outline = true
    @AppStorage("rememberText") private var remember = true
    @State private var removingText = false
    @State private var textBytes: Int64 = 0
    @State private var message: String?
    var body: some View {
        Form {
            Section {
                Toggle("从上次位置继续", isOn: $resume)
                Toggle("自动播放下一集", isOn: $autoNext)
                Picker("默认速度", selection: $speed) {
                    ForEach(MediaPreferences.speeds, id: \.self) { Text($0.formatted() + "×").tag($0) }
                }
                Picker("前进与后退", selection: $step) {
                    ForEach([5, 10, 15, 30], id: \.self) { n in Text("\(n) 秒").tag(n) }
                }
                Picker("HLS 清晰度上限", selection: $height) { QualityOptions() }
            }
            TrackPreferenceSection()
            #if os(iOS)
            Section {
                Toggle("横滑调整播放位置", isOn: $swipe)
                Toggle("长按临时加速", isOn: $hold)
            } header: {
                Text("播放手势")
            } footer: {
                Text("轻点显隐控制，双击两侧前进或后退，双击中央播放或暂停。双指缩放切换画幅，向下滑动退出。键盘支持空格、左右方向键和 Esc。")
            }
            #else
            Section {
                Text("空格播放或暂停，← 和 → 快退或快进，↑ 和 ↓ 调节音量，M 静音。按 F 或双击画面切换全屏，Esc 退出全屏或关闭播放器。")
            } header: {
                Text("键盘与鼠标")
            }
            #endif
            Section {
                #if os(iOS)
                Toggle("后台音频", isOn: $background)
                Toggle("自动进入画中画", isOn: $pip)
                Toggle("锁屏显示片名和封面", isOn: $playbackInfo)
                    .accessibilityIdentifier("showPlaybackInfo")
                #else
                Toggle("在“播放中”显示片名和封面", isOn: $playbackInfo)
                    .accessibilityIdentifier("showPlaybackInfo")
                #endif
            } header: {
                Text("系统播放")
            } footer: {
                Text("关闭片名和封面后，Kazumi 只向系统播放控件提供应用名和播放状态。画中画和隔空播放取决于设备及媒体。")
            }
            Section("外挂字幕") {
                Stepper("字号 \(Int(subtitleSize))", value: $subtitleSize, in: 12...36)
                Toggle("字幕底色", isOn: $outline)
            }
            Section {
                Toggle("按集保存并恢复", isOn: $remember).accessibilityIdentifier("rememberOverlays")
                if textBytes > 0 {
                    LabeledContent(
                        "本机副本", value: ByteCountFormatter.string(fromByteCount: textBytes, countStyle: .file))
                    Button("移除所有字幕和弹幕副本", role: .destructive) { removingText = true }
                }
            } header: {
                Text("导入的字幕与弹幕")
            } footer: {
                Text("仅在这台设备上保存，不参与同步和导出。关闭后将停止保存和加载，已有副本会保留。画中画和外接播放可能不显示画面叠加内容。")
            }
            #if os(iOS)
            Section {
                ShortcutsLink().shortcutsLinkStyle(.automaticOutline)
                    .frame(maxWidth: .infinity).listRowBackground(Color.clear)
            } header: {
                Text("快捷指令")
            } footer: {
                Text("可用快捷指令继续观看、查看本地媒体或今日放送。")
            }
            #endif
        }
        .navigationTitle("播放").inlineTitle()
        .task {
            do { textBytes = try await OverlayFiles.shared.usage() } catch { message = readableError(error) }
        }
        .confirmationDialog("移除本机所有字幕与弹幕？", isPresented: $removingText, titleVisibility: .visible) {
            Button("移除全部副本", role: .destructive) {
                Task {
                    do { try await OverlayFiles.shared.removeAll(); textBytes = 0 } catch {
                        message = readableError(error)
                    }
                }
            }
        } message: {
            Text("不会删除视频、进度和外部原文件。")
        }
        .statusMessage($message)
    }
}

struct NetworkSettings: View {
    @Environment(AppModel.self) private var app
    @AppStorage("imageMode") private var mode = "automatic"

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    CatalogProxySettings()
                } label: {
                    LabeledContent("公开内容代理", value: app.network.label)
                }.accessibilityIdentifier("catalogProxy")
            }
            Section {
                Picker("图片加载", selection: $mode) {
                    Text("自动").tag("automatic")
                    Text("仅直连").tag("direct")
                    Text("优先加速").tag("relay")
                }
            } footer: {
                Text("自动模式在直连不可用时，将 Bangumi 公开图片路径发送给 wsrv.nl 加载。仅直连会关闭图片加速。两种方式都遵循公开内容代理设置。")
            }
            CacheSection()
        }
        .navigationTitle("网络与缓存")
    }
}

private struct CacheSection: View {
    @Environment(AppModel.self) private var app
    @State private var confirming = false
    @State private var removing = false
    @State private var notice: String?
    @State private var usage: Usage?
    @State private var cleared: String?

    private struct Usage {
        let network: Int64
        let catalog: Int64?
        let frames: Int64?

        var total: Int64? {
            guard let catalog, let frames else { return nil }
            return network + catalog + frames
        }
    }

    private func formatted(_ bytes: Int64?) -> String {
        guard let bytes else { return "无法读取" }
        return bytes > 0 ? ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) : "0 KB"
    }

    var body: some View {
        Section {
            if let usage {
                LabeledContent("海报与网络响应", value: formatted(usage.network))
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("海报与网络响应")
                    .accessibilityValue(formatted(usage.network))
                    .accessibilityIdentifier("cachedResponses")
                LabeledContent("番剧资料", value: formatted(usage.catalog))
                LabeledContent("本地视频缩略图", value: formatted(usage.frames))
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("本地视频缩略图")
                    .accessibilityValue(formatted(usage.frames))
                    .accessibilityIdentifier("cachedThumbnails")
            } else {
                ProgressView("正在计算占用空间")
            }
            Button(role: .destructive) {
                confirming = true
            } label: {
                HStack {
                    Text(removing ? "正在清除" : "清除缓存")
                    Spacer()
                    if removing {
                        ProgressView()
                    } else if let cleared {
                        Label(cleared, systemImage: "checkmark")
                            .foregroundStyle(Color.secondary).font(.subheadline)
                    } else if let total = usage?.total, total > 0 {
                        Text("约 " + formatted(total)).foregroundStyle(Color.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .disabled(removing || usage == nil)
            .accessibilityIdentifier("clearCache")
        } header: {
            Text("磁盘缓存")
        } footer: {
            Text("缩略图会自动清理。清除缓存会重置临时视频源会话，保留视频、字幕、弹幕和观看记录。系统可能保留少量索引。")
        }
        .task { await refresh() }
        .confirmationDialog("清除这台设备上的缓存？", isPresented: $confirming, titleVisibility: .visible) {
            Button("清除", role: .destructive) {
                removing = true
                Task { await remove() }
            }
            .accessibilityIdentifier("confirmClearCache")
        } message: {
            Text("离线时可能暂时看不到海报和番剧资料。重新浏览会再次缓存。")
        }
        .statusMessage($notice)
    }

    private func catalogBytes() async throws -> Int64 {
        let pages = try await CatalogCache.shared.diskUsage()
        let home = try await app.discovery.diskUsage()
        return pages + home
    }

    private func refresh() async {
        let catalog = try? await catalogBytes()
        let frames = try? await MovieFrames.shared.diskUsage()
        let network = Int64(HTTPClient.shared.cache.currentDiskUsage)
        usage = Usage(network: network, catalog: catalog, frames: frames)
    }

    private func remove() async {
        let before = usage?.total
        cleared = nil
        notice = nil
        defer { removing = false }
        await ArtworkCache.shared.clear()
        let framesCleared = await MovieFrames.shared.clear()
        await app.services.artwork?.clear()
        await app.services.comments?.clear()
        let catalogCleared = await CatalogCache.shared.clear()
        await RuleConnections.shared.clear()
        await HTTPClient.shared.cache.clearAndAwaitDiskUsage()
        do { try await app.discovery.clearDiskCache() } catch { notice = readableError(error) }
        if !framesCleared || !catalogCleared {
            notice = "部分缓存无法清除，稍后可以再试。"
        }
        await refresh()
        if notice == nil, let before, let after = usage?.total {
            cleared = before > after ? "已清除约 " + formatted(before - after) : "已清除"
        }
    }
}

struct BackupView: View {
    @Environment(AppModel.self) private var app
    @State private var importing = false
    @State private var exporting = false
    @State private var backup: BackupDocument?
    @State private var proposed: LibraryComparison?
    @State private var notice: String?

    var body: some View {
        Form {
            Section {
                Button("导出媒体库", systemImage: "square.and.arrow.up") {
                    do {
                        backup = BackupDocument(data: try app.library.export()); exporting = true
                    } catch { notice = readableError(error) }
                }
                Button("导入并合并", systemImage: "square.and.arrow.down") { importing = true }
            } footer: {
                Text("JSON 备份含追番、喜爱、片单、剧集进度和片头片尾设置。不包含账号、搜索记录、视频、播放网址和来源绑定。可将备份文件传到另一台设备。")
            }
        }
        .navigationTitle("导入与导出")
        .fileExporter(
            isPresented: $exporting, document: backup, contentType: .json, defaultFilename: "Kazumi-媒体库.json"
        ) { result in
            if case .failure(let error) = result { notice = readableError(error) }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let data = try LocalFiles.read(url, limit: 32 << 20)
                proposed = try LibraryComparison(local: app.library, incoming: MediaLibrary.importBackup(data))
            } catch { notice = readableError(error) }
        }
        .sheet(item: $proposed) { plan in
            LibraryReview(plan: plan, snapshot: nil)
        }
        .statusMessage($notice)
    }
}

struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw MediaError.unexpectedData }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct AboutView: View {
    var body: some View {
        List {
            Section {
                LabeledContent(
                    "版本", value: (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "")
                Text("独立开发的原生客户端，未隶属于 Kazumi、Bangumi 或 Firecore。应用不提供番剧视频。")
            }
            Section("来源和许可") {
                Link("Kazumi · GPL-3.0", destination: URL(string: "https://github.com/Predidit/Kazumi")!)
                Link("KazumiRules · MIT", destination: URL(string: "https://github.com/Predidit/KazumiRules")!)
                Link("Bangumi API", destination: URL(string: "https://github.com/bangumi/api")!)
                Link("弹弹play 开放弹幕网络", destination: URL(string: "https://www.dandanplay.com/")!)
                Link(
                    "Infuse 播放协议",
                    destination: URL(
                        string:
                            "https://support.firecore.com/hc/en-us/articles/215090997-API-for-Third-Party-Apps-Services"
                    )!)
            }
            Section("隐私") {
                Text("应用不包含广告和第三方统计。浏览和搜索会请求 Bangumi。浏览资料与观看进度默认存放在本机。")
                Text("自动匹配会在播放时依次向已启用的来源发送公开番名，可在“视频源规则”关闭。手动选源、测试规则和恢复关联播放也会请求相应网站。")
                Text("账号服务由你主动启用。令牌只存入本机钥匙串，不随媒体库备份导出。启用剧照后，番名、年份或指定的剧集编号将用于向 TMDB 请求图片。")
                Text("启用弹弹play 后，只有你主动搜索并选集才会发送所填片名和所选编号。下载的弹幕会根据你的播放设置按集保存在本机。")
                Text("以图搜番默认在本机识别文字。确认在线识别后会将重编码的图片发送给 trace.moe，该服务会记录 IP 用于限流。WebDAV 媒体库为 JSON 文件，请选用可信的私人目录。")
                Link(
                    "trace.moe 服务条款",
                    destination: URL(string: "https://github.com/soruly/trace.moe-api/blob/master/docs/terms.md")!)
            }
            Section("剧照服务") {
                TMDBCredit()
            }
        }.navigationTitle("关于 Kazumi")
    }
}
