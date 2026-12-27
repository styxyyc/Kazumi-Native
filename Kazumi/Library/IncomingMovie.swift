import CoreTransferable
import Foundation
import KazumiCore
import SwiftUI
import UniformTypeIdentifiers

/// Files launched by the system hold their security scope until the sheet closes. Drag-and-drop
/// gives the receiver a shorter-lived resource, so only the latter is staged in the temporary directory.
final class IncomingMovie: Sendable, Identifiable, Transferable {
    static let matroska = UTType(importedAs: "org.matroska.mkv", conformingTo: .movie)
    static var types: [UTType] { [.movie, .video, matroska] }

    static func accepts(_ url: URL) -> Bool {
        if url.pathExtension.lowercased() == "mkv" { return true }
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .movie) || type.conforms(to: .video)
    }
    let id = UUID()
    let url: URL
    private let ownsScope: Bool
    private let stagedIn: URL?

    init(opening url: URL) throws {
        guard url.isFileURL, url.host?.isEmpty != false || url.host == "localhost",
            Self.accepts(url)
        else {
            throw MediaError.message("请选择可播放的视频文件。")
        }
        self.url = url
        ownsScope = url.startAccessingSecurityScopedResource()
        stagedIn = nil
    }

    private init(copy: URL, folder: URL) {
        self.url = copy
        stagedIn = folder
        ownsScope = false
    }

    static func stage(_ source: URL) throws -> IncomingMovie {
        guard source.isFileURL else { throw MediaError.badAddress }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(
            "Kazumi-Drop-" + UUID().uuidString, isDirectory: true)
        let name = source.lastPathComponent
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else { throw MediaError.badAddress }
        let target = folder.appendingPathComponent(name)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        do {
            try LocalFiles.copyMovie(source, to: target)
            return IncomingMovie(copy: target, folder: folder)
        } catch {
            try? fm.removeItem(at: folder)
            throw error
        }
    }

    deinit {
        if ownsScope { url.stopAccessingSecurityScopedResource() }
        if let stagedIn { try? FileManager.default.removeItem(at: stagedIn) }
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: matroska) { file in try stage(file.file) }
        FileRepresentation(importedContentType: .movie) { file in try stage(file.file) }
        FileRepresentation(importedContentType: .video) { file in try stage(file.file) }
    }
}

struct IncomingBatch: Identifiable, Sendable {
    let id = UUID()
    let movies: [IncomingMovie]
    init(_ movies: [IncomingMovie]) {
        self.movies = movies.sorted {
            $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending
        }
    }
}

struct MovieImportOptions: View {
    let batch: IncomingBatch
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var showID: Int?
    @State private var name = ""
    @State private var issue: String?
    @State private var importing = MovieImport()
    @State private var expanded = false

    private var selected: LibraryEntry? { showID.flatMap { app.library.entries[$0] } }
    private var number: Int { selected?.appendNumber ?? 1 }
    private var newName: String {
        name.nonEmpty ?? batch.movies.first?.url.deletingPathExtension().lastPathComponent.nonEmpty ?? "我的视频"
    }
    private var available: [LibraryEntry] {
        app.library.entries.values.filter { $0.show.isPersonal }.sorted { $0.updated > $1.updated }
    }

    var body: some View {
        Form {
            Section {
                if !available.isEmpty {
                    Picker("添加到", selection: $showID) {
                        Text("新作品").tag(Int?.none)
                        ForEach(available) { entry in Text(entry.show.title).tag(Optional(entry.id)) }
                    }.accessibilityIdentifier("importDestination")
                }
                if selected == nil {
                    TextField("作品名称", text: $name).accessibilityIdentifier("incomingName")
                }
            } footer: {
                let mkv = batch.movies.contains { $0.url.pathExtension.lowercased() == "mkv" }
                Text("按文件名顺序，从第 \(number) 集开始添加。原文件保持不变。" + (mkv ? MovieImport.matroskaNote : "会保留一份本机副本。"))
            }
            Section("选取了 \(batch.movies.count) 个视频") {
                ForEach(
                    Array(batch.movies.prefix(expanded ? batch.movies.count : 6).enumerated()), id: \.element.id
                ) { index, movie in
                    HStack(spacing: 12) {
                        Text(String(number + index)).font(.caption.monospacedDigit().bold()).foregroundStyle(
                            .secondary
                        )
                        .frame(minWidth: 24)
                        Text(movie.url.lastPathComponent).font(.subheadline).lineLimit(2).truncationMode(.middle)
                    }
                }
                if !expanded, batch.movies.count > 6 { Button("查看全部") { expanded = true } }
            }
            Section {
                Button("导入并播放", systemImage: "play.fill") { start(play: true) }
                    .font(.headline).accessibilityIdentifier("importAndPlay")
                Button("仅添加到媒体库", systemImage: "square.stack") { start(play: false) }
                    .accessibilityIdentifier("importOnly")
            }
        }
        .onAppear { if name.isEmpty { name = newName } }
        .navigationTitle("导入视频").inlineTitle()
        .movieImportProgress(importing)
        .statusMessage($issue)
    }

    private func start(play: Bool) {
        guard !importing.running else { return }
        guard selected != nil || newName.count <= 300 else { issue = "名称请不要超过 300 个字。"; return }
        let show = selected?.show ?? Show.personal(title: newName, count: batch.movies.count)
        let first = number
        importing.start(batch.movies.map(\.url), in: app, show: show, first: first) {
            if play, let item = app.library.entries[show.id],
                let list = Playlist.local(item, request: PlayRequest(item.show, number: first))
            {
                app.start(list)
            } else {
                dismiss()
                app.openLibrary(.storage)
            }
        }
    }
}
