import AVFoundation
import SwiftUI

extension UserDefaults {
    /// Respect an unset default as well as a stored Boolean or a launch
    /// argument ("NO" is a string, and casting it to Bool loses the choice).
    func playbackEnabled(_ key: String) -> Bool {
        object(forKey: key) == nil || bool(forKey: key)
    }
}

/// Raw language tags are BCP 47 identifiers. Special choices apply only to the relevant group.
enum TrackPreference: String, Identifiable, Sendable {
    case automatic
    case original
    case off
    case japanese = "ja"
    case chinese = "zh"
    case simplified = "zh-Hans"
    case traditional = "zh-Hant"
    case english = "en"
    case korean = "ko"

    static let audio: [Self] = [.automatic, .original, .japanese, .chinese, .english, .korean]
    static let subtitles: [Self] = [.automatic, .off, .simplified, .traditional, .japanese, .english, .korean]
    var id: String { rawValue }

    var label: String {
        switch self {
        case .automatic: "跟随系统"
        case .original: "原声"
        case .off: "关闭"
        case .japanese: "日语"
        case .chinese: "中文"
        case .simplified: "简体中文"
        case .traditional: "繁體中文"
        case .english: "英语"
        case .korean: "韩语"
        }
    }

    /// Preserve a matching system choice (e.g. an accessibility track). Don't use a forced-only
    /// rendition as a full subtitle track or a commentary track in place of the main audio.
    func match(in group: AVMediaSelectionGroup, current: AVMediaSelectionOption?) -> Int? {
        match(in: group.options, current: current)
    }

    func match(in options: [AVMediaSelectionOption], current: AVMediaSelectionOption?) -> Int? {
        guard self != .automatic, self != .off else { return nil }
        let available = options.filter {
            $0.isPlayable && !$0.hasMediaCharacteristic(.containsOnlyForcedSubtitles)
                && !$0.hasMediaCharacteristic(.isAuxiliaryContent)
        }
        let matches: [AVMediaSelectionOption]
        if self == .original {
            matches = available.filter { $0.hasMediaCharacteristic(.isOriginalContent) }
        } else {
            matches = AVMediaSelectionGroup.mediaSelectionOptions(
                from: available, filteredAndSortedAccordingToPreferredLanguages: [rawValue]
            )
        }
        if let current, matches.contains(current) { return options.firstIndex(of: current) }
        return matches.first.flatMap { options.firstIndex(of: $0) }
    }
}

/// The HLS manifest may describe more tracks than the system saved. Keep the
/// original option objects in display order so every index uses the same list.
@MainActor
struct MediaTrackGroup {
    private let group: AVMediaSelectionGroup
    private let options: [AVMediaSelectionOption]
    let names: [String]
    let isOffline: Bool
    let allowsOff: Bool

    static func isOfflinePackage(_ url: URL) -> Bool {
        url.isFileURL && url.pathExtension.lowercased() == "movpkg"
    }

    init(_ group: AVMediaSelectionGroup, kind: AVMediaCharacteristic, asset: AVAsset) {
        self.group = group
        allowsOff = kind == .legible && group.allowsEmptySelection
        if let asset = asset as? AVURLAsset, Self.isOfflinePackage(asset.url) {
            isOffline = true
            let cached = asset.assetCache?.mediaSelectionOptions(in: group) ?? []
            options = group.options.filter { $0.isPlayable && cached.contains($0) }
            names = options.map { $0 == group.defaultOption ? $0.displayName + " · 默认" : $0.displayName }
        } else {
            isOffline = false
            options = group.options
            names = options.map(\.displayName)
        }
    }

    func selectedIndex(in item: AVPlayerItem) -> Int? {
        item.currentMediaSelection.selectedMediaOption(in: group).flatMap { options.firstIndex(of: $0) }
    }

    func apply(_ preference: TrackPreference, to item: AVPlayerItem) {
        let current = item.currentMediaSelection.selectedMediaOption(in: group)
        if preference == .off && allowsOff {
            select(nil, in: item)
        } else if let index = preference.match(in: options, current: current) {
            select(index, in: item)
        } else if isOffline {
            // Make the cached choice explicit even when the system already reports it as selected.
            if let current, let index = options.firstIndex(of: current) {
                select(index, in: item)
            } else if current == nil && allowsOff {
                select(nil, in: item)
            } else if let standard = group.defaultOption, let index = options.firstIndex(of: standard) {
                select(index, in: item)
            } else if allowsOff {
                select(nil, in: item)
            } else if let index = options.firstIndex(where: { !$0.hasMediaCharacteristic(.isAuxiliaryContent) }) {
                select(index, in: item)
            }
        }
    }

    func select(_ index: Int?, in item: AVPlayerItem) {
        if let index {
            guard options.indices.contains(index), options[index].isPlayable else { return }
            item.select(options[index], in: group)
        } else if allowsOff {
            item.select(nil, in: group)
        }
    }
}

struct MediaPreferences: Sendable {
    static let speeds = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 2.5, 3]
    let audio: TrackPreference
    let subtitles: TrackPreference

    init(audio: TrackPreference, subtitles: TrackPreference) {
        self.audio = TrackPreference.audio.contains(audio) ? audio : .automatic
        self.subtitles = TrackPreference.subtitles.contains(subtitles) ? subtitles : .automatic
    }

    @MainActor init(defaults: UserDefaults = .kazumi) {
        self.init(
            audio: TrackPreference(rawValue: defaults.string(forKey: "preferredAudio") ?? "") ?? .automatic,
            subtitles: TrackPreference(rawValue: defaults.string(forKey: "preferredSubtitles") ?? "") ?? .automatic
        )
    }

    @MainActor
    func downloadConfiguration(for asset: AVURLAsset, title: String) async -> AVAssetDownloadConfiguration {
        let config = AVAssetDownloadConfiguration(asset: asset, title: title)
        guard audio != .automatic || (subtitles != .automatic && subtitles != .off) else { return config }

        // Start with this asset's system selection. Override only the groups we can match.
        await withTaskCancellationHandler {
            guard !Task.isCancelled, let preferred = try? await asset.load(.preferredMediaSelection),
                let selection = preferred.mutableCopy() as? AVMutableMediaSelection else { return }
            var matched = false
            for (kind, preference) in [(AVMediaCharacteristic.audible, audio), (.legible, subtitles)]
            where preference != .automatic {
                guard !Task.isCancelled else { return }
                guard let group = try? await asset.loadMediaSelectionGroup(for: kind) else { continue }
                if preference == .off {
                    if group.allowsEmptySelection { selection.select(nil, in: group) }
                } else if let index = preference.match(in: group, current: preferred.selectedMediaOption(in: group)) {
                    selection.select(group.options[index], in: group)
                    matched = true
                }
            }
            if matched { config.primaryContentConfiguration.mediaSelections = [selection] }
        } onCancel: {
            asset.cancelLoading()
        }
        return config
    }
}

struct TrackPreferenceSection: View {
    @AppStorage("preferredAudio") private var audio: TrackPreference = .automatic
    @AppStorage("preferredSubtitles") private var subtitles: TrackPreference = .automatic

    var body: some View {
        Section {
            Picker("音轨", selection: $audio) {
                ForEach(TrackPreference.audio) { Text($0.label).tag($0) }
            }
            .accessibilityValue(audio.label)
            .accessibilityIdentifier("preferredAudio")
            Picker("内嵌字幕", selection: $subtitles) {
                ForEach(TrackPreference.subtitles) { Text($0.label).tag($0) }
            }
            .accessibilityValue(subtitles.label)
            .accessibilityIdentifier("preferredSubtitles")
        } header: {
            Text("首选语言")
        } footer: {
            Text("打开视频、换集和新下载 HLS 视频时，优先选择匹配的语言。原声以片源标记为准。没有匹配轨道时由系统选择。开启外挂字幕后优先显示外挂字幕。")
        }
    }
}
