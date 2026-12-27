import KazumiCore
import SwiftUI

struct DanmakuSettings: View {
    @Environment(AppModel.self) private var app
    @State private var identifier = ""
    @State private var secret = ""
    @State private var confirm = false
    @State private var issue: String?
    @State private var working: Task<Void, Never>?
    @FocusState private var editing: Bool

    var body: some View {
        Form {
            if app.services.comments != nil {
                Section {
                    Label("已启用在线弹幕", systemImage: "checkmark.circle.fill")
                    Button("关闭并删除凭据", role: .destructive) { confirm = true }
                } footer: {
                    Text("关闭后仍可使用已保存在本机的弹幕。可以在播放设置中清除本机副本。")
                }
            } else {
                Section {
                    TextField("AppId", text: $identifier)
                        .inputKeyboard(.ascii)
                        .accessibilityIdentifier("commentAppID")
                    SecureField("AppSecret", text: $secret)
                        .accessibilityIdentifier("commentSecret")
                    Button("验证并启用") { verify() }
                        .disabled(identifier.nonEmpty == nil || secret.nonEmpty == nil)
                        .accessibilityIdentifier("verifyComments")
                } header: {
                    Text("弹弹play 开放弹幕网络")
                } footer: {
                    Text("使用你在弹弹play 开发者中心获批的应用凭据。验证时仅请求季度列表。凭据保存在此设备的钥匙串中。")
                }
                .preserveCase()
                .autocorrectionDisabled()
                .focused($editing)
            }
            Section {
                Text("播放时打开“字幕与弹幕”，搜索片名并确认分集。搜索会发送你提交的片名，选定作品或剧集时会发送相应编号。视频文件、文件路径和播放地址都留在本机。")
                Text("没有应用凭据也能打开本地弹幕文件或输入弹幕网址。")
            }.font(.subheadline)
            Section {
                Link("弹弹play 开放弹幕网络", destination: URL(string: "https://www.dandanplay.com/")!)
                Link("开发者中心", destination: URL(string: "https://dev.dandanplay.com/")!)
                Link("接入说明与使用范围", destination: URL(string: "https://doc.dandanplay.com/open/")!)
            }
        }
        .navigationTitle("弹弹play 弹幕")
        .inlineTitle()
        .disabled(working != nil || app.services.restoring)
        .overlay {
            if working != nil {
                VStack(spacing: 12) {
                    ProgressView("正在验证")
                    Button("取消") { working?.cancel() }
                }.padding(22).glassEffect(.regular, in: .rect(cornerRadius: 24))
            }
        }
        .onDisappear {
            working?.cancel(); identifier = ""; secret = ""
        }
        .confirmationDialog("关闭在线弹幕并删除此设备的应用凭据？", isPresented: $confirm, titleVisibility: .visible) {
            Button("关闭并删除", role: .destructive) {
                Task {
                    do { try await app.services.removeComments() } catch { issue = readableError(error) }
                }
            }
        }
        .statusMessage($issue)
    }

    private func verify() {
        guard working == nil else { return }
        editing = false
        working = Task {
            defer { working = nil }
            do {
                try await app.services.connectComments(appID: identifier, secret: secret)
                identifier = ""
                secret = ""
            } catch { if !Task.isCancelled { issue = readableError(error) } }
        }
    }
}
