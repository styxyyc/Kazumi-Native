import KazumiCore
import SwiftUI

@MainActor @Observable
final class EmbyAccess {
    let client: EmbyClient
    private let credentials: EmbyCredentials
    private(set) var account: EmbyAccount?
    private(set) var busy = false
    var message: String?
    private var action: Task<Void, Never>?

    init(client: EmbyClient = EmbyClient(capabilities: .apple), credentials: EmbyCredentials = .shared) {
        self.client = client
        self.credentials = credentials
    }

    func restore() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let saved = try await credentials.restore()
            try Task.checkCancellation()
            account = saved
        } catch is CancellationError { return }
        catch { message = "无法读取本机钥匙串，请解锁后重试。" }
    }

    func login(_ server: String, _ name: String, _ password: String) {
        guard !busy else { return }
        busy = true
        message = nil
        action = Task { [weak self, client, credentials] in
            defer { self?.busy = false; self?.action = nil }
            do {
                let value = try await client.login(server: server, username: name, password: password)
                do {
                    guard try await credentials.current.installIfMissing(value) == value else {
                        throw MediaError.unexpectedData
                    }
                    guard self != nil, !Task.isCancelled else { throw CancellationError() }
                }
                catch {
                    try? await credentials.current.removeMatching(value)
                    guard !Task.isCancelled else { return }
                    try? await client.logout(value)
                    guard !Task.isCancelled else { return }
                    self?.message = "无法保存到本机钥匙串，请解锁后再试。"
                    return
                }
                self?.account = value
            } catch { if !Task.isCancelled { self?.message = Self.explain(error) } }
        }
    }

    isolated deinit { action?.cancel() }

    func close() {
        action?.cancel()
    }

    func logout() {
        guard !busy, let current = account else { return }
        busy = true
        message = nil
        // Once requested, local sign-out must finish even if the view closes.
        Task {
            defer { busy = false }
            do { try await credentials.clear(current) }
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
        case EmbyFailure.address: "请输入有效的 HTTPS 服务器地址和用户名。"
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
                Text("支持系统信任的 HTTPS 域名、私网 IP 或 .local，可带端口和反代路径。连接家庭服务器时请允许访问本地网络。仅在本机钥匙串保存登录凭据，不保存密码。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if access.busy { ProgressView() }
            if let message = access.message { Text(message).foregroundStyle(.secondary) }
        }
        .disabled(access.busy)
        .navigationTitle("Emby 媒体库")
        .task { await access.restore() }
        .onDisappear { password = ""; access.close() }
    }
}
