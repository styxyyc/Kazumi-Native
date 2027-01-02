import AVFoundation
import KazumiCore

extension PlaybackCapabilities {
    static let apple = PlaybackCapabilities(fragmentedVerified: verifiedRelay) {
        AVURLAsset.isPlayableExtendedMIMEType($0)
    }

    // Split audio/video fMP4 through PlaybackRelay has only been exercised on Mac.
    private static var verifiedRelay: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }
}
