import AVFoundation
import Foundation
import KazumiCore

extension PlaybackFailure {
    /// Read only the status and resource type. AVFoundation's raw error log
    /// can contain signed addresses and must not leave this function.
    @MainActor static func media(_ item: AVPlayerItem, at stage: PlaybackStage) async -> Self {
        let reports: AVPlayerItemErrorLog?
        #if compiler(>=6.4)
        if #available(iOS 27, macOS 27, *) {
            reports = await item.errorLog
        } else {
            reports = item.errorLog()
        }
        #else
        reports = item.errorLog()
        #endif
        let log = reports?.events.last
        let resource = log?.uri.flatMap { URL(string: $0) }
        let location: PlaybackStage
        if let resource, HLSGrant.hasPlaylistExtension(resource) {
            location = .manifest
        } else if ["m4s", "ts", "aac", "vtt"].contains(resource?.pathExtension.lowercased() ?? "") {
            location = .segment
        } else {
            location = stage
        }

        if let error = item.error {
            let reason = Self(stage, error: error)
            if reason.blocksAutomaticRetry && reason.reason.kind != .cancelled { return reason }
        }
        if let code = log?.errorStatusCode, (400...599).contains(code) {
            return Self(location, error: MediaError.status(code))
        }
        if let error = item.error {
            if let av = error as? AVError, av.code == .decoderNotFound || av.code == .decodeFailed {
                return Self(.decode, NetworkFailure(.decode))
            }
            return Self(location, error: error)
        }
        return Self(location, error: MediaError.unexpectedData)
    }
}
