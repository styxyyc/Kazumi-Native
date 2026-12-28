import AVFoundation
import KazumiCore

/// An isolated, silent player. Only the winner is connected to playback UI,
/// Now Playing, history, or audio output. No URL is written to disk.
@MainActor
struct MediaPreview {
    let player: AVPlayer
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
        let item = AppleEngine.mediaItem(url, userAgent: userAgent)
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
            guard ContinuousClock.now - began < target.budget else { throw URLError(.timedOut) }
            guard item.status != .failed else { throw MediaError.unexpectedData }
            try await Task.sleep(for: .milliseconds(25))
        }
        while item.status == .unknown { try await waitForMedia() }
        guard item.status == .readyToPlay else { throw MediaError.unexpectedData }
        onReady()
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
            else { throw MediaError.unexpectedData }
        }
        let seek = Seek()
        if point > 0 {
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
            guard item.status != .failed, seek.finished != false else { throw MediaError.unexpectedData }
            // HLS may report the target before it has loaded that segment.
            // Wait for a completed seek, a running clock and a visible frame.
            let time = item.currentTime().seconds
            if seek.finished == true, time.isFinite, time > point + 0.01, layer.isReadyForDisplay {
                guard time - point < 1 else { throw MediaError.unexpectedData }
                break
            }
            try await waitForMedia()
        }
        let startup = (ContinuousClock.now - began) / .seconds(1)
        player.pause()
        if target.recovering {
            let cushion = min(1.5 * target.speed, duration - point - 0.1)
            while bufferedSeconds(item, at: point) < cushion { try await waitForMedia() }
        }
        let rates = await rates(for: item, url: url, userAgent: userAgent)
        try Task.checkCancellation()
        guard item.status == .readyToPlay else { throw MediaError.unexpectedData }
        keep = true
        return Self(
            player: player, layer: layer, url: url, point: point,
            performance: SourcePerformance(startup: startup, throughput: rates.download, mediaRate: rates.media))
    }

    /// Require a playable cushion at the exact stalled position. A manifest,
    /// the availability of a key frame, or a speed test alone isn't enough.
    func canTakeOver(_ target: Target) -> Bool {
        guard layer.isReadyForDisplay, layer.player === player,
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
        for item: AVPlayerItem, url: URL, userAgent: String?
    ) async
        -> (download: Double?, media: Double?)
    {
        guard !url.isFileURL else { return (nil, nil) }
        let log: AVPlayerItemAccessLog?
        if #available(iOS 27, macOS 27, *) {
            log = await item.accessLog
        } else {
            log = item.accessLog()
        }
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
        if ["mp4", "mov", "m4v"].contains(ext) || (event == nil && !["m3u8", "m3u"].contains(ext)) {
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

/// No cookies, redirects or disk cache. Only count actual body bytes from a
/// partial media response. Cancel immediately if the host ignores Range.
private final class MediaRangeSample: NSObject, URLSessionDataDelegate, Sendable {
    private static let limit = 192 * 1024
    private let chunks: AsyncStream<Int>.Continuation
    private init(_ chunks: AsyncStream<Int>.Continuation) { self.chunks = chunks }

    static func measure(_ url: URL, userAgent: String?) async -> Double? {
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
