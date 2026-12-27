#if os(macOS)
import Testing
@testable import KazumiCore

@Suite struct MacInputTests {
    private let player = MacInputContext(playerIsKey: true, editing: false, modal: false, voiceOver: false)
    private let keys: [MacPlayerKey] = [.toggle, .back, .forward, .quieter, .louder, .mute, .fullScreen, .escape]

    @Test func keysFollowMacKeyCodesAndLetterLayout() {
        let cases: [(UInt16, String?, MacPlayerKey?)] = [
            (49, " ", .toggle), (53, nil, .escape), (123, nil, .back), (124, nil, .forward),
            (125, nil, .quieter), (126, nil, .louder), (3, "F", .fullScreen), (46, "m", .mute),
            (36, "\r", nil), (3, "非", nil), (46, nil, nil), (13, "f", .fullScreen),
        ]
        for (code, text, expected) in cases {
            #expect(MacPlayerKey.resolve(code, text: text) == expected)
        }
    }

    @Test func sessionDoesNotCaptureOtherWindowsEditorsSheetsOrVoiceOver() {
        for mask in 0..<16 {
            let context = MacInputContext(
                playerIsKey: mask & 1 == 0, editing: mask & 2 != 0, modal: mask & 4 != 0, voiceOver: mask & 8 != 0)
            #expect(context.allowsShortcuts == (mask == 0))
            for key in keys {
                #expect(context.route(key, modified: false, repeating: false) == (mask == 0 ? .perform(key) : .passThrough))
                #expect(context.route(key, modified: true, repeating: false) == .passThrough)
                if mask != 0 { #expect(context.route(key, modified: false, repeating: true) == .passThrough) }
            }
        }
        #expect(player.route(nil, modified: false, repeating: false) == .passThrough)
    }

    @Test func dismissSheetRestoresShortcutsWithoutAnotherActivation() {
        var context = player
        context.modal = true
        #expect(context.route(.escape, modified: false, repeating: false) == .passThrough)
        context.modal = false
        context.editing = true
        #expect(context.route(.toggle, modified: false, repeating: false) == .passThrough)
        context.editing = false
        #expect(context.route(.toggle, modified: false, repeating: false) == .perform(.toggle))
    }

    @Test func holdingAKeyOnlyRepeatsSeekAndVolume() {
        for key in keys {
            let repeats = [MacPlayerKey.back, .forward, .quieter, .louder].contains(key)
            #expect(player.route(key, modified: false, repeating: true) == (repeats ? .perform(key) : .suppressRepeat))
        }
    }

    @Test func escapeExitsFullScreenBeforeClosingAndNeverTogglesPlayback() {
        for available in [true, false] {
            #expect(MacPlayerKey.escape.action(locked: false, fullScreen: true, transportAvailable: available) == .toggleFullScreen)
            #expect(MacPlayerKey.escape.action(locked: false, fullScreen: false, transportAvailable: available) == .closePlayer)
            #expect(MacPlayerKey.fullScreen.action(locked: false, fullScreen: false, transportAvailable: available) == .toggleFullScreen)
        }
        for key in keys {
            #expect(key.action(locked: true, fullScreen: true, transportAvailable: true) == .revealControls)
            if key != .escape && key != .fullScreen {
                #expect(key.action(locked: false, fullScreen: false, transportAvailable: false) == nil)
                #expect(key.action(locked: false, fullScreen: true, transportAvailable: true) == .playback)
            }
        }
    }
}
#endif
