import KazumiCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct ScreenshotSearch: View {
    let search: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var source: PhotosPickerItem?
    @State private var importing = false
    @State private var pending: Task<Void, Never>?
    @State private var jpeg: Data?
    @State private var words: [String] = []
    @State private var candidates: [SceneMatch]?
    @State private var caption: String?
    @State private var issue: String?
    @State private var confirm = false
    @State private var upload: Task<Void, Never>?
    @State private var manual = ""

    var body: some View {
        NavigationStack {
            Group {
                if let jpeg, let photo = Image.screenshot(jpeg) {
                    List {
                        Section {
                            photo.resizable().scaledToFit().frame(
                                maxWidth: .infinity, maxHeight: 270
                            )
                            .accessibilityLabel("所选图片预览")
                            controls
                        }
                        if let candidates {
                            Section("画面识别 · trace.moe") {
                                if candidates.isEmpty { Text("没有匹配的结果，请尝试其他画面。").foregroundStyle(.secondary) }
                                ForEach(candidates) { match in result(match) }
                            }
                        }
                        Section {
                            if upload != nil {
                                ProgressView("正在比对画面")
                                Button("取消") {
                                    upload?.cancel(); upload = nil
                                }
                            } else {
                                Button("使用 trace.moe 识别画面", systemImage: "viewfinder") { confirm = true }
                                    .accessibilityIdentifier("sceneUpload")
                            }
                        } footer: {
                            Text("在线识别适合清晰的动画截图。仅在确认后发送上方压缩图片，服务有频率限制。")
                        }
                        Section {
                            if pending != nil { ProgressView("正在读取文字") }
                            if let caption { Text(caption).font(.subheadline).foregroundStyle(.secondary) }
                            ForEach(words, id: \.self) { word in
                                Button {
                                    manual = word
                                } label: {
                                    HStack {
                                        Text(word).foregroundStyle(.primary).multilineTextAlignment(.leading)
                                        Spacer()
                                        Image(
                                            systemName: manual == word ? "checkmark.circle.fill" : "arrow.up.left")
                                    }
                                }
                            }
                            HStack {
                                TextField("编辑片名", text: $manual).submitLabel(.search)
                                    .onSubmit { choose(manual) }
                                Button("搜索") { choose(manual) }.disabled(manual.nonEmpty == nil)
                            }
                        } header: {
                            Text("本机文字识别")
                        } footer: {
                            Text("点选文字后可以修改。只在点“搜索”时把片名发给 Bangumi。")
                        }
                    }
                } else if pending != nil {
                    ProgressView("正在读取图片")
                } else {
                    ContentUnavailableView {
                        Label("从截图找番剧", systemImage: "photo.on.rectangle.angled")
                    } description: {
                        Text("选一张含片名的海报或动画截图。先在本机提取文字，也可以选择在线识别画面。")
                    } actions: {
                        controls
                    }
                }
            }
            .navigationTitle("以图搜番").inlineTitle()
            .toolbar { CloseButton() }
            .onChange(of: source) { _, item in
                guard let item else { return }
                inspect {
                    guard let data = try await item.loadTransferable(type: Data.self) else {
                        throw MediaError.unexpectedData
                    }
                    return try await ScreenshotReader.prepare(data)
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.image]) { result in
                switch result {
                case .success(let address): inspect { try await ScreenshotReader.fromFile(address) }
                case .failure(let error): issue = readableError(error)
                }
            }
            .confirmationDialog("将预览图片发送到 trace.moe？", isPresented: $confirm, titleVisibility: .visible) {
                Button("发送图片并识别") { if let jpeg { compare(jpeg) } }
                Button("取消", role: .cancel) {}
            } message: {
                Text("服务会处理画面、记录 IP 用于限流。不会附加文件名和原始定位信息。请确认图片中没有个人隐私。")
            }
            .onDisappear {
                pending?.cancel(); upload?.cancel()
            }
            .statusMessage($issue)
        }
        .presentationDetents(jpeg == nil ? [.medium, .large] : [.large])
    }

    private var controls: some View {
        HStack(spacing: 14) {
            PhotosPicker(selection: $source, matching: .images, preferredItemEncoding: .current) {
                Label("选择照片", systemImage: "photo").font(.headline)
            }.buttonStyle(.glassProminent).accessibilityIdentifier("scenePhotos")
            Button("浏览文件", systemImage: "folder") { importing = true }
                .buttonStyle(.glass).accessibilityIdentifier("sceneFiles")
        }
        .frame(maxWidth: .infinity)
        .disabled(upload != nil)
    }

    private func result(_ item: SceneMatch) -> some View {
        Button {
            choose(item.title)
        } label: {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(item.title).font(.headline).foregroundStyle(.primary)
                    if let other = item.other { Text(other).font(.caption).foregroundStyle(.secondary) }
                    let details = [
                        item.episode, item.seconds.map(MediaTime.string),
                        "相似度 " + item.score.formatted(.percent.precision(.fractionLength(1))),
                    ]
                    .compactMap { $0 }.joined(separator: " · ")
                    Text(details).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "magnifyingglass")
            }.multilineTextAlignment(.leading)
        }
    }

    private func choose(_ input: String) {
        guard let title = input.nonEmpty else { return }
        search(String(title.prefix(180)))
        dismiss()
    }

    private func inspect(_ load: @escaping @MainActor () async throws -> Data) {
        pending?.cancel()
        source = nil
        jpeg = nil
        words = []
        manual = ""
        caption = nil
        candidates = nil
        pending = Task {
            defer { if !Task.isCancelled { pending = nil } }
            do {
                let bytes = try await load()
                try Task.checkCancellation()
                jpeg = bytes
                let results = try await ScreenshotReader.suggestions(bytes)
                try Task.checkCancellation()
                words = results
                manual = results.first ?? ""
                if results.isEmpty { caption = "没有识别到片名，可以尝试在线识别画面。" }
            } catch {
                guard !Task.isCancelled else { return }
                if jpeg == nil { issue = readableError(error) } else { caption = "本机暂时无法识别文字，可以手动输入片名。" }
            }
        }
    }

    private func compare(_ data: Data) {
        guard upload == nil else { return }
        upload = Task {
            defer { if !Task.isCancelled { upload = nil } }
            do {
                let result = try await SceneLookup.search(jpeg: data)
                try Task.checkCancellation()
                candidates = result
            } catch { if !Task.isCancelled { issue = readableError(error) } }
        }
    }
}
