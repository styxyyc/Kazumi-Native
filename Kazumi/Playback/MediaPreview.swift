import AVFoundation
import KazumiCore

/// An isolated, silent player. Only the winner is connected to playback UI,
/// Now Playing, history, or audio output. No URL is written to disk.
@MainActor
struct MediaPreview {
    let player: AVPlayer
    var duration: Double { player.currentItem?.duration.seconds ?? 0 }
    var presentationSize: CGSize? { player.currentItem?.presentationSize }
    let layer: AVPlayerLayer
    let url: URL
    let point: Double
    let performance: SourcePerformance

    struct Target: Sendable {
        let position: Double
        let previousDuration: Double
        let intro: Int
        let heightLimit: Int
        let speed: Double

        // A cold seek into a redirected MP4 may involve several range requests.
        // Recovery can keep trying while the original player remains on screen.
        var recovering: Bool { previousDuration > 0 }
        var budget: Duration { recovering ? .seconds(12) : .seconds(8) }
    }

    @MainActor private final class Seek {
        var finished: Bool?
    }

    static func prepare(
        url: URL, userAgent: String?, target: Target, began: ContinuousClock.Instant,
        onReady: @MainActor () -> Void = {}
    ) async throws -> Self {
        try Task.checkCancellation()
        guard PlaybackNetwork.allowsSystemPlayer(url, route: CatalogRouting.shared.route) else {
            throw PlaybackFailure(.preparing, .init(.policy, proxy: true))
        }
        let item = PlayerMedia.mediaItem(url, userAgent: userAgent)
        item.preferredForwardBufferDuration = max(2, 1.5 * target.speed + 0.5)
        if target.heightLimit > 0 {
            item.preferredMaximumResolution = CGSize(width: target.heightLimit * 2, height: target.heightLimit)
        }
        let player = AVPlayer()
        player.isMuted = true
        player.allowsExternalPlayback = false
        player.preventsDisplaySleepDuringVideoPlayback = false
        // Keep the same renderer through preview, handoff and playback.
        // Taking a video output away from a running player can cause it to
        // advance its clock without ever rendering to a newly added layer.
        let layer = AVPlayerLayer(player: player)
        layer.frame = CGRect(x: 0, y: 0, width: 1280, height: 720)
        player.replaceCurrentItem(with: item)
        var keep = false
        defer {
            player.pause()
            if !keep {
                item.cancelPendingSeeks()
                layer.player = nil
                player.replaceCurrentItem(with: nil)
            }
        }

        // A ready item can still be minutes away from displaying video.
        // Measure the actual resume point, including page resolution and seek.
        func waitForMedia() async throws {
            guard ContinuousClock.now - began < target.budget else {
                throw PlaybackFailure(.preparing, error: URLError(.timedOut))
            }
            guard item.status != .failed else { throw await PlaybackFailure.media(item, at: .preparing) }
            try await Task.sleep(for: .milliseconds(25))
        }
        while item.status == .unknown { try await waitForMedia() }
        guard item.status == .readyToPlay else { throw await PlaybackFailure.media(item, at: .preparing) }
        #if os(macOS)
        onReady()
        #endif
        // A VOD manifest may acquire its duration just after readyToPlay.
        // Never seek a live/indefinite timeline as if it were this episode.
        if target.recovering || target.position > 0 {
            while item.duration.isIndefinite || !item.duration.isValid { try await waitForMedia() }
        }
        let duration = item.duration.seconds
        let opening = EpisodeTiming(duration: duration, intro: target.intro, outro: 0).opening
        let point = max(target.position, Double(opening))
        if point > 0 || target.recovering {
            guard SourcePerformance.canResume(at: point, duration: duration, previous: target.previousDuration)
            else { throw PlaybackFailure(.matching, .init(.noMatch)) }
        }
        #if os(iOS)
        onReady()
        #endif
        let displayed = try await cue(
            player: player, item: item, layer: layer, point: point, target: target,
            deadline: began + target.budget)
        let startup = (displayed - began) / .seconds(1)
        let rates = await rates(for: item, url: url, userAgent: userAgent, recovering: target.recovering)
        try Task.checkCancellation()
        guard item.status == .readyToPlay else { throw await PlaybackFailure.media(item, at: .preparing) }
        keep = true
        return Self(
            player: player, layer: layer, url: url, point: point,
            performance: SourcePerformance(startup: startup, throughput: rates.download, mediaRate: rates.media))
    }

    /// Reuse the already-open asset, decoder and HTTP connection. A paused
    /// preview is never simply unmuted at its old timestamp.
    func aligned(to target: Target, budget: Duration = .seconds(4)) async throws -> Self {
        try Task.checkCancellation()
        guard player.isMuted, !player.allowsExternalPlayback, layer.player === player,
            let item = player.currentItem, item.status == .readyToPlay,
            SourcePerformance.canResume(
                at: target.position, duration: item.duration.seconds, previous: target.previousDuration),
            (performance.headroom(speed: target.speed) ?? 1.05) >= 1.05
        else { throw MediaError.unexpectedData }
        let result = Self(player: player, layer: layer, url: url, point: target.position, performance: performance)
        if !result.canTakeOver(target) {
            player.pause()
            defer { player.pause() }
            item.preferredForwardBufferDuration = max(2, 1.5 * target.speed + 0.5)
            item.preferredMaximumResolution =
                target.heightLimit > 0
                ? CGSize(width: target.heightLimit * 2, height: target.heightLimit) : .zero
            do {
                _ = try await Self.cue(
                    player: player, item: item, layer: layer, point: target.position, target: target,
                    deadline: .now + budget)
            } catch {
                item.cancelPendingSeeks()
                throw error
            }
        }
        try Task.checkCancellation()
        guard result.canTakeOver(target) else { throw MediaError.unexpectedData }
        return result
    }

    private static func cue(
        player: AVPlayer, item: AVPlayerItem, layer: AVPlayerLayer, point: Double,
        target: Target, deadline: ContinuousClock.Instant
    ) async throws -> ContinuousClock.Instant {
        func waitForMedia(_ stage: PlaybackStage = .firstFrame) async throws {
            guard ContinuousClock.now < deadline else { throw PlaybackFailure(stage, error: URLError(.timedOut)) }
            guard item.status != .failed else { throw await PlaybackFailure.media(item, at: stage) }
            try await Task.sleep(for: .milliseconds(20))
        }
        let duration = item.duration.seconds
        let playlist = (item.asset as? AVURLAsset).map { HLSGrant.hasPlaylistExtension($0.url) } ?? false
        let seek = Seek()
        if point > 0 || item.currentTime().seconds > 0.15 {
            player.seek(
                to: CMTime(seconds: point, preferredTimescale: 600), toleranceBefore: .zero,
                toleranceAfter: .zero
            ) { completed in
                Task { @MainActor in seek.finished = completed }
            }
        } else {
            seek.finished = true
        }
        player.playImmediately(atRate: 1)
        while true {
            try Task.checkCancellation()
            guard item.status != .failed else { throw await PlaybackFailure.media(item, at: .firstFrame) }
            guard seek.finished != false else { throw PlaybackFailure(.firstFrame, .init(.decode)) }
            // HLS may report the target before it has loaded that segment.
            // Wait for a completed seek, a running clock and a visible frame.
            let time = item.currentTime().seconds
            if seek.finished == true, time.isFinite, time > point + 0.01, layer.isReadyForDisplay {
                // AVPlayer may display the next segment while its clock still
                // points into a missing opening. Recovery checks a longer cushion below.
                if !target.recovering, item.duration.isNumeric, bufferedSeconds(item, at: point) == 0 {
                    if item.loadedTimeRanges.contains(where: { $0.timeRangeValue.start.seconds > point }) {
                        throw await PlaybackFailure.media(item, at: .segment)
                    }
                    if playlist {
                        try await waitForMedia(.segment)
                        continue
                    }
                }
                #if os(macOS)
                guard time - point < 1 else { throw MediaError.unexpectedData }
                #else
                guard time - point < (target.recovering ? 0.2 : 1) else { throw MediaError.unexpectedData }
                #endif
                break
            }
            try await waitForMedia()
        }
        let displayed = ContinuousClock.now
        player.pause()
        if target.recovering {
            let cushion = min(1.5 * target.speed, duration - point - 0.1)
            while bufferedSeconds(item, at: point) < cushion { try await waitForMedia(.segment) }
        }
        return displayed
    }

    /// Require a playable cushion at the exact stalled position. A manifest,
    /// the availability of a key frame, or a speed test alone isn't enough.
    func canTakeOver(_ target: Target) -> Bool {
        guard layer.isReadyForDisplay, layer.player === player, player.rate == 0,
            abs(player.currentTime().seconds - target.position) < 0.2,
            let item = player.currentItem, item.status == .readyToPlay,
            SourcePerformance.canResume(
                at: target.position, duration: item.duration.seconds, previous: target.previousDuration)
        else { return false }
        let ahead = Self.bufferedSeconds(item, at: target.position)
        if let ratio = performance.headroom(speed: target.speed), ratio < 1.05 { return false }
        return ahead >= min(1.5 * target.speed, item.duration.seconds - target.position - 0.1)
    }

    static func bufferedSeconds(_ item: AVPlayerItem, at point: Double) -> Double {
        let ranges = item.loadedTimeRanges.map(\.timeRangeValue)
        var end = point
        for range in ranges where range.start.seconds <= end + 0.15 && range.end.isNumeric {
            end = max(end, range.end.seconds)
        }
        return end - point
    }

    private static func rates(
        for item: AVPlayerItem, url: URL, userAgent: String?, recovering: Bool
    ) async
        -> (download: Double?, media: Double?)
    {
        guard !url.isFileURL else { return (nil, nil) }
        #if os(iOS) && compiler(>=6.4)
        if #available(iOS 27, *), ProgressiveStatistics.permitsSample(url, recovering: recovering) {
            return await ProgressiveStatistics.read(
                log: { await item.accessLog },
                measure: { await rates(from: $0, item: item, url: url, userAgent: userAgent) })
        }
        #endif
        let log: AVPlayerItemAccessLog?
        // Xcode 26's SDK only declares the synchronous accessor.
        #if compiler(>=6.4)
        if #available(iOS 27, macOS 27, *) {
            log = await item.accessLog
        } else {
            log = item.accessLog()
        }
        #else
        log = item.accessLog()
        #endif
        return await rates(from: log, item: item, url: url, userAgent: userAgent)
    }

    private static func rates(
        from log: AVPlayerItemAccessLog?, item: AVPlayerItem, url: URL, userAgent: String?
    ) async -> (download: Double?, media: Double?) {
        // After a seek/variant change the last entry may have no media bytes
        // yet. Prefer the newest entry with an actual transfer measurement.
        let event =
            log?.events.last {
                ($0.observedBitrate.isFinite && $0.observedBitrate > 0)
                    || ($0.numberOfBytesTransferred > 0 && $0.transferDuration > 0)
            } ?? log?.events.last
        var download: Double?
        var media: Double?
        if let event {
            let bits = Double(event.numberOfBytesTransferred) * 8
            if event.observedBitrate.isFinite, event.observedBitrate > 0 {
                download = event.observedBitrate
            } else if bits > 0, event.transferDuration > 0 {
                download = bits / event.transferDuration
            }
            media = [event.indicatedAverageBitrate, event.indicatedBitrate, event.averageVideoBitrate]
                .first { $0 > 0 && $0.isFinite }
            if media == nil, bits > 0, event.segmentsDownloadedDuration > 0 {
                media = bits / event.segmentsDownloadedDuration
            }
        }
        // Signed progressive URLs can omit the extension. Avoid measuring
        // manifests and rely on the player's segment statistics for HLS.
        let ext = url.pathExtension.lowercased()
        if PlaybackCapabilities.progressiveFile(ext) || (event == nil && !["m3u8", "m3u"].contains(ext)) {
            if media == nil, let track = try? await item.asset.loadTracks(withMediaType: .video).first,
                let rate = try? await track.load(.estimatedDataRate), rate > 0
            {
                media = Double(rate)
            }
            // Progressive files often have no AVPlayer access log. Sample the
            // video itself, never a search page, playlist or advertised bitrate.
            if download == nil, !Task.isCancelled {
                download = await MediaRangeSample.measure(url, userAgent: userAgent)
            }
        }
        return (download, media)
    }
}

#if os(iOS)
/// Slow AVFoundation log reads must not disqualify a decoded progressive clip.
/// Stop waiting for the log before starting a single bounded fallback sample.
@MainActor
enum ProgressiveStatistics {
    typealias Rates = (download: Double?, media: Double?)

    static func permitsSample(_ url: URL, recovering: Bool) -> Bool {
        guard !recovering, PlaybackCapabilities.progressiveFile(url.pathExtension.lowercased()),
            url.user == nil, url.password == nil, url.query == nil, url.fragment == nil
        else { return false }
        #if DEBUG && targetEnvironment(simulator)
        if url.scheme == "http", url.host() == "127.0.0.1", url.port == 18374,
            ["/Dusk.mp4", "/Slow.mp4", "/Paced.mp4"].contains(url.path)
        {
            return true
        }
        #endif
        return WebAddress.allowed(url)
    }

    static func read<Log: Sendable>(
        log: @escaping @MainActor () async -> Log?,
        measure: @escaping @MainActor (Log?) async -> Rates
    ) async -> Rates {
        let start = ContinuousClock.now
        // A timely nil is still a completed log read. Preserve the original measurement budget.
        if let snapshot = await bounded(until: start + .milliseconds(150), log) {
            guard !Task.isCancelled else { return (nil, nil) }
            return await measure(snapshot)
        }
        // The whole fallback fits inside the 550 ms startup comparison window.
        return await bounded(until: start + .milliseconds(410), { await measure(nil) }) ?? (nil, nil)
    }

    // A task group would still join an uncooperative framework call on exit.
    // Finishing the stream also discards any result arriving after cancellation.
    private static func bounded<Value: Sendable>(
        until deadline: ContinuousClock.Instant, _ operation: @escaping @MainActor () async -> Value
    ) async -> Value? {
        guard !Task.isCancelled, ContinuousClock.now < deadline else { return nil }
        let (stream, result) = AsyncStream<Value>.makeStream(bufferingPolicy: .bufferingOldest(1))
        let work = Task {
            guard !Task.isCancelled else { return }
            let value = await operation()
            if !Task.isCancelled, ContinuousClock.now < deadline { result.yield(value) }
            result.finish()
        }
        let timer = Task {
            try? await Task.sleep(until: deadline, clock: .continuous)
            result.finish()
        }
        defer {
            work.cancel()
            timer.cancel()
            result.finish()
        }
        var values = stream.makeAsyncIterator()
        return await values.next()
    }
}
#endif

/// No cookies, redirects or disk cache. Only count actual body bytes from a
/// partial media response. Cancel immediately if the host ignores Range.
private final class MediaRangeSample: NSObject, URLSessionDataDelegate, Sendable {
    private static let limit = 192 * 1024
    private let chunks: AsyncStream<Int>.Continuation
    private init(_ chunks: AsyncStream<Int>.Continuation) { self.chunks = chunks }

    static func measure(_ url: URL, userAgent: String?) async -> Double? {
        guard CatalogRouting.shared.route == .system else { return nil }
        let (stream, continuation) = AsyncStream<Int>.makeStream()
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 1.2
        let delegate = MediaRangeSample(continuation)
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 1.2)
        request.setValue("bytes=0-\(limit - 1)", forHTTPHeaderField: "Range")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let task = session.dataTask(with: request)
        defer { session.invalidateAndCancel() }
        let start = ContinuousClock.now
        task.resume()
        var total = 0
        for await count in stream {
            total += count
            if total >= limit { break }
        }
        guard !Task.isCancelled, total >= 16 * 1024 else { return nil }
        return Double(total) * 8 / max(0.001, (ContinuousClock.now - start) / .seconds(1))
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? { nil }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse
    ) async -> URLSession.ResponseDisposition {
        guard let http = response as? HTTPURLResponse, http.statusCode == 206,
            http.value(forHTTPHeaderField: "Content-Range")?.lowercased().hasPrefix("bytes 0-") == true,
            (1...Int64(Self.limit)).contains(response.expectedContentLength),
            response.mimeType?.hasPrefix("video/") == true || response.mimeType == "application/octet-stream"
        else { return .cancel }
        return .allow
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        chunks.yield(data.count)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        chunks.finish()
    }
}
