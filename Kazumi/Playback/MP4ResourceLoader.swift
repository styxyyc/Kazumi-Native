import AVFoundation
import KazumiCore
import UniformTypeIdentifiers

/// One selected item owns one reader. AVFoundation sees only this private resource identifier.
@MainActor
final class MP4ResourceLoader: NSObject, @preconcurrency AVAssetResourceLoaderDelegate {
    private let url = URL(string: "kazumi-mp4://local.invalid/\(UUID().uuidString).mp4")!
    private let reader: MP4RangeReader
    private let permits: (PlaybackToken) -> Bool
    private var requests: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var waiting: [ObjectIdentifier: CheckedContinuation<Void, Never>] = [:]
    var hasEnoughBuffer: (() -> Bool)?
    var onFailure: ((PlaybackFailure) -> Void)?
    var isActive: Bool { reader.isActive }

    init(reader: MP4RangeReader, permits: @escaping (PlaybackToken) -> Bool) {
        self.reader = reader
        self.permits = permits
    }

    func asset() -> AVURLAsset {
        let asset = AVURLAsset(
            url: url, options: [AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue])
        asset.resourceLoader.setDelegate(self, queue: .main)
        return asset
    }

    func resourceLoader(
        _ loader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest
    ) -> Bool {
        guard request.request.url == url, isActive else { return false }
        let id = ObjectIdentifier(request)
        requests[id] = Task { [weak self] in
            guard let self else { return }
            defer { requests[id] = nil }
            do {
                try await supply(request)
                if !request.isCancelled && !request.isFinished { request.finishLoading() }
            } catch {
                guard !request.isCancelled, !request.isFinished else { return }
                guard !Task.isCancelled, !(error is CancellationError),
                    reader.epoch == CatalogRouting.shared.snapshot.transportEpoch
                else {
                    request.finishLoading(with: CancellationError())
                    return
                }
                let failure = PlaybackFailure(.segment, error: error)
                request.finishLoading(with: failure)
                onFailure?(failure)
            }
        }
        return true
    }

    private func check(_ request: AVAssetResourceLoadingRequest) throws {
        guard !Task.isCancelled, !request.isCancelled, !request.isFinished, isActive
        else { throw CancellationError() }
        guard permits(reader.token) else { throw PlaybackFailure(.segment, .init(.policy, proxy: true)) }
    }

    private func supply(_ request: AVAssetResourceLoadingRequest) async throws {
        try check(request)
        let length = reader.length
        if let info = request.contentInformationRequest {
            info.contentLength = length
            info.contentType = UTType.mpeg4Movie.identifier
            info.isByteRangeAccessSupported = true
        }
        guard let data = request.dataRequest else { return }
        let start = data.requestedOffset
        let firstOffset = data.currentOffset
        var offset = firstOffset
        guard start >= 0, start <= offset, offset <= length else {
            throw PlaybackFailure(.segment, .init(.invalidData))
        }
        var end = length
        if !data.requestsAllDataToEndOfResource {
            guard data.requestedLength >= 0 else { throw PlaybackFailure(.segment, .init(.invalidData)) }
            end = start + min(Int64(data.requestedLength), length - start)
        }
        while offset < end {
            // Start each new range immediately. Keep an open AVFoundation request
            // pending between chunks without occupying a reader slot.
            if offset > firstOffset, hasEnoughBuffer?() == true {
                await withCheckedContinuation { waiting[ObjectIdentifier(request)] = $0 }
                try check(request)
                continue
            }
            let chunk = try await reader.read(offset..<end)
            try check(request)
            guard !chunk.isEmpty, Int64(chunk.count) <= end - offset else {
                throw PlaybackFailure(.segment, .init(.invalidData))
            }
            data.respond(with: chunk)
            offset += Int64(chunk.count)
        }
    }

    func resumeIfNeeded() {
        guard !waiting.isEmpty, !isActive || hasEnoughBuffer?() != true else { return }
        for signal in waiting.values { signal.resume() }
        waiting.removeAll()
    }

    func resourceLoader(_ loader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) {
        // A seek cancels the old range, not the next request on this item.
        let id = ObjectIdentifier(request)
        requests.removeValue(forKey: id)?.cancel()
        waiting.removeValue(forKey: id)?.resume()
    }

    func stop() {
        onFailure = nil
        hasEnoughBuffer = nil
        for task in requests.values { task.cancel() }
        requests.removeAll()
        resumeIfNeeded()
        reader.stop()
    }

    isolated deinit { stop() }
}
