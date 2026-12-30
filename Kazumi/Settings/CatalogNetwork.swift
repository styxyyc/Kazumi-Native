import Foundation
import KazumiCore
import SwiftUI

@MainActor @Observable
final class CatalogNetwork {
    private(set) var route: CatalogRoute
    private(set) var catalogEnabled: Bool
    private(set) var catalogSources: PublicCatalogSources
    private(set) var ruleMode: RuleSourceMode
    private static let sourcesKey = "catalog.sources.v1"
    private static let rulesKey = "rules.source.v1"
    private static let catalogKey = "catalog.online.v1"
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let key: String
    @ObservationIgnored private let routing: CatalogRouting

    init(defaults: UserDefaults = .kazumi, routing: CatalogRouting = .shared, key: String = "catalog.proxy.v1") {
        self.defaults = defaults
        self.routing = routing
        self.key = key
        catalogEnabled = defaults.object(forKey: Self.catalogKey) as? Bool ?? true
        if let saved = defaults.dictionary(forKey: Self.sourcesKey) as? [String: String],
            let mode = PublicCatalogSources.Mode(rawValue: saved["mode"] ?? ""),
            let policy = try? PublicCatalogSources(mode: mode, address: saved["address"] ?? "")
        {
            catalogSources = policy
        } else {
            catalogSources = .init()
        }
        ruleMode = Self.ruleMode(in: defaults)
        if defaults.object(forKey: self.key) == nil {
            route = .system
        } else if let data = defaults.data(forKey: self.key),
            let value = try? JSONDecoder().decode(CatalogProxy.self, from: data)
        {
            route = .proxy(value)
        } else {
            route = .invalid
        }
        routing.select(route)
        routing.setCatalogSources(catalogSources)
        routing.setRuleMode(ruleMode)
        routing.setCatalogEnabled(catalogEnabled)
    }

    var label: String {
        switch route {
        case .system: "跟随系统"
        case .proxy(let proxy): proxy.kind.label
        case .invalid: "请重新配置"
        }
    }

    static func ruleMode(in defaults: UserDefaults) -> RuleSourceMode {
        if let raw = defaults.string(forKey: rulesKey) {
            return RuleSourceMode(rawValue: raw) ?? .raw
        }
        if let legacy = defaults.object(forKey: "allowReviewedRuleMirrors") as? Bool, !legacy { return .raw }
        return .automatic
    }

    func selectRuleMode(_ mode: RuleSourceMode) {
        guard ruleMode != mode else { return }
        defaults.set(mode.rawValue, forKey: Self.rulesKey)
        ruleMode = mode
        routing.setRuleMode(mode)
    }

    func selectCatalogSources(_ sources: PublicCatalogSources) {
        defaults.set(
            ["mode": sources.mode.rawValue, "address": sources.mirror?.absoluteString ?? ""],
            forKey: Self.sourcesKey)
        catalogSources = sources
        routing.setCatalogSources(sources)
    }

    func setCatalogEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Self.catalogKey)
        catalogEnabled = enabled
        routing.setCatalogEnabled(enabled)
    }

    func save(_ proxy: CatalogProxy?) throws {
        if let proxy {
            let data = try JSONEncoder().encode(proxy)
            defaults.set(data, forKey: key)
            route = .proxy(proxy)
        } else {
            defaults.removeObject(forKey: key)
            route = .system
        }
        routing.select(route)
    }

    @ObservationIgnored private(set) var playback: PlaybackObservations?
    @ObservationIgnored private var matchedQueue: (id: UUID, epoch: NetworkEpoch)?

    /// Keep matching and the first frame on one timeline. A queued opening
    /// can be consumed only once, by the playlist that won this lookup.
    func recordLookup(
        since start: PlaybackClock.Instant, playlist: UUID?, failure: PlaybackFailure? = nil,
        clock: PlaybackClock = .init()
    ) {
        let snapshot = routing.snapshot
        let report = PlaybackObservations(local: false, route: snapshot.route, since: start, clock: clock)
        matchedQueue = playlist.map { ($0, snapshot.transportEpoch) }
        if playlist != nil {
            report.reached(.matching)
        } else {
            report.fail(failure ?? PlaybackFailure(.matching, .init(.noMatch)))
        }
        playback = report
    }

    func beginPlayback(playlist: UUID, local: Bool) -> PlaybackObservations {
        defer { matchedQueue = nil }
        let snapshot = routing.snapshot
        if !local, let match = matchedQueue, match.id == playlist, match.epoch == snapshot.transportEpoch,
            let playback
        {
            return playback
        }
        let report = PlaybackObservations(local: local, route: snapshot.route)
        playback = report
        return report
    }

    func clearHistory() {
        playback = nil
        matchedQueue = nil
        routing.resetHealth()
    }

    func probe(_ draft: CatalogRoute) async throws -> NetworkDiagnostic {
        guard catalogEnabled, routing.snapshot.catalogEnabled else { throw NetworkFailure(.policy) }
        let client: HTTPClient
        if draft == routing.route && routing === CatalogRouting.shared {
            client = .shared
        } else {
            let preview = CatalogRouting(draft)
            preview.setCatalogSources(catalogSources)
            if let path = routing.snapshot.path { preview.observe(path) }
            client = HTTPClient(routing: preview)
        }
        return try await PublicNetworkProbes(http: client).calendar()
    }
}

extension NetworkFailure {
    func offersProxySettings(for route: CatalogRoute) -> Bool {
        // HTTP 5xx is also classified as .connect. The server already responded.
        if let status { return status == 407 }
        return kind == .dns || kind == .connect || (kind == .policy && proxy && route == .invalid)
    }
}

struct CatalogProxyRecoveryLink: View {
    @Environment(AppModel.self) private var app
    var open: (() -> Void)? = nil

    var body: some View {
        if let open {
            Button("公开内容代理 · \(app.network.label)", systemImage: "network", action: open)
        } else {
            NavigationLink {
                CatalogProxySettings()
            } label: {
                LabeledContent("公开内容代理", value: app.network.label)
            }
        }
    }
}

struct CatalogProxySettings: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var enabled = false
    @State private var kind = CatalogProxy.Kind.https
    @State private var address = ""
    @State private var port = ""
    @State private var error: String?
    @State private var result: String?
    @State private var task: Task<Void, Never>?
    @State private var loaded = false
    @FocusState private var focus: Field?
    private enum Field { case host, port }

    private var candidate: CatalogProxy? {
        guard enabled, let number = UInt16(port), !port.isEmpty, port.utf8.allSatisfy({ (48...57).contains($0) })
        else {
            return nil
        }
        return try? CatalogProxy(kind: kind, host: address, port: number)
    }
    private var draft: CatalogRoute {
        if !enabled { return .system }
        return candidate.map(CatalogRoute.proxy) ?? .invalid
    }

    var body: some View {
        Form {
            if app.network.route == .invalid {
                Text("代理配置无法读取。公开目录请求已暂停，请重新保存或改为跟随系统。")
                    .foregroundStyle(.red)
            }
            Section {
                Toggle("自定义代理", isOn: $enabled)
                    .accessibilityIdentifier("proxyEnabled")
                if enabled {
                    Picker("协议", selection: $kind) {
                        ForEach(CatalogProxy.Kind.allCases, id: \.self) { option in
                            Text(option.label).tag(option)
                        }
                    }.pickerStyle(.menu).accessibilityIdentifier("proxyProtocol")
                    HStack {
                        Text("主机").fixedSize().frame(minWidth: 52, alignment: .leading)
                        TextField("主机名或 IP 地址", text: $address)
                            .preserveCase().autocorrectionDisabled()
                            .inputKeyboard(.ascii)
                            .focused($focus, equals: .host).submitLabel(.next)
                            .onSubmit { focus = .port }
                            .accessibilityIdentifier("proxyHost")
                    }
                    HStack {
                        Text("端口").fixedSize().frame(minWidth: 52, alignment: .leading)
                        TextField("1 至 65535", text: $port)
                            .inputKeyboard(.port).submitLabel(.done)
                            .onSubmit { focus = nil }
                            .focused($focus, equals: .port)
                            .accessibilityIdentifier("proxyPort")
                    }
                }
            } footer: {
                if enabled {
                    Text("使用你信任的代理。代理可看到目标主机名，仅支持免认证服务。连接失败时暂停相关请求。")
                } else {
                    Text("默认使用系统网络设置。关闭后保存会移除这台设备上记录的代理地址。")
                }
            }
            Section {
                if task != nil {
                    HStack {
                        ProgressView()
                        Text("正在连接").foregroundStyle(.secondary)
                        Spacer()
                        Button("取消") { cancelProbe() }
                    }
                } else {
                    Button("测试公开时间表", systemImage: "network") { test() }
                        .disabled(draft == .invalid || !app.network.catalogEnabled)
                        .accessibilityIdentifier("testProxy")
                }
                if let result { Label(result, systemImage: "checkmark.circle").foregroundStyle(.secondary) }
                if let error { Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
                if enabled && !address.isEmpty && !port.isEmpty && candidate == nil {
                    Text("请分开填写主机和端口，主机不能包含协议、密码或路径。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } footer: {
                Text(
                    app.network.catalogEnabled
                        ? "按当前填写的设置读取 Bangumi 公开时间表。测试不会保存设置，也不能确认视频或下载可用。"
                        : "已关闭在线番剧资料与海报。重新开启后才能测试公开时间表。")
            }
            Section("适用范围") {
                Label("公开番剧资料、海报和规则的网络请求", systemImage: "checkmark.circle")
                Label("视频页面使用按站点隔离的临时会话。账号、同步与个人媒体服务另按系统设置连接。", systemImage: "info.circle")
                Label(
                    "已授权的 HLS 点播仍通过本机临时端口传输。遇到跨站重定向或加密清单时停止。",
                    systemImage: "lock.shield")
                Label(
                    "手动选择已启用规则的 HTTPS MP4 时，来源须支持按段读取，并能确认各段属于同一文件版本。",
                    systemImage: "film")
                Label("两种播放方式均关闭投屏和外部播放。无法确认指定代理时停止播放。", systemImage: "network")
                Label("系统下载无法保证代理出口，启用指定代理会停止未完成的下载。本地文件和已下载剧集仍可播放。", systemImage: "arrow.down.circle")
                    .foregroundStyle(.secondary)
            }.font(.subheadline)
        }
        .navigationTitle("公开内容代理")
        .inlineTitle()
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") { apply() }
                    .disabled(draft == .invalid || draft == app.network.route || task != nil)
                    .accessibilityIdentifier("saveProxy")
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            switch app.network.route {
            case .proxy(let proxy):
                enabled = true
                kind = proxy.kind
                address = proxy.host
                port = String(proxy.port)
            case .invalid:
                // Opening a damaged strict configuration cannot preselect a
                // system probe. The user must explicitly switch it off.
                enabled = true
            case .system: break
            }
        }
        .onChange(of: draft) { _, _ in
            if !enabled { focus = nil }
            cancelProbe()
        }
        .onChange(of: app.network.catalogEnabled) { _, _ in cancelProbe() }
        .onDisappear { cancelProbe() }
    }

    private func test() {
        let request = draft
        guard request != .invalid else { return }
        focus = nil
        cancelProbe()
        task = Task {
            do {
                let check = try await app.network.probe(request)
                guard !Task.isCancelled, draft == request else { return }
                if case .failed(let kind) = check.result {
                    let reason = NetworkFailure(kind, status: check.status, proxy: check.mode == .proxy)
                    self.error = check.line + "\n" + reason.localizedDescription
                } else {
                    result = "已读取公开时间表 · " + check.detail
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.error =
                    error is CancellationError
                    ? "网络已变化，请重新测试。" : NetworkFailure.classify(error).localizedDescription
            }
            task = nil
        }
    }

    private func cancelProbe() {
        task?.cancel()
        task = nil
        result = nil
        error = nil
    }

    private func apply() {
        guard draft != .invalid else { return }
        do {
            try app.network.save(candidate)
            Task { await RuleConnections.shared.clear() }
            dismiss()
        } catch { self.error = readableError(error) }
    }
}
