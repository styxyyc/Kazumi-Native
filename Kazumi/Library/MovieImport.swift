import KazumiCore
import SwiftUI

/// One user action owns the whole batch. Once all files have been validated the atomic library
/// save is allowed to finish. Cancelling before that point rolls the whole batch back.
@MainActor @Observable
final class MovieImport {
    enum Phase {
        case preparing
        case copying(Progress, matroska: Bool)
        case remuxing(Double)
    }

    static let matroskaNote = "MKV 将生成 MP4 播放副本。会先检查设备和轨道，遇到无法保留的副轨会请你确认。文字字幕保留对白和时间。"
    private(set) var question: MatroskaInspection?
    @ObservationIgnored private var decision: CheckedContinuation<Set<Int>, Error>?
    private(set) var count = 0
    private(set) var completed = 0
    private(set) var phase: Phase = .preparing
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
        completed = 0
        issue = nil
        task = Task {
            defer {
                phase = .preparing
                running = false
                cancelling = false
                task = nil
            }
            do {
                try await app.importFiles(
                    files, to: show, from: first, replacing: replacing, folder: folder,
                    confirmTracks: .init(choose: { try await self.confirm($0) }),
                    progress: {
                        self.completed = $0
                        self.phase = .preparing
                    },
                    copying: { copy, matroska in self.phase = .copying(copy, matroska: matroska) },
                    preparing: { value in
                        // A stalled writer may restart once. Only compare values within this remux.
                        if case .remuxing(let previous) = self.phase, value <= previous { return }
                        self.phase = .remuxing(value)
                    })
                if !Task.isCancelled { onSaved() }
            } catch {
                if !Task.isCancelled { issue = readableError(error) }
            }
        }
    }

    private func confirm(_ report: MatroskaInspection) async throws -> Set<Int> {
        try Task.checkCancellation()
        guard running, !cancelling, decision == nil else { throw CancellationError() }
        return try await withCheckedThrowingContinuation { continuation in
            decision = continuation
            question = report
        }
    }

    func acceptSkippedTracks() {
        guard !cancelling, let question, let decision else { return }
        self.decision = nil
        self.question = nil
        decision.resume(returning: question.proposedSkips)
    }

    func cancel() {
        guard running, completed < count, !cancelling else { return }
        cancelling = true
        phase = .preparing
        task?.cancel()
        let pending = decision
        decision = nil
        question = nil
        pending?.resume(throwing: CancellationError())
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
            .accessibilityHidden(process.running)
            .overlay {
                if let report = process.question {
                    MovieTrackReview(process: process, report: report)
                } else if process.running {
                    VStack(spacing: 16) {
                        if process.cancelling {
                            ProgressView("正在取消导入")
                        } else if process.completed == process.count {
                            ProgressView("正在保存到媒体库")
                        } else {
                            if process.count > 1 {
                                Text("视频 \(process.completed + 1) / \(process.count)")
                                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                                    .accessibilityLabel("第 \(process.completed + 1) 个视频，共 \(process.count) 个")
                            }
                            fileProgress.frame(maxWidth: 222)
                            Button("取消导入", role: .cancel, action: process.cancel)
                                .accessibilityIdentifier("cancelMovieImport")
                        }
                    }.padding(24).glassEffect(.regular, in: .rect(cornerRadius: 24))
                }
            }
            .onDisappear { process.cancel() }
            .statusMessage($process.issue)
    }

    @ViewBuilder private var fileProgress: some View {
        switch process.phase {
        case .preparing:
            ProgressView("正在准备视频文件")
        case .copying(let copy, let matroska):
            ProgressView(copy)
                .progressViewStyle(MovieCopyStyle(matroska: matroska))
                .id(ObjectIdentifier(copy))
        case .remuxing(let value):
            // MatroskaRemux reports 0.98 immediately before checking the finished tracks.
            if value >= 0.98 {
                ProgressView("正在检查播放副本")
            } else {
                MovieTransferBar(title: "正在将 MKV 转封装为 MP4", fraction: value)
            }
        }
    }
}

private struct MovieCopyStyle: ProgressViewStyle {
    let matroska: Bool

    func makeBody(configuration: Configuration) -> some View {
        // A same-volume clone can finish without moving any bytes. Skip a flashing 0–100% bar.
        if let value = configuration.fractionCompleted, value > 0 {
            if value < 1 {
                MovieTransferBar(title: matroska ? "正在暂存 MKV" : "正在复制视频", fraction: value)
            } else {
                ProgressView(matroska ? "正在准备转封装" : "正在检查视频").progressViewStyle(.circular)
            }
        } else {
            ProgressView(matroska ? "正在准备 MKV 文件" : "正在准备视频文件").progressViewStyle(.circular)
        }
    }
}

private struct MovieTransferBar: View {
    let title: String
    let fraction: Double

    var body: some View {
        ProgressView(value: fraction) {
            Text(title)
        } currentValueLabel: {
            Text(fraction, format: .percent.precision(.fractionLength(0)).rounded(rule: .down))
                .monospacedDigit()
        }
        .progressViewStyle(.linear)
    }
}

private struct MovieTrackReview: View {
    let process: MovieImport
    let report: MatroskaInspection

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("确认跳过不兼容的副轨").font(.headline).accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(verbatim: report.fileName).font(.subheadline.weight(.medium))
                    Text("以下选择只影响这份播放副本，原文件保持不变。")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Label("保留的轨道", systemImage: "checkmark.circle").font(.subheadline.bold())
                    ForEach(report.kept) { item in
                        Text(verbatim: item.summary).font(.callout)
                    }
                    Divider()
                    Label("需要跳过的轨道", systemImage: "exclamationmark.triangle")
                        .font(.subheadline.bold()).foregroundStyle(.orange)
                    ForEach(report.incompatible) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: item.summary).font(.callout)
                            Text(item.issue?.errorDescription ?? "无法保留此轨道。")
                                .foregroundStyle(.secondary).font(.footnote)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            Button(action: process.acceptSkippedTracks) {
                Text("跳过所列副轨并继续").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("confirmMovieTrackSkip")
            Button(role: .cancel, action: process.cancel) {
                Text(process.count > 1 ? "取消整批导入" : "取消导入").frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("cancelMovieImport")
        }
        .padding(20)
        .frame(maxWidth: 510, maxHeight: 580)
        .background(.regularMaterial, in: .rect(cornerRadius: 22))
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black.opacity(0.16))
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier("movieTrackReview")
    }
}
