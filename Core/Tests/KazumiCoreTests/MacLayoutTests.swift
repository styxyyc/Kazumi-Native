#if os(macOS)
import Foundation
import Testing
@testable import KazumiCore

@Suite struct MacLayoutTests {
    @Test func prefetchTracksActualColumnsWithoutLoadingInvisibleShelves() {
        for (width, expected) in [(474, 3), (968, 5), (1388, 8), (1600, 10)] {
            let pane = MacBrowserLayout(.init(width: CGFloat(width), height: 720))
            let grid = MacPosterGrid(layout: pane, accessibility: false)
            #expect(grid.columns == expected)
            #expect(MacPosterGrid(layout: pane, accessibility: true).columns <= expected)
            #expect(grid.lookahead(visible: [], count: 48) == nil)
            #expect(grid.lookahead(visible: [-1, 48], count: 48) == nil)
            let top = grid.lookahead(visible: Set(0..<expected), count: 48)
            #expect(top?.covers == expected..<(expected + min(expected * 2, 16)))
            #expect(top?.needsPage == false)
            let last = 48 - 3 * expected - 1
            #expect(grid.lookahead(visible: [last - 1], count: 48)?.needsPage == false)
            #expect(grid.lookahead(visible: [last], count: 48)?.needsPage == true)
            #expect(grid.lookahead(visible: [46, 148], count: 48)?.covers == 47..<48)
            #expect(grid.lookahead(visible: [47], count: 48)?.covers.isEmpty == true)
            #expect(grid.lookahead(visible: [47], count: 96)?.needsPage == false)
        }
    }

    @Test func onlyMeasuredContentDecidesLayout() {
        for (window, sidebar, wide, two) in [
            (760, 286, false, false), (760, 178, false, false), (760, 0, true, false),
            (900, 212, false, false), (900, 178, true, false), (1180, 212, true, true),
            (1600, 286, true, true), (1600, 0, true, true),
        ] {
            let content = CGFloat(window - sidebar)
            let layout = MacBrowserLayout(CGSize(width: content, height: 720))
            #expect(layout.wide == wide)
            #expect(MacBrowserLayout.wideDetail(width: content, accessibility: false) == two)
            #expect(!MacBrowserLayout.wideDetail(width: content, accessibility: true))
        }
        #expect(!MacBrowserLayout(CGSize(width: 689.5, height: 720)).wide)
        #expect(MacBrowserLayout(CGSize(width: 690, height: 720)).wide)
        #expect(MacBrowserLayout.wideDetail(width: 760.5, accessibility: false))
    }

    @Test func heroFitsShortWindowsAndPreservesLargeType() {
        let narrow = MacBrowserLayout(CGSize(width: 474, height: 465))
        #expect(narrow.showcaseHeight(accessibilityHeight: nil) == 260)
        #expect(narrow.showcaseHeight(accessibilityHeight: 555) == 555)
        #expect(narrow.detailHeight(wide: false) == 244)
        #expect(narrow.welcomeHeight == 258)
        let short = MacBrowserLayout(CGSize(width: 1400, height: 550))
        #expect(short.showcaseHeight(accessibilityHeight: nil) == 286)
        #expect(short.detailHeight(wide: true) == 332)
        let large = MacBrowserLayout(CGSize(width: 1600, height: 950))
        #expect(large.showcaseHeight(accessibilityHeight: nil) == 425)
        #expect(large.detailHeight(wide: true) == 410)
        #expect(large.welcomeHeight == 372)
    }

    @Test func playerDeckKeepsTransportClearOfVolumeAndEpisodePicker() {
        for width in [650, 760, 808, 809, 960, 1600] {
            let deck = MacPlayerLayout(width: CGFloat(width))
            #expect(deck.volumeWidth == (width <= 808 ? 54 : 88))
            let available = min(840, CGFloat(width) - 36) - 38
            let center = 5 * 32 + 4 * deck.transportSpacing
            let trailing = 3 * 32 + 3 * 6 + deck.volumeWidth
            #expect((available - center) / 2 >= trailing + 6)
        }
    }

    private func posters(at x: CGFloat, viewport: CGFloat = 912) -> MacShelfPage {
        MacShelfPage(contentWidth: 3387, viewport: viewport, offset: x, itemWidth: 157, spacing: 13)
    }

    @Test func shortTailReturnsToTheSameFirstPoster() {
        // With a 912 pt viewport the last page is only 775 pt away.
        // Subtracting 850 from 2475 used to land 75 pt before the prior page.
        #expect(posters(at: 0).next == .offset(850))
        #expect(posters(at: 850).next == .offset(1700))
        #expect(posters(at: 1700).next == .trailing)
        #expect(posters(at: 2475).previous == .offset(1700))
        #expect(posters(at: 1700).previous == .offset(850))
        #expect(posters(at: 850).previous == .leading)
    }

    @Test func exactFitCountsGapsBetweenCardsAndHandlesTrackpadOverscroll() {
        #expect(posters(at: 0, viewport: 837).next == .offset(850))
        #expect(posters(at: 0, viewport: 836).next == .offset(680))
        #expect(posters(at: -18).previous == nil)
        #expect(posters(at: 3000).next == nil)
        #expect(posters(at: 913).previous == .offset(850))
        #expect(posters(at: 913).next == .offset(1700))
        #expect(posters(at: 849.5).next == .offset(1700))
        #expect(posters(at: 850.5).previous == .leading)
        #expect(posters(at: 2475, viewport: 1700).previous == .leading)
    }

    @Test func noPhantomArrowsDuringResizingOrReload() {
        for width: CGFloat in [0, 200, 911, 912, 912.5, .nan] {
            let page = MacShelfPage(contentWidth: width, viewport: 912, offset: 53, itemWidth: 157, spacing: 13)
            #expect(page.previous == nil && page.next == nil)
        }
        #expect(posters(at: 80, viewport: 0) == MacShelfPage())
        #expect(posters(at: .nan) == MacShelfPage())
    }

    @Test func allShelvesReachLastCardAndRetraceTheirPath() throws {
        for (card, gap) in [(157, 13), (127, 13), (248, 13), (276, 14), (222, 14), (206, 12)] {
            for count in [1, 2, 7, 20, 31] {
                for viewport: CGFloat in [434, 508, 634, 704, 820, 912, 1258, 1544] {
                    let content = CGFloat((card + gap) * count - gap)
                    let end = max(0, content - viewport)
                    func page(_ x: CGFloat) -> MacShelfPage {
                        MacShelfPage(
                            contentWidth: content, viewport: viewport, offset: x,
                            itemWidth: CGFloat(card), spacing: CGFloat(gap))
                    }
                    var offsets: [CGFloat] = [0]
                    var x: CGFloat = 0
                    while let target = page(x).next {
                        let next: CGFloat
                        switch target {
                        case .trailing: next = end
                        case .offset(let value): next = value
                        case .leading: Issue.record("Unexpected leading edge"); return
                        }
                        try #require(next > x && next <= end && offsets.count <= count)
                        #expect(next <= x + viewport + CGFloat(gap))
                        x = next
                        offsets.append(x)
                    }
                    #expect(abs(x - end) <= 1)
                    for prior in offsets.dropLast().reversed() {
                        let expected: MacShelfPage.Target = prior == 0 ? .leading : .offset(prior)
                        #expect(page(x).previous == expected)
                        x = prior
                    }
                    #expect(page(x).previous == nil)
                }
            }
        }
    }
}
#endif
