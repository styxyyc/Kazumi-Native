import Foundation
import KazumiCore

@MainActor enum SessionPlatform {
    static func start(_ engine: AppleEngine, onFailure: @escaping () -> Void) {
        #if os(iOS)
        PlaybackAudio.update(true, failed: onFailure)
        #endif
        let settings = UserDefaults.kazumi
        // AVPlayer keeps the screen awake while presenting video. Don't keep
        // the entire application awake after a pause, error or sleep timer.
        #if DEBUG && os(macOS)
        engine.output.preventsDisplaySleep = !LocalFiles.verifyingPlayback
        #else
        engine.output.preventsDisplaySleep = true
        #endif
        #if os(iOS)
        engine.output.continuesInBackground = settings.bool(forKey: "backgroundAudio")
        #endif
        let speed = settings.double(forKey: "defaultSpeed")
        engine.speed = MediaPreferences.speeds.contains(speed) ? Float(speed) : 1
        engine.heightLimit = settings.integer(forKey: "videoHeight")
    }

    static func stop() {
        #if os(iOS)
        PlaybackAudio.update(false)
        #endif
    }
}
