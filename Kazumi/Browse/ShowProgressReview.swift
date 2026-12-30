import KazumiCore
import SwiftUI

struct ShowProgressReview: View {
    struct Request: Identifiable {
        let id: UUID
        let show: Show
    }

    let request: Request
    @Environment(AppModel.self) private var app
    @Environment(\.redactionReasons) private var redaction
    @State private var preview: ShowProgressPreview?
    @State private var confirming = false
    @State private var saving = false
    @State private var issue: String?
    @State private var result: String?

    private var connected: Bool { app.services.davConnectionID == request.id }
    private var server: String { app.services.davFolder?.host() ?? "WebDAV" }

    var body: some View {
        NavigationStack {
            Group {
                if let result {
                    ContentUnavailableView(result, systemImage: "checkmark.circle")
                } else if let issue {
                    ContentUnavailableView {
                        Label("同步未完成", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(issue)
                    } actions: {
                        if connected { Button("重新读取") { self.issue = nil } }
                    }
                } else if !connected {
                    Text("WebDAV 连接已变更，请关闭后重新打开。")
                } else if let preview {
                    review(preview)
                } else if !redaction.contains(.privacy) {
                    ProgressView("正在读取 WebDAV").task { await read() }
                }
            }
            .disabled(saving)
            .overlay {
                if saving { ProgressView("正在保存").padding(26).glassEffect(.regular, in: .rect(cornerRadius: 24)) }
            }
            .navigationTitle("同步本作进度").inlineTitle()
            .toolbar { if !saving { CloseButton() } }
            .interactiveDismissDisabled(saving)
            .onChange(of: app.services.davConnectionID) { _, _ in
                confirming = false
                preview = nil
            }
        }
        #if os(macOS)
        .macSheet()
        #endif
    }

    private func review(_ info: ShowProgressPreview) -> some View {
        let plan = info.plan
        return Form {
            Section {
                Text(request.show.title).font(.headline)
                LabeledContent("WebDAV", value: server)
                if !info.exists { Text("服务器目录中还没有媒体库文件。") }
                if plan.changes.isEmpty {
                    Text("没有需要同步的进度。")
                } else if info.canWrite && plan.sendCount > 0 {
                    Text("同步本作将上传 \(plan.sendCount) 集，取回 \(plan.receiveCount) 集。")
                }
                if plan.receiveCount > 0 {
                    Button("仅取回 \(plan.receiveCount) 集到本机") { save(info, publish: false) }
                        .accessibilityIdentifier("receiveShowProgress")
                }
                if plan.sendCount > 0 && info.canWrite {
                    Button(info.exists ? "同步本作进度…" : "创建 WebDAV 文件…") { confirming = true }
                        .accessibilityIdentifier("publishShowProgress")
                        .confirmationDialog(
                            info.exists ? "更新 \(server) 的媒体库文件？" : "在 \(server) 创建媒体库文件？",
                            isPresented: $confirming, titleVisibility: .visible
                        ) {
                            Button(info.exists ? "确认同步本作" : "确认创建并上传") { save(info, publish: true) }
                            Button("取消", role: .cancel) {}
                        } message: {
                            Text("《\(request.show.title)》将上传 \(plan.sendCount) 集，取回 \(plan.receiveCount) 集。写入 \(WebDAVLogin.filename)，保留其他作品。")
                        }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("按集采用更新时间较新的记录，包括回看。仅取回不会写入服务器。")
                    if !info.canWrite {
                        Text("服务器未提供可靠的文件版本，只能读取。")
                    } else {
                        Text("WebDAV 读写的是完整媒体库文件，只同步本作的观看进度，保留其他作品和追番状态。")
                    }
                }
            }
            if !plan.changes.isEmpty {
                Section("分集差异") {
                    ForEach(plan.changes) { change in
                        VStack(alignment: .leading, spacing: 6) {
                            Text("第 \(change.episode) 集").font(.headline)
                            switch change.direction {
                            case .receive: Text("可取回到本机")
                            case .send: Text(info.canWrite ? "可上传到 WebDAV" : "本机记录待上传 · 服务器只读")
                            case .conflict: Text("更新时间相同但进度不同，保留各自记录")
                            }
                            position("本机", change.local)
                            position("WebDAV", change.remote)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("progressDifference-\(change.episode)")
                    }
                }
            }
        }
    }

    private func position(_ side: String, _ mark: PlaybackMark?) -> some View {
        let value = mark.map {
            let time = ($0.completed ? "已看 · " : "") + MediaTime.string($0.elapsed)
            return time + " · " + $0.updated.formatted(date: .numeric, time: .standard)
        } ?? "暂无记录"
        return Text("\(side) · \(value)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
    }

    private func read() async {
        guard connected, !Task.isCancelled else { return }
        do {
            let info = try await app.readShowProgress(request.show)
            guard connected, !Task.isCancelled else { return }
            preview = info
        } catch {
            if connected && !Task.isCancelled { issue = readableError(error) }
        }
    }

    private func save(_ info: ShowProgressPreview, publish: Bool) {
        guard connected, !saving, preview?.id == info.id, !redaction.contains(.privacy) else { return }
        saving = true
        Task {
            defer { saving = false; preview = nil }
            do {
                try await app.applyShowProgress(info, publish: publish)
                result = publish
                    ? "已上传 \(info.plan.sendCount) 集，取回 \(info.plan.receiveCount) 集"
                    : "已取回 \(info.plan.receiveCount) 集进度"
            } catch {
                issue = readableError(error)
            }
        }
    }
}
