import KazumiCore
import SwiftUI

struct ArtworkNetworkPreferences: DynamicProperty {
    static let permissionKey = "allowPublicImageAcceleration.v1"
    static let noticeKey = "publicSources.disclosed.v3"
    @AppStorage(ArtworkNetworkPreferences.noticeKey) private var shown = false
    @AppStorage("imageMode") var mode = "automatic"
    @AppStorage(ArtworkNetworkPreferences.permissionKey) var permitted = true

    var selection: ArtworkPreference {
        get { permitted ? (ArtworkPreference(rawValue: mode) ?? .original) : .original }
        nonmutating set {
            mode = newValue.rawValue
            permitted = newValue != .original
        }
    }

    var options: ArtworkOptions { ArtworkOptions(mode: mode, permitted: permitted && shown) }
}

extension EnvironmentValues {
    @Entry var artworkRefresh: UInt = 0
}

struct Artwork: View {
    @Environment(\.artworkRefresh) private var refresh
    @State private var retry: UInt = 0
    let url: URL?
    var pixels = 540
    var alignment: Alignment = .center
    var symbol = "film.stack"
    @Environment(AppModel.self) private var app: AppModel?
    private var settings = ArtworkNetworkPreferences()
    private struct LoadID: Equatable {
        let key: String
        let epoch: NetworkEpoch
        let retry: UInt
    }
    @State private var bitmap: CGImage?
    @State private var displayedKey: String?
    @State private var failure: NetworkFailure?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var key: String {
        let accelerated = url.map { settings.options.allowsAcceleration(for: $0) } ?? false
        return "\(settings.mode):\(accelerated):\(pixels)@" + (url?.absoluteString ?? "")
    }

    var body: some View {
        let version = app?.discovery.epoch ?? CatalogRouting.shared.snapshot.epoch
        let requested = key
        let options = settings.options
        GeometryReader { proxy in
            ZStack {
                Color.artworkFill
                if displayedKey == key, let bitmap {
                    Image(decorative: bitmap, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height, alignment: alignment)
                        .clipped()
                        .transition(.opacity)
                } else if url == nil || failure != nil {
                    Image(systemName: symbol)
                        .font(.system(size: min(proxy.size.width, proxy.size.height) * 0.25, weight: .light))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .accessibilityHidden(true)
        .onChange(of: refresh) {
            if failure?.transient == true { retry &+= 1 }
        }
        .task(id: LoadID(key: requested, epoch: version, retry: retry)) {
            guard !Task.isCancelled, displayedKey != requested || bitmap == nil else { return }
            failure = nil
            bitmap = nil
            guard let url else { return }
            do {
                let result = try await ArtworkCache.shared.load(
                    url, maxPixels: pixels, mode: options.mode, permitted: options.permitted, epoch: version)
                try Task.checkCancellation()
                guard requested == key, version == CatalogRouting.shared.snapshot.epoch else { return }
                withAnimation(reduceMotion ? nil : .easeIn(duration: 0.15)) {
                    displayedKey = requested
                    bitmap = result
                }
            } catch {
                if !Task.isCancelled, requested == key, version == CatalogRouting.shared.snapshot.epoch {
                    failure = NetworkFailure.classify(error)
                }
            }
        }
    }
}

struct Poster: View {
    let show: Show
    var badge = true
    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            if show.posterURL == nil, let file = app.library.entries[show.id]?.previewFile {
                EpisodeStill(file: file)
            } else {
                Artwork(url: show.posterURL, alignment: .top)
            }
        }
        .aspectRatio(0.70, contentMode: .fit)
        .overlay(alignment: .topTrailing) {
            if badge, let label = show.scoreLabel {
                Label(label, systemImage: "star.fill")
                    .font(.caption2.bold().monospacedDigit())
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .labelStyle(ScoreStyle())
                    .padding(.horizontal, 7).padding(.vertical, 4)
                    .background(.black.opacity(0.68), in: Capsule())
                    .padding(7)
            }
        }
        .overlay(alignment: .bottom) {
            if let latest = app.library.entries[show.id]?.latest, !latest.completed, latest.fraction > 0 {
                ProgressView(value: latest.fraction)
                    .padding(.horizontal, 9).padding(.vertical, 8)
                    .background(
                        LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
            }
        }
        .clipShape(.rect(cornerRadius: 13, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(
                .primary.opacity(0.07), lineWidth: 0.6)
        }
    }
}

extension LibraryEntry {
    var previewFile: SavedFile? {
        files[nextEpisode] ?? latest.flatMap { files[$0.episode] } ?? files.keys.min().flatMap { files[$0] }
    }
}

struct ScoreStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon.foregroundStyle(.yellow).imageScale(.small)
            configuration.title.foregroundStyle(.white)
        }
    }
}

struct PosterTile: View {
    let show: Show
    var subtitle: String?
    var inShelf = false
    // The same show can appear in several shelves at once. The origin must
    // identify the concrete tile, including when navigating back into a shelf.
    @Namespace private var origin
    var body: some View {
        #if os(macOS)
        let destination = Destination.artwork(show, origin)
        let transition = true
        let titleFont = Font.system(size: 14, weight: .medium)
        let captionFont = Font.system(size: 12)
        let reserveTitle = inShelf || subtitle != nil
        #else
        let destination = inShelf ? Destination.artwork(show, origin) : .show(show)
        let transition = inShelf
        let titleFont = Font.subheadline.weight(.medium)
        let captionFont = Font.caption
        let reserveTitle = inShelf
        #endif
        NavigationLink(value: destination) {
            VStack(alignment: .leading, spacing: 8) {
                if transition {
                    Poster(show: show)
                        .matchedTransitionSource(id: show.id, in: origin) {
                            $0.clipShape(.rect(cornerRadius: 13, style: .continuous))
                        }
                } else {
                    Poster(show: show)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(show.title).font(titleFont).foregroundStyle(.primary)
                        .lineLimit(2, reservesSpace: reserveTitle)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    if let subtitle {
                        Text(subtitle).font(captionFont).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            [show.title, show.scoreLabel.map { "评分 \($0)" }, subtitle].compactMap { $0 }.joined(separator: "，")
        )
        .accessibilityIdentifier("poster-\(show.id)")
        .contextMenu { ShowMenu(show: show) }
        #if os(macOS)
        .modifier(MacPosterPlay(show: show))
        #endif
    }
}

extension Show {
    var posterURL: URL? {
        if thumbnail?.path.contains("/pic/cover/c/") == true { return image ?? thumbnail }
        return thumbnail ?? image
    }
}
