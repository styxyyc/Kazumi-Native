import Foundation
import KazumiCore
import SwiftUI

@MainActor @Observable
final class CatalogNetwork {
    private(set) var route: CatalogRoute
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let key: String
    @ObservationIgnored private let routing: CatalogRouting

    init(defaults: UserDefaults = .kazumi, routing: CatalogRouting = .shared, key: String = "catalog.proxy.v1") {
        self.defaults = defaults
        self.routing = routing
        self.key = key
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
    }

    var label: String {
        switch route {
        case .system: "跟随系统"
        case .proxy(let proxy): proxy.kind.label
        case .invalid: "请重新配置"
        }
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

    static func probe(_ route: CatalogRoute) async throws {
        let client = HTTPClient(routing: CatalogRouting(route))
        var request = URLRequest(
            url: try WebAddress.checked("https://api.bgm.tv/calendar"),
            cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data = try await client.data(for: request, limit: 4 << 20, retry: false, bounded: true)
        guard try JSONValue(data: data).items.contains(where: { $0["weekday"]["id"].int != nil }) else {
            throw MediaError.unexpectedData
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
                    Button("测试连接", systemImage: "network") { test() }
                        .disabled(draft == .invalid)
                        .accessibilityIdentifier("testProxy")
                }
                if let result { Label(result, systemImage: "checkmark.circle").foregroundStyle(.secondary) }
                if let error { Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
                if enabled && !address.isEmpty && !port.isEmpty && candidate == nil {
                    Text("请分开填写主机和端口，主机不能包含协议、密码或路径。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } footer: {
                Text("测试会用当前填写的设置请求 Bangumi 公开时间表，保存后才用于其他请求。")
            }
            Section("适用范围") {
                Label("公开番剧资料、海报和规则的网络请求", systemImage: "checkmark.circle")
                Label("账号、同步、网页、视频播放和下载继续使用系统网络。", systemImage: "info.circle")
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
            if case .proxy(let proxy) = app.network.route {
                enabled = true
                kind = proxy.kind
                address = proxy.host
                port = String(proxy.port)
            }
        }
        .onChange(of: draft) { _, _ in
            if !enabled { focus = nil }
            cancelProbe()
        }
        .onDisappear { cancelProbe() }
    }

    private func test() {
        let request = draft
        guard request != .invalid else { return }
        focus = nil
        cancelProbe()
        task = Task {
            do {
                try await CatalogNetwork.probe(request)
                guard !Task.isCancelled else { return }
                result = "已读取公开时间表"
            } catch {
                guard !Task.isCancelled else { return }
                self.error = readableError(error)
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
