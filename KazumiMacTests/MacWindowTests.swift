import AppKit
import KazumiCore
import SwiftUI
import XCTest

@testable import Kazumi

/// Render only this process's own views and the bundled silent movie. No screen
/// recording permission, real account or public catalog is needed.
@MainActor final class MacWindowTests: XCTestCase {
    private func host<V: View>(_ content: V, size: NSSize) -> NSWindow {
        let controller = NSHostingController(rootView: content.background(Color(nsColor: .windowBackgroundColor)))
        controller.sizingOptions = []
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        window.setContentSize(size)
        window.orderBack(nil)
        return window
    }

    private func capture(_ name: String, _ window: NSWindow, width: Int, height: Int,
                         dark: Bool = false) async throws {
        let expected = NSSize(width: width, height: height)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.setContentSize(expected)
        let content = try XCTUnwrap(window.contentView)
        try await Task.sleep(for: .milliseconds(540))
        window.displayIfNeeded()
        XCTAssertEqual(content.bounds.width, expected.width, accuracy: 1, name)
        XCTAssertEqual(content.bounds.height, expected.height, accuracy: 1, name)
        let image = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: image)
        let data = try XCTUnwrap(image.representation(using: .png, properties: [:]))
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
        attachment.name = name + ".png"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testDesktopBreakpoints() async throws {
        let file = LocalFiles.root.appending(path: UUID().uuidString + ".json")
        let sample = try XCTUnwrap(Bundle.main.url(forResource: "Dusk", withExtension: "mp4"))
        let show = Show.personal(title: "暮色湖畔", count: 12)
        let catalog = Discovery(cache: nil, observePath: false) { _ in throw URLError(.notConnectedToInternet) }
        let app = AppModel(store: file, discovery: catalog)
        let workspace = MacWorkspace(app: app)
        let initial = NSSize(width: 1180, height: 780)
        let window = host(MacLibraryWindow(workspace: workspace).macEnvironment(workspace), size: initial)
        defer { window.close() }
        try await capture("Offline", window, width: 760, height: 520)
        try await app.importFiles([sample], to: show, from: 1)
        let movie = try XCTUnwrap(app.library.entries[show.id]?.files[1])
        app.library.edit(show) { item in
            item.shelf = .watching
            item.favorite = true
            for number in 2...12 { item.files[number] = movie }
            item.record(PlaybackMark(episode: 3, elapsed: 17, duration: 40))
        }
        try await capture("LocalHome", window, width: 1180, height: 780)
        workspace.show(.library)
        try await capture("Library", window, width: 760, height: 520)
        app.openLibrary(.history)
        try await capture("History", window, width: 1180, height: 780, dark: true)
        app.libraryPath.append(.show(show))
        try await capture("DetailWide", window, width: 1600, height: 900)
        try await capture("Detail", window, width: 1180, height: 780, dark: true)
        try await capture("DetailNarrow", window, width: 760, height: 520)
        XCTAssertEqual(app.libraryPath.count, 2)
        workspace.show(.search)
        try await capture("SearchNarrow", window, width: 760, height: 520)
        try await capture("SearchWide", window, width: 1180, height: 780, dark: true)
        workspace.show(.schedule)
        try await capture("ScheduleNarrow", window, width: 760, height: 520)
        try await capture("Schedule", window, width: 1180, height: 780, dark: true)
        let settings = host(MacSettingsWindow().macEnvironment(workspace), size: NSSize(width: 840, height: 610))
        defer { settings.close() }
        try await capture("Settings", settings, width: 840, height: 610)
        try await capture("SettingsNarrow", settings, width: 720, height: 500, dark: true)
    }
}
