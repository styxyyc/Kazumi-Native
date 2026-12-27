import KazumiCore
import SwiftUI

/// One user action owns the whole batch. Once all files have been validated the atomic library
/// save is allowed to finish. Cancelling before that point rolls the whole batch back.
@MainActor @Observable
final class MovieImport {
    static let matroskaNote = "MKV 会生成 MP4 播放副本。支持 H.264 或 HEVC 视频、AAC-LC 和固定帧长的单声道或立体声 FLAC 音轨。文字字幕保留对白和时间。"
    private(set) var count = 0
    private(set) var completed = 0
    private(set) var fraction = 0.0
    private(set) var kinds: [String] = []
    var preparingMatroska: Bool { kinds.indices.contains(completed) && kinds[completed] == "mkv" }
    private(set) var cancelling = false
    private(set) var running = false
    var issue: String?
    @ObservationIgnored private var task: Task<Void, Never>?

    func start(
        _ files: [URL], in app: AppModel, show: Show, first: Int, replacing: [Int: SavedFile] = [:],
        folder: FolderSelection? = nil,
        onSaved: @escaping @MainActor () -> Void = {}
    ) {
        guard !running, !files.isEmpty else { return }
        running = true
        cancelling = false
        count = files.count
        kinds = files.sorted(by: MovieFolder.before).map { $0.pathExtension.lowercased() }
        completed = 0
        fraction = 0
        issue = nil
        task = Task {
            defer {
                running = false
                cancelling = false
                task = nil
            }
            do {
                try await app.importFiles(
                    files, to: show, from: first, replacing: replacing, folder: folder,
                    progress: {
                        self.completed = $0; self.fraction = 0
                    },
                    preparing: { self.fraction = max(self.fraction, $0) })
                if !Task.isCancelled { onSaved() }
            } catch {
                if !Task.isCancelled { issue = readableError(error) }
            }
        }
    }

    func cancel() {
        guard running, completed < count, !cancelling else { return }
        cancelling = true
        task?.cancel()
    }
}

extension View {
    func movieImportProgress(_ process: MovieImport) -> some View {
        modifier(MovieImportProgress(process: process))
    }
}

private struct MovieImportProgress: ViewModifier {
    @Bindable var process: MovieImport
    func body(content: Content) -> some View {
        content
            .disabled(process.running)
            .interactiveDismissDisabled(process.running)
            .overlay {
                if process.running {
                    VStack(spacing: 16) {
                        if process.cancelling {
                            ProgressView("正在取消导入")
                        } else if process.completed == process.count {
                            ProgressView("正在保存到媒体库")
                        } else {
                            if process.count > 1 || process.fraction > 0 {
                                ProgressView(
                                    value: Double(process.completed) + process.fraction,
                                    total: Double(process.count)
                                ) {
                                    if process.count > 1 {
                                        Text("正在导入 \(process.completed + 1) / \(process.count)")
                                    } else {
                                        Text("正在准备 MKV 播放副本")
                                    }
                                } currentValueLabel: {
                                    if process.preparingMatroska {
                                        HStack {
                                            if process.count > 1 { Text("准备 MKV 播放副本") }
                                            Spacer()
                                            Text(process.fraction, format: .percent.precision(.fractionLength(0)))
                                                .monospacedDigit()
                                        }.foregroundStyle(.secondary)
                                    }
                                }.frame(maxWidth: 222)
                            } else {
                                ProgressView(process.preparingMatroska ? "正在准备 MKV 播放副本" : "正在导入视频")
                            }
                            Button("取消导入", role: .cancel, action: process.cancel)
                                .accessibilityIdentifier("cancelMovieImport")
                        }
                    }.padding(24).glassEffect(.regular, in: .rect(cornerRadius: 24))
                }
            }
            .onDisappear { process.cancel() }
            .statusMessage($process.issue)
    }
}
