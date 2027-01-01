import KazumiCore
import SwiftUI

@MainActor @Observable
final class EmbyAccess {
    let client: EmbyClient
    private let vault: CredentialVault
    private(set) var account: EmbyAccount?
    private(set) var busy = false
    var message: String?
    private var action: Task<Void, Never>?

    init(client: EmbyClient = EmbyClient(), vault: CredentialVault = CredentialVault(service: "Kazumi.Emby")) {
        self.client = client
        self.vault = vault
    }

    func restore() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do { account = try await vault.read(EmbyAccount.self, for: .emby) }
        catch { message = "无法读取本机钥匙串，请解锁后重试。" }
    }

    func login(_ server: String, _ name: String, _ password: String) {
        guard !busy else { return }
        busy = true
        message = nil
        action = Task {
            defer { busy = false }
            do {
                let value = try await client.login(server: server, username: name, password: password)
                do { try await vault.save(value, for: .emby) }
                catch {
                    try? await client.logout(value)
                    message = "无法保存到本机钥匙串，请解锁后再试。"
                    return
                }
                account = value
            } catch { message = Self.explain(error) }
        }
    }

    func logout() {
        guard !busy, let current = account else { return }
        busy = true
        message = nil
        action = Task {
            defer { busy = false }
            do { try await vault.remove(.emby) }
            catch { message = "钥匙串清除失败，请解锁后重试。"; return }
            account = nil
            do { try await client.logout(current) }
            catch { message = "本机已退出，未能确认服务器撤销。请在服务器检查设备授权。" }
        }
    }

    static func explain(_ error: Error) -> String {
        switch error {
        case EmbyFailure.authentication: "账号密码错误或登录已过期，请返回 Emby 首页重新登录。"
        case EmbyFailure.denied: "服务器拒绝访问，请检查账号权限。"
        case EmbyFailure.address: "请输入有效的公开 HTTPS 服务器地址和用户名。"
        case EmbyFailure.incompatible: "未取得可用的同站视频流，请检查服务器转码权限或更换版本。"
        default: "请求失败，请检查服务器地址、网络和代理设置。"
        }
    }
}

struct EmbyHome: View {
    @State private var access = EmbyAccess()
    @State private var server = ""
    @State private var name = ""
    @State private var password = ""

    var body: some View {
        Form {
            if let account = access.account {
                Section(account.server) {
                    NavigationLink("继续观看") {
                        EmbyRows(client: access.client, account: account, resume: true)
                    }
                    NavigationLink("浏览媒体库") {
                        EmbyRows(client: access.client, account: account)
                    }
                    Button("退出登录", role: .destructive) { access.logout() }
                }
            } else {
                Section("服务器本地账号") {
                    TextField("https://服务器域名/可选子路径", text: $server)
                        .autocorrectionDisabled()
                    TextField("用户名", text: $name).autocorrectionDisabled()
                    SecureField("密码", text: $password)
                    Button("登录") {
                        access.login(server, name, password)
                        password = ""
                    }.disabled(server.isEmpty || name.isEmpty)
                }
                Text("仅支持公开 HTTPS 域名，不支持局域网 IP、.local 或 Emby Connect。登录凭据仅存本机钥匙串。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if access.busy { ProgressView() }
            if let message = access.message { Text(message).foregroundStyle(.secondary) }
        }
        .disabled(access.busy)
        .navigationTitle("Emby 媒体库")
        .task { await access.restore() }
    }
}

struct EmbyRows: View {
    let client: EmbyClient
    let account: EmbyAccount
    var parent: EmbyItem?
    var resume = false
    @State private var items: [EmbyItem] = []
    @State private var page = 0
    @State private var revision = UUID()
    @State private var more = false
    @State private var errorText: String?
    @State private var loading = false

    var body: some View {
        List {
            ForEach(items) { item in
                NavigationLink {
                    if item.folder {
                        EmbyRows(client: client, account: account, parent: item)
                    } else {
                        EmbyDetail(client: client, account: account, item: item)
                    }
                } label: {
                    VStack(alignment: .leading) {
                        if let series = item.SeriesName { Text(series).font(.caption).foregroundStyle(.secondary) }
                        Text((item.IndexNumber.map { "\($0) · " } ?? "") + item.Name)
                        if item.seconds > 0 { Text("上次看到 \(Int(item.seconds)) 秒").font(.caption) }
                    }
                }
            }
            if loading { ProgressView() }
            else if let errorText { Text(errorText) }
            else if items.isEmpty { Text("暂无内容") }
            else if more { Button("加载更多") { page += 1; revision = UUID() } }
            Button("刷新") { page = 0; revision = UUID() }.disabled(loading)
        }
        .navigationTitle(parent?.Name ?? (resume ? "继续观看" : "媒体库"))
        .task(id: revision) {
            loading = true
            defer { loading = false }
            errorText = nil
            do {
                let rows = try await client.list(account, parent: parent?.id, resume: resume, offset: page * 50)
                if page == 0 { items = [] }
                let known = Set(items.map(\.id))
                let fresh = rows.filter { !known.contains($0.id) }
                items += fresh
                more = rows.count == 50 && !fresh.isEmpty
            } catch { if !Task.isCancelled { errorText = EmbyAccess.explain(error) } }
        }
    }
}
