import AVFoundation
import KazumiCore
import Observation

@MainActor @Observable
final class PlaybackTracks {
    @ObservationIgnored private weak var player: AVPlayer?
    @ObservationIgnored private weak var loadingItem: AVPlayerItem?

    init(preferences: MediaPreferences) { self.preferences = preferences }

    func attach(_ player: AVPlayer) { self.player = player }

    func reset() {
        player = nil
        loadingItem = nil
        groups = [:]
        audioIndex = nil
        subtitleIndex = nil
        suspendedSubtitle = nil
    }

    private var groups: [AVMediaCharacteristic: MediaTrackGroup] = [:]
    var audio: [String] { groups[.audible]?.names ?? [] }
    var subtitles: [String] { groups[.legible]?.names ?? [] }
    var showsAudioTracks: Bool { audio.count > 1 || (!audio.isEmpty && groups[.audible]?.isOffline == true) }
    var hasNoOfflineSubtitles: Bool { groups[.legible]?.isOffline == true && subtitles.isEmpty }
    private(set) var audioIndex: Int?
    private(set) var subtitleIndex: Int?
    private let preferences: MediaPreferences
    var canDisableSubtitles: Bool { groups[.legible]?.allowsOff == true }
    private var suspendedSubtitle: Int?
    var externalCaptions = false {
        didSet {
            guard oldValue != externalCaptions, canDisableSubtitles else { return }
            if externalCaptions {
                suspendEmbeddedText()
            } else if let index = suspendedSubtitle {
                suspendedSubtitle = nil
                select(index, subtitles: true)
            }
        }
    }
    func load(_ item: AVPlayerItem) async {
        guard !Task.isCancelled else { return }
        loadingItem = item
        for kind in [AVMediaCharacteristic.audible, .legible] {
            guard !Task.isCancelled else { return }
            // Missing or unreadable groups leave system track selection in place.
            guard let group = try? await item.asset.loadMediaSelectionGroup(for: kind) else { continue }
            guard loadingItem === item, !Task.isCancelled else { return }
            let tracks = MediaTrackGroup(group, kind: kind, asset: item.asset)
            groups[kind] = tracks
            let isText = kind == .legible
            tracks.apply(isText ? preferences.subtitles : preferences.audio, to: item)
            guard player?.currentItem === item else { continue }
            refreshSelection()
            if isText && externalCaptions { suspendEmbeddedText() }
        }
    }

    func refreshSelection() {
        guard let item = player?.currentItem else { return }
        audioIndex = groups[.audible]?.selectedIndex(in: item)
        if externalCaptions, preferences.subtitles == .off, let group = groups[.legible], group.allowsOff,
           group.selectedIndex(in: item) != nil {
            group.select(nil, in: item)
        }
        subtitleIndex = groups[.legible]?.selectedIndex(in: item)
    }

    func preview(_ asset: AVURLAsset, for item: AVPlayerItem) -> AVPlayerItem? {
        // Mounting with automatic selection could request a rendition absent from the package.
        let preview = AVPlayerItem(asset: asset)
        for group in groups.values {
            let index = group.selectedIndex(in: item)
            guard group.isOffline, index != nil || group.allowsOff else { return nil }
            group.select(index, in: preview)
        }
        return preview
    }

    func suspendEmbeddedText() {
        guard canDisableSubtitles else { return }
        suspendedSubtitle = subtitleIndex
        select(nil, subtitles: true)
    }

    func select(_ index: Int?, subtitles: Bool) {
        let key: AVMediaCharacteristic = subtitles ? .legible : .audible
        guard let item = player?.currentItem, let group = groups[key] else { return }
        group.select(index, in: item)
        refreshSelection()
    }
}
