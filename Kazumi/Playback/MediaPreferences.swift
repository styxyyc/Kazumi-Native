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
        guard self != .automatic, self != .off else { return nil }
        let available = group.options.filter {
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
        if let current, matches.contains(current) { return group.options.firstIndex(of: current) }
        return matches.first.flatMap { group.options.firstIndex(of: $0) }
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
            Text("打开视频或换集时生效。原声以片源标记为准。没有匹配轨道时由系统选择。开启外挂字幕后会优先显示外挂字幕。")
        }
    }
}
