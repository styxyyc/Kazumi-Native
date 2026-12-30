import AVFoundation
import Foundation
import KazumiCore
import Observation
#if os(iOS)
import UIKit
#endif
import UserNotifications

struct DownloadJob: Identifiable, Codable {
    enum State: String, Codable { case queued, connecting, transferring, paused, verifying, failed }
    let id: UUID
    let show: Show
    let number: Int
    var state: State = .queued
    var fraction = 0.0
    var packagePath: String?
    var stagedFile: String?
    var failure: String?
    var title: String { show.title + (show.episodeCount == 1 ? "" : " · 第 " + String(number) + " 集") }
    var canPause: Bool {
        stagedFile == nil && (state == .queued || state == .connecting || state == .transferring)
    }
    var canResume: Bool { stagedFile == nil && state == .paused }
}

/// URLSession manages transfers. This queue stores metadata and local destinations, never the source URL or headers.
@MainActor @Observable
final class DownloadCenter {
    static let shared = DownloadCenter()
    private(set) var jobs: [DownloadJob] = []
    private(set) var issue: String?
    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var tasks: [UUID: URLSessionTask] = [:]
    @ObservationIgnored private let preparation = DownloadPreparation()
    @ObservationIgnored private var workers: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var completions: [String: () -> Void] = [:]
    @ObservationIgnored private var finishedEvents: Set<String> = []
    @ObservationIgnored private var networkChanges: Task<Void, Never>?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private let direct: URLSession
    @ObservationIgnored private let video: AVAssetDownloadURLSession
    @ObservationIgnored private var canSave = true
    @ObservationIgnored private var verifying = Set<UUID>()

    private init() {
        let scope =
            (Bundle.main.bundleIdentifier ?? "app.kazuminative.viewer") + "." + LocalFiles.root.lastPathComponent
        func configuration(_ suffix: String) -> URLSessionConfiguration {
            #if os(macOS)
            // Direct files can start immediately while the Mac app is running.
            // AVAssetDownloadURLSession requires a system-managed configuration.
            let config: URLSessionConfiguration =
                suffix == ".files"
                ? .ephemeral : .background(withIdentifier: scope + suffix)
            #else
            let config = URLSessionConfiguration.background(withIdentifier: scope + suffix)
            #endif
            config.httpCookieStorage = nil
            config.urlCredentialStorage = nil
            config.httpMaximumConnectionsPerHost = 3
            #if os(iOS)
            config.sessionSendsLaunchEvents = true
            #endif
            config.isDiscretionary = false
            return config
        }
        let receiver = DownloadReceiver()
        direct = URLSession(configuration: configuration(".files"), delegate: receiver, delegateQueue: .main)
        video = AVAssetDownloadURLSession(
            configuration: configuration(".hls"), assetDownloadDelegate: receiver, delegateQueue: .main)
        if FileManager.default.fileExists(atPath: LocalFiles.transfers.path) {
            do {
                jobs = try JSONDecoder().decode([DownloadJob].self, from: Data(contentsOf: LocalFiles.transfers))
            } catch {
                canSave = false
                issue = "无法读取下载队列，已保留原记录。请解锁设备后重新打开应用。"
            }
        }
    }

    func attach(_ app: AppModel) {
        guard model == nil else { return }
        model = app
        let changes = CatalogRouting.shared.changes()
        networkChanges = Task { [weak self] in
            for await _ in changes {
                guard let self, !Task.isCancelled else { break }
                self.enforceRoute()
            }
        }
        let pending = Set(jobs.filter { $0.state != .failed }.map(\.id))
        guard !pending.isEmpty else { return }
        Task {
            let active = await direct.allTasks + video.allTasks
            for task in active {
                guard CatalogRouting.shared.route == .system else { task.cancel(); continue }
                guard let id = task.downloadID, pending.contains(id) else { continue }
                // The user may have cancelled this job while allTasks was suspended.
                guard let job = job(id), job.state != .failed else { task.cancel(); continue }
                tasks[id] = task
                if job.state == .paused {
                    if task.state == .running { task.suspend() }
                } else if task.state == .suspended {
                    task.resume()
                }
            }
            enforceRoute()
            monitor()
            for id in pending where tasks[id] == nil && workers[id] == nil {
                guard let job = job(id), job.state != .failed else { continue }
                if let saved = app.library.entries[job.show.id]?.files[job.number],
                    saved.name == job.stagedFile || (job.packagePath != nil && saved.assetPath == job.packagePath)
                {
                    forget(id)
                } else if job.state == .verifying {
                    verify(id)
                } else {
                    fail(id, "下载已中断，请重新选择来源。")
                }
            }
        }
    }

    /// Keep completed files and local verification jobs. A task handed off
    /// to the system may otherwise continue outside a newly selected route.
    private func enforceRoute() {
        guard CatalogRouting.shared.route != .system else { return }
        for job in jobs where job.state != .failed && job.state != .verifying && job.stagedFile == nil {
            preparation.cancel(job.id)
            tasks.removeValue(forKey: job.id)?.cancel()
            fail(job.id, PlaybackNetwork.downloadBoundary)
        }
    }

    func handleBackground(_ identifier: String, completion: @escaping () -> Void) {
        guard identifier == direct.configuration.identifier || identifier == video.configuration.identifier else {
            completion()
            return
        }
        completions[identifier] = completion
        flush()
    }

    func eventsEnded(_ identifier: String) {
        finishedEvents.insert(identifier)
        flush()
    }

    private func flush() {
        guard verifying.isEmpty else { return }
        for id in finishedEvents where completions[id] != nil {
            finishedEvents.remove(id)
            completions.removeValue(forKey: id)?()
        }
    }

    func job(showID: Int, number: Int) -> DownloadJob? {
        jobs.first { $0.show.id == showID && $0.number == number }
    }
    private func job(_ id: UUID) -> DownloadJob? { jobs.first { $0.id == id } }
    private func update(_ id: UUID, _ change: (inout DownloadJob) -> Void) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        change(&jobs[index])
        save()
    }

    @discardableResult private func save() -> Bool {
        guard canSave else { return false }
        do {
            try FileManager.default.createDirectory(at: LocalFiles.root, withIntermediateDirectories: true)
            try JSONEncoder().encode(jobs).write(
                to: LocalFiles.transfers, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            issue = nil
            return true
        } catch {
            issue = "无法保存下载队列，请检查设备存储空间。"
            return false
        }
    }

    func enqueue(_ track: PlayTrack, show: Show, resolved: URL? = nil) throws {
        guard canSave else { throw MediaError.message(issue ?? "下载队列不可用。") }
        guard model?.library.entries[show.id]?.files[track.number] == nil else {
            throw MediaError.message("本集已有本地副本。")
        }
        if let current = job(showID: show.id, number: track.number), current.state != .failed {
            throw MediaError.message("本集已在下载队列中。")
        }
        try schedule([track], show: show, resolved: resolved)
    }

    @discardableResult
    func enqueueSelection(_ tracks: [PlayTrack], show: Show) throws -> Int {
        guard let model else { throw MediaError.message("媒体库尚未就绪。") }
        let snapshot = OfflineEpisodes(showID: show.id, library: model.library, jobs: jobs)
        let selected = snapshot.eligible(tracks)
        guard !selected.isEmpty else { throw MediaError.message("所选剧集已在本机、正在下载或来源不可用。") }
        try schedule(selected, show: show)
        return selected.count
    }

    private func schedule(_ tracks: [PlayTrack], show: Show, resolved: URL? = nil) throws {
        guard canSave else { throw MediaError.message(issue ?? "下载队列不可用。") }
        try PlaybackNetwork.checkDownload(CatalogRouting.shared.route)
        let previous = jobs
        let numbers = Set(tracks.map(\.number))
        let added = tracks.map { DownloadJob(id: UUID(), show: show, number: $0.number) }
        jobs = jobs.filter { $0.show.id != show.id || $0.state != .failed || !numbers.contains($0.number) } + added
        guard save() else {
            jobs = previous
            throw MediaError.message(issue ?? "无法开始下载。")
        }
        for (job, track) in zip(added, tracks) {
            preparation.add(job.id) { [weak self] in
                guard let self, let model = self.model, let index = self.jobs.firstIndex(where: { $0.id == job.id })
                else { return }
                self.jobs[index].state = .connecting
                do {
                    try PlaybackNetwork.checkDownload(CatalogRouting.shared.route)
                    let url: URL
                    if let resolved { url = resolved } else { url = try await model.resolveTrack(track) }
                    try await self.begin(job, url: url, userAgent: track.rule?.userAgent)
                } catch {
                    if !Task.isCancelled { self.fail(job.id, readableError(error)) }
                }
            }
        }
    }

    private func canStart(_ job: DownloadJob) throws -> Bool {
        try Task.checkCancellation()
        try PlaybackNetwork.checkDownload(CatalogRouting.shared.route)
        guard self.job(job.id)?.state == .connecting, let model else { return false }
        guard model.library.entries[job.show.id]?.files[job.number] == nil else {
            forget(job.id)
            return false
        }
        return true
    }

    private func begin(_ job: DownloadJob, url: URL, userAgent: String?) async throws {
        guard try canStart(job) else { return }
        guard Self.permitted(url) else { throw MediaError.badAddress }
        let task: URLSessionTask
        if PlaybackNetwork.isPlaylistDownload(url) {
            let options: [String: Any] = userAgent.map { [AVURLAssetHTTPUserAgentKey: $0] } ?? [:]
            let asset = AVURLAsset(url: url, options: options)
            let config = await MediaPreferences().downloadConfiguration(for: asset, title: job.title)
            guard try canStart(job) else { return }
            task = video.makeAssetDownloadTask(downloadConfiguration: config)
        } else {
            var request = URLRequest(url: url)
            if let userAgent { request.setValue(userAgent, forHTTPHeaderField: "User-Agent") }
            task = direct.downloadTask(with: request)
        }
        task.taskDescription = job.id.uuidString
        tasks[job.id] = task
        update(job.id) { $0.state = .transferring }
        task.resume()
        monitor()
    }

    nonisolated private static func permitted(_ url: URL) -> Bool {
        #if DEBUG && (targetEnvironment(simulator) || os(macOS))
        if LocalFiles.hostsUnitTests || ProcessInfo.processInfo.arguments.contains("-fixtureDownloads"),
            [
                "http://127.0.0.1:18374/Dusk.mp4", "http://127.0.0.1:18374/Master.m3u8",
                "http://127.0.0.1:18374/Slow.mp4", "http://127.0.0.1:18374/Error.mp4",
            ].contains(url.absoluteString)
        {
            return true
        }
        #endif
        return WebAddress.allowed(url)
    }

    private var hasTransfers: Bool {
        jobs.contains { $0.state == .transferring && tasks[$0.id] != nil }
    }

    private func monitor() {
        guard hasTransfers else {
            ticker?.cancel()
            ticker = nil
            return
        }
        guard ticker == nil else { return }
        ticker = Task {
            while !Task.isCancelled && hasTransfers {
                for index in jobs.indices where jobs[index].state == .transferring {
                    guard let task = tasks[jobs[index].id] else { continue }
                    let value = task.progress.fractionCompleted
                    if value.isFinite, jobs[index].fraction != value {
                        jobs[index].fraction = max(0, min(1, value))
                    }
                }
                try? await Task.sleep(for: .milliseconds(450))
            }
            if !Task.isCancelled { ticker = nil }
        }
    }

    func toggle(_ id: UUID) {
        guard let item = job(id) else { return }
        setPaused(!item.canResume) { $0.id == id }
    }

    func setPaused(_ paused: Bool, showID: Int) {
        setPaused(paused) { $0.show.id == showID }
    }

    private func setPaused(_ paused: Bool, matching: (DownloadJob) -> Bool) {
        guard CatalogRouting.shared.route == .system else { enforceRoute(); return }
        let indices = jobs.indices.filter {
            let job = jobs[$0]
            return matching(job) && (paused ? job.canPause : job.canResume)
        }
        guard !indices.isEmpty else { return }
        let preparing = preparation.setPaused(paused, ids: Set(indices.map { jobs[$0].id }))
        for index in indices {
            let id = jobs[index].id
            let task = tasks[id]
            if paused { task?.suspend() } else { task?.resume() }
            // Persist the latest intent even before attach has the system task.
            let queued = task == nil && preparing.contains(id)
            jobs[index].state = paused ? .paused : (queued ? .queued : .transferring)
        }
        save()
        monitor()
    }

    func cancel(_ id: UUID) {
        guard let job = job(id), job.state != .verifying else { return }
        preparation.cancel(id)
        workers.removeValue(forKey: id)?.cancel()
        tasks.removeValue(forKey: id)?.cancel()
        clean(job)
        forget(id)
    }

    private func forget(_ id: UUID) {
        jobs.removeAll { $0.id == id }
        save()
    }

    func willDownload(_ id: UUID, to location: URL) {
        guard let item = job(id), item.state != .failed else { return }
        let home = URL(filePath: NSHomeDirectory())
        #if os(macOS)
        let relative = MacDownloadLocation.path(location, home: home)
        #else
        let relative = AssetPath.managed(location, home: home)
        #endif
        guard let path = relative else {
            tasks[id]?.cancel()
            fail(id, "系统未提供可保存的离线包位置。")
            return
        }
        update(id) { $0.packagePath = path }
    }

    func stage(_ id: UUID, response: URLResponse?, at location: URL) {
        guard let item = job(id), item.state != .failed else { return }
        guard let response = response as? HTTPURLResponse, (200...299).contains(response.statusCode),
            let url = response.url, Self.permitted(url)
        else {
            fail(id, "下载地址不可用，请重新选择来源。")
            return
        }
        guard !PlaybackNetwork.isPlaylistDownload(url, mimeType: response.mimeType) else {
            fail(id, "下载地址返回了播放清单。请改选以 .m3u 或 .m3u8 结尾的点播线路。")
            return
        }
        let ext = url.pathExtension.lowercased()
        let suffix =
            ["m4v", "mp4", "mov"].contains(ext) ? ext : (response.mimeType == "video/quicktime" ? "mov" : "mp4")
        do {
            // An ordinary URLSession download URL is valid only for this delegate call.
            let target = try LocalFiles.mediaDirectory().appendingPathComponent(id.uuidString)
                .appendingPathExtension(suffix)
            try FileManager.default.moveItem(at: location, to: target)
            update(id) { $0.stagedFile = target.lastPathComponent }
        } catch { fail(id, "无法写入下载文件，请检查存储空间。") }
    }

    func ended(_ id: UUID, error: Error?) {
        tasks[id] = nil
        guard let job = job(id), job.state != .failed else { return }
        if let error {
            let code = (error as NSError).code
            let message =
                code == NSURLErrorCannotWriteToFile ? "设备存储空间不足或文件不可写。" : "下载未完成，请检查网络和视频格式。（" + String(code) + "）"
            fail(id, message)
        } else {
            verify(id)
        }
    }

    private func verify(_ id: UUID) {
        guard let job = job(id), !verifying.contains(id) else { return }
        verifying.insert(id)
        update(id) { $0.state = .verifying }
        workers[id] = Task {
            defer {
                workers[id] = nil
                verifying.remove(id)
                flush()
            }
            do {
                guard let url = Self.destination(job), let model else {
                    throw MediaError.message("没有找到离线文件，请重新下载。")
                }
                let size = try await Self.validate(url, package: job.packagePath != nil)
                let file = SavedFile(
                    name: url.lastPathComponent, displayName: job.title, bytes: size.bytes, downloaded: true,
                    assetPath: job.packagePath, sizeIncomplete: size.incomplete)
                try await model.attachFiles([job.number: file], to: job.show)
                forget(id)
            } catch { fail(id, readableError(error)) }
        }
    }

    nonisolated private static func validate(
        _ url: URL, package: Bool
    ) async throws -> (bytes: Int64, incomplete: Bool) {
        let asset = AVURLAsset(url: url)
        guard try await asset.load(.isPlayable), try await !asset.load(.hasProtectedContent) else {
            throw MediaError.message("此媒体不支持离线播放。")
        }
        if package {
            // HLS exposes variants and its offline asset cache before an AVPlayerItem loads its tracks.
            guard asset.assetCache?.isPlayableOffline == true else {
                throw MediaError.message("系统未能保存完整的离线视频，请检查是否为可下载的点播流。")
            }
            let variants = try await asset.load(.variants)
            guard variants.contains(where: { $0.videoAttributes != nil }) else {
                throw MediaError.message("离线包中没有视频版本。")
            }
            return packageSize(at: url)
        }
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard !tracks.isEmpty else { throw MediaError.message("下载内容没有可播放的视频轨道。") }
        let count = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard count > 0 else { throw MediaError.unexpectedData }
        return (Int64(count), false)
    }

    // Once AVFoundation confirms offline playback, an unreadable size only limits the estimate.
    nonisolated private static func packageSize(at url: URL) -> (bytes: Int64, incomplete: Bool) {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey]
        var incomplete = false
        guard
            let items = FileManager.default.enumerator(
                at: url, includingPropertiesForKeys: Array(keys),
                errorHandler: { _, _ in
                    incomplete = true
                    return true
                })
        else { return (0, true) }
        var bytes: Int64 = 0
        for case let item as URL in items {
            let values = try? item.resourceValues(forKeys: keys)
            if values?.isDirectory == true { continue }
            guard let count = values?.fileSize, count >= 0 else {
                incomplete = true
                continue
            }
            guard Int64(count) <= Int64.max - bytes else { return (.max, true) }
            bytes += Int64(count)
        }
        return (bytes, incomplete)
    }

    private static func destination(_ job: DownloadJob) -> URL? {
        if let path = job.packagePath { return AssetPath.absolute(path, home: URL(filePath: NSHomeDirectory())) }
        guard let name = job.stagedFile, name.hasPrefix(job.id.uuidString + "."), !name.contains("/") else {
            return nil
        }
        return LocalFiles.media.appendingPathComponent(name)
    }

    private func clean(_ job: DownloadJob) {
        guard let url = Self.destination(job),
            model?.library.entries[job.show.id]?.files[job.number].flatMap(LocalFiles.location) != url
        else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private func fail(_ id: UUID, _ message: String) {
        if let item = job(id) { clean(item) }
        update(id) {
            $0.state = .failed
            $0.failure = message
            $0.packagePath = nil
            $0.stagedFile = nil
        }
    }
}

private extension URLSessionTask {
    var downloadID: UUID? { taskDescription.flatMap(UUID.init(uuidString:)) }
}

/// These two sessions deliver delegate callbacks on OperationQueue.main, preserving event order.
private final class DownloadReceiver: NSObject, AVAssetDownloadDelegate, URLSessionDownloadDelegate {
    func urlSession(_ session: URLSession, assetDownloadTask: AVAssetDownloadTask, willDownloadTo location: URL) {
        guard let id = assetDownloadTask.downloadID else { return }
        MainActor.assumeIsolated { DownloadCenter.shared.willDownload(id, to: location) }
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL
    ) {
        guard let id = downloadTask.downloadID else { return }
        MainActor.assumeIsolated { DownloadCenter.shared.stage(id, response: downloadTask.response, at: location) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let id = task.downloadID else { return }
        MainActor.assumeIsolated { DownloadCenter.shared.ended(id, error: error) }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        guard let identifier = session.configuration.identifier else { return }
        MainActor.assumeIsolated { DownloadCenter.shared.eventsEnded(identifier) }
    }
}

#if os(iOS)
final class DownloadBridge: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = ReminderDelegate.shared
        return true
    }

    func application(
        _ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        DownloadCenter.shared.handleBackground(identifier, completion: completionHandler)
    }
}
#endif
