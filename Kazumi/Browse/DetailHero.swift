import KazumiCore
import SwiftUI

struct DetailHero<Play: View, Shelf: View, Sources: View>: View {
    let show: Show
    let wide: Bool
    let desktop: Bool
    let height: CGFloat
    let primaryButton: Play
    let shelfButton: Shelf
    let sourcesButton: Sources

    var body: some View {
        if desktop && wide {
            desktopHero
        } else {
            stackedHero
        }
    }

    private var desktopHero: some View {
        HStack(alignment: .bottom, spacing: 26) {
            if show.image != nil {
                Poster(show: show, badge: false)
                    .frame(width: 148)
                    .shadow(color: .black.opacity(0.32), radius: 12, y: 6)
            }
            VStack(alignment: .leading, spacing: 22) {
                titles
                HStack(spacing: 12) {
                    primaryButton.frame(maxWidth: 202)
                    shelfButton
                    sourcesButton
                }
                .environment(\.colorScheme, .dark)
            }
            .frame(maxWidth: 540, alignment: .leading)
        }
        .padding(.horizontal, 32)
        .padding(.top, 66)
        .padding(.bottom, 72)
        .frame(maxWidth: .infinity, minHeight: height, alignment: .bottomLeading)
        .background {
            ArtworkBackdrop(show: show, wide: true)
                .overlay {
                    LinearGradient(
                        stops: [
                            .init(color: .black.opacity(0.55), location: 0),
                            .init(color: .black.opacity(0.36), location: 0.40),
                            .init(color: .clear, location: 0.83),
                        ], startPoint: .leading, endPoint: .trailing)
                }
                .overlay {
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.28)], startPoint: .center, endPoint: .bottom)
                }
                .mask {
                    VStack(spacing: 0) {
                        Color.black
                        LinearGradient(
                            colors: [.black, .black.opacity(0.78), .black.opacity(0.22), .clear],
                            startPoint: .top, endPoint: .bottom
                        )
                        .frame(height: 74)
                    }
                }
                .clipped()
                .backgroundExtensionEffect()
        }
    }

    private var titles: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(show.title).font(wide ? .largeTitle.bold() : .title2.bold()).lineLimit(3)
                .minimumScaleFactor(0.8).accessibilityIdentifier("detailTitle")
            if let other = show.differentTitle {
                Text(other).font(.subheadline).lineLimit(2).foregroundStyle(.white.opacity(0.82))
            }
            MetadataLine(show: show, onDark: true)
            if wide, let studio = show.studio {
                Text(studio).font(.subheadline).foregroundStyle(.white.opacity(0.84))
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.52), radius: 7, y: 1)
    }

    private var stackedHero: some View {
        ZStack(alignment: .bottomLeading) {
            ArtworkBackdrop(show: show, wide: wide)
                .overlay(.black.opacity(wide ? 0.20 : 0.05))
                .overlay(alignment: .bottom) {
                    let background = Color.pageBackground
                    LinearGradient(
                        stops: [
                            .init(color: background.opacity(0), location: 0),
                            .init(color: background.opacity(0.08), location: 0.15),
                            .init(color: background.opacity(0.74), location: 0.55),
                            .init(color: background, location: 0.94),
                        ], startPoint: .top, endPoint: .bottom
                    )
                    .frame(height: wide ? 136 : 117)
                }
                .backgroundExtensionEffect(isEnabled: desktop)
            VStack(alignment: .leading, spacing: wide ? 34 : 40) {
                HStack(alignment: .bottom, spacing: wide ? 25 : 15) {
                    if show.image != nil {
                        Poster(show: show, badge: false)
                            .frame(width: wide ? 150 : 87)
                            .shadow(color: .black.opacity(0.34), radius: 14, y: 8)
                    }
                    titles
                }
                HStack(spacing: 12) {
                    primaryButton
                    shelfButton
                    sourcesButton
                }
                .frame(maxWidth: wide ? 530 : .infinity)
                .foregroundStyle(.primary)
            }
            .padding(.horizontal, wide ? 32 : 20).padding(.bottom, wide ? 12 : 5)
            .padding(.top, desktop ? 76 : (wide ? 92 : 200))
        }
        .frame(minHeight: height)
    }
}
