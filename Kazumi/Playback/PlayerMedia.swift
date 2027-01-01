import AVFoundation

@MainActor enum PlayerMedia {
    static func mediaItem(_ url: URL, userAgent: String?) -> AVPlayerItem {
        let options: [String: Any] = userAgent.map { [AVURLAssetHTTPUserAgentKey: $0] } ?? [:]
        let item = AVPlayerItem(asset: AVURLAsset(url: url, options: options))
        item.audioTimePitchAlgorithm = .timeDomain
        return item
    }

    static func relayItem(_ url: URL) -> AVPlayerItem {
        let restrictions: AVAssetReferenceRestrictions = [
            .forbidCrossSiteReference, .forbidLocalReferenceToRemote, .forbidRemoteReferenceToLocal,
        ]
        let asset = AVURLAsset(url: url, options: [AVURLAssetReferenceRestrictionsKey: restrictions.rawValue])
        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = .timeDomain
        return item
    }

    static func offlineAsset(_ item: AVPlayerItem) async -> AVURLAsset? {
        // Protected or unreadable assets cannot be used for optional previews.
        guard let asset = item.asset as? AVURLAsset, MediaTrackGroup.isOfflinePackage(asset.url),
            asset.assetCache?.isPlayableOffline == true,
            (try? await asset.load(.hasProtectedContent)) == false, !Task.isCancelled else { return nil }
        return asset
    }

    static func isStream(_ item: AVPlayerItem) async -> Bool {
        // A media playlist can have a dynamic video track but no static file tracks.
        guard let asset = item.asset as? AVURLAsset, !asset.url.isFileURL,
            case .loaded(let tracks) = asset.status(of: .tracks), tracks.isEmpty,
            item.tracks.contains(where: { $0.isEnabled && $0.assetTrack?.mediaType == .video }),
            let type = await playbackType(item) else { return false }
        return type == "VOD" || type == "LIVE"
    }

    static func playbackType(_ item: AVPlayerItem) async -> String? {
        let log: AVPlayerItemAccessLog?
        #if compiler(>=6.4)
        if #available(iOS 27, macOS 27, *) {
            log = await item.accessLog
        } else {
            log = item.accessLog()
        }
        #else
        log = item.accessLog()
        #endif
        return log?.events.last?.playbackType
    }
}
