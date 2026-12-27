import KazumiCore
import SwiftUI
import UniformTypeIdentifiers

struct OpenMediaView: View {
    var request: PlayRequest?
    var choose: (Playlist) -> Void
    @Environment(AppModel.self) private var app
    @State private var name = ""
    @State private var address = ""
    @State private var files = false
    @State private var pickingFolder = false
    @State private var scanning: URL?
    @State private var folder: MovieFolder?
    @State private var importing = MovieImport()
    @State private var replace = false
    @State private var previous: [Int: SavedFile] = [:]
    @State private var error: String?
    @FocusState private var focused: Bool
    private var selectFilesTitle: LocalizedStringKey {
        #if os(macOS)
        "选择视频文件…"
        #else
        "从“文件”选取"
        #endif
    }

    var body: some View {
        Form {
            if let request {
                Section {
                    Label("\(request.show.title) · 第 \(request.number) 集", systemImage: "tv")
                        .font(.headline)
                } footer: {
                    Text("所选视频将与本集关联，保留原有观看进度。")
                }
            } else {
                Section("视频名称") { TextField("可选，默认使用文件名", text: $name).accessibilityIdentifier("mediaTitle") }
            }
            if request?.download != true {
                Section {
                    Button(selectFilesTitle, systemImage: "folder") {
                        previous = [:]
                        if let request, let old = app.library.entries[request.show.id]?.files[request.number] {
                            previous[request.number] = old
                            replace = true
                        } else {
                            files = true
                        }
                    }
                    .accessibilityIdentifier("chooseFile")
                    .confirmationDialog("替换本集的应用内副本？", isPresented: $replace, titleVisibility: .visible) {
                        Button("继续选取", role: .destructive) { files = true }
                    } message: {
                        Text("新视频导入成功后会移除旧副本。原始文件和观看进度会保留。")
                    }
                    if request == nil {
                        Button("导入文件夹", systemImage: "folder.badge.plus") {
                            #if DEBUG && targetEnvironment(simulator)
                            if ProcessInfo.processInfo.arguments.contains("-fixtureFolder") {
                                do { scanning = try MovieFolder.fixture() } catch {
                                    self.error = readableError(error)
                                }
                                return
                            }
                            #endif
                            pickingFolder = true
                        }
                        .accessibilityIdentifier("chooseFolder")
                        .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { result in
                            switch result {
                            case .success(let url): scanning = url
                            case .failure(let issue): error = readableError(issue)
                            }
                        }
                    }
                } footer: {
                    Text(
                        request == nil
                            ? "可以多选视频。选择文件夹可核对集序和同名字幕，只读取当前层。兼容的 MKV 会生成 MP4 播放副本，原文件不变。"
                            : "应用会保留本机副本，兼容的 MKV 会换封装为 MP4。可在媒体库中移除。")
                }
            }
            Section {
                HStack {
                    TextField("https://…", text: $address, axis: .vertical)
                        .lineLimit(1...4).inputKeyboard(.url).preserveCase()
                        .autocorrectionDisabled()
                        .focused($focused).accessibilityIdentifier("mediaURL")
                    PasteButton(payloadType: String.self) { values in
                        if let value = values.first { address = value.trimmed }
                    }.labelStyle(.iconOnly).controlSize(.small)
                }
                Button(
                    request?.action == .chooseDownloads ? "选择下载集数" : (request?.download == true ? "开始下载" : "打开网址"),
                    systemImage: request?.download == true ? "arrow.down.circle" : "play.fill"
                ) { openURL() }
                .disabled(address.trimmed.isEmpty).accessibilityIdentifier("openURL")
            } header: {
                Text(request?.download == true ? "下载网址" : "播放网址")
            } footer: {
                Text(
                    request?.download == true
                        ? "仅下载有权保存的 HTTPS 视频。支持 MP4 和可离线的 m3u8 点播流。"
                        : "使用有权访问的 HTTPS 媒体直链，如 HLS 或 MP4。成功播放后网址会保存在本机，不包含在媒体库备份中。")
            }
            if request == nil {
                Section {
                    Button("播放测试片", systemImage: "play.rectangle") {
                        if let list = Playlist.diagnostic() { choose(list) } else { error = "未找到测试片。" }
                    }.accessibilityIdentifier("sampleMovie")
                } footer: {
                    Text("《暮色湖畔》是 40 秒的原创静音短片，用于检查本机播放效果，不记入观看历史。")
                }
                #if DEBUG && targetEnvironment(simulator)
                if ProcessInfo.processInfo.arguments.contains("-fixtureLibrary"),
                    let url = Bundle.main.url(forResource: "Dusk", withExtension: "mp4")
                {
                    Button("导入两集测试片") {
                        name = "暮色湖畔"
                        bringIn([url, url])
                    }.accessibilityIdentifier("fixtureLibrary")
                }
                #endif
            }
        }
        .navigationTitle(request == nil ? "打开视频" : "关联视频")
        #if os(macOS)
        .onAppear { focused = true }
        #endif
        .inlineTitle()
        .disabled(scanning != nil)
        .overlay {
            if scanning != nil {
                VStack(spacing: 14) {
                    ProgressView("正在读取文件夹")
                    Button("取消") { scanning = nil }
                }.padding(24).glassEffect(.regular, in: .rect(cornerRadius: 24))
            }
        }
        .task(id: scanning) {
            guard let selected = scanning else { return }
            do {
                let value = try await MovieFolder.open(selected)
                if !Task.isCancelled { folder = value }
            } catch { if !Task.isCancelled { self.error = readableError(error) } }
            if scanning == selected { scanning = nil }
        }
        .navigationDestination(item: $folder) { picked in
            FolderReview(folder: picked, name: name)
        }
        .movieImportProgress(importing)
        .statusMessage($error)
        .fileImporter(
            isPresented: $files, allowedContentTypes: IncomingMovie.types, allowsMultipleSelection: request == nil
        ) { result in
            switch result {
            case .success(let urls): bringIn(urls)
            case .failure(let issue): error = readableError(issue)
            }
        }
    }

    private func openURL() {
        do {
            let url = try WebAddress.checked(address)
            let title =
                name.nonEmpty ?? url.deletingPathExtension().lastPathComponent.nonEmpty ?? url.host() ?? "网络视频"
            let show = request?.show ?? Show.personal(title: title)
            let n = request?.number ?? 1
            let req = request ?? PlayRequest(show)
            var item = app.library.entries[show.id] ?? LibraryEntry(show: show)
            item.links[n] = url
            if let queue = Playlist.local(item, request: req, selected: .link) {
                choose(queue)
            } else {
                error = "无法打开该网址。"
            }
        } catch { self.error = readableError(error) }
    }

    private func bringIn(_ urls: [URL]) {
        guard !importing.running,
            let first = urls.min(by: {
                $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
            })
        else { return }
        let show =
            request?.show
            ?? Show.personal(
                title: name.nonEmpty ?? first.deletingPathExtension().lastPathComponent, count: urls.count)
        let start = request?.number ?? 1
        importing.start(urls, in: app, show: show, first: start, replacing: previous) {
            if let item = app.library.entries[show.id],
                let queue = Playlist.local(item, request: request ?? PlayRequest(show))
            {
                choose(queue)
            }
        }
    }
}
