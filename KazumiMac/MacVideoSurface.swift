import AVKit
import KazumiCore
import SwiftUI

extension MacInputContext {
    @MainActor
    init(playerIsKey: Bool, firstResponder: NSResponder?, modal: Bool, voiceOver: Bool) {
        // Sliders own their keys directly, without a field editor.
        let editing = firstResponder is NSSlider || firstResponder is NSText || firstResponder is NSTextField
            || (firstResponder as? NSControl)?.currentEditor() != nil
        self.init(playerIsKey: playerIsKey, editing: editing, modal: modal, voiceOver: voiceOver)
    }
}

extension NSWindow {
    var macPlayerInput: MacInputContext {
        MacInputContext(
            playerIsKey: isKeyWindow, firstResponder: firstResponder,
            modal: attachedSheet != nil || NSApp.modalWindow != nil,
            voiceOver: NSWorkspace.shared.isVoiceOverEnabled)
    }
}

/// Route keys only while this particular video window is key. A sheet,
/// text editor, VoiceOver or any other app window keeps normal AppKit input.
struct MacVideoSurface: NSViewRepresentable {
    let workspace: MacWorkspace?
    let session: any PlaybackSurfaceTarget
    let player: AVPlayer
    let video: AVPlayerLayer
    let enhanceOnline: Bool
    let algorithm: SDRVideoOverlay.Algorithm
    let sliderFocused: Bool
    let action: (Key) -> Void

    typealias Key = MacPlayerKey

    final class Surface: NSView {
        let layers = MacVideoLayerHost()
        let enhancement = SDRVideoMount()
        weak var workspace: MacWorkspace?
        var action: ((Key) -> Void)?
        private var monitor: Any?

        override func layout() {
            super.layout()
            layers.layout()
        }
        override var acceptsFirstResponder: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeMonitor()
            guard let window else { return }
            workspace?.connectPlayerWindow(window)
            if workspace != nil {
                window.titleVisibility = .hidden
                window.titlebarAppearsTransparent = true
                window.backgroundColor = .black
            }
            // The local monitor does not require claiming first responder.
            // Preserve keyboard focus when the video view is reattached.
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                self.workspace?.connectPlayerWindow(window)
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window, let action = self.action
                else { return event }
                let context = window.macPlayerInput
                guard context.allowsShortcuts else { return event }
                let modified = !event.modifierFlags.intersection([.command, .option, .shift, .control]).isEmpty
                let key = Self.key(event.keyCode, text: event.charactersIgnoringModifiers)
                switch context.route(key, modified: modified, repeating: event.isARepeat) {
                case .passThrough: return event
                case .suppressRepeat: return nil
                case .perform(let key): action(key); return nil
                }
            }
        }

        static func key(_ code: UInt16, text: String?) -> Key? {
            Key.resolve(code, text: text)
        }

        func removeMonitor() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }

    func makeNSView(context: Context) -> Surface {
        let view = Surface()
        view.workspace = workspace
        view.wantsLayer = true
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: Surface, context: Context) {
        if let layer = view.layer, view.layers.display(video, player: player, in: layer, fill: session.fill) {
            session.picture.bind(to: video)
        }
        if enhanceOnline { session.engine.resolution.observeDisplay(of: view.enhancement) }
        view.enhancement.display(
            in: view, video: video, source: enhanceOnline ? .hls : nil, picture: session.picture.controller,
            algorithm: algorithm)
        view.action = sliderFocused || session.showingSheet || session.notice != nil || session.casting
            ? nil : action
    }

    static func dismantleNSView(_ view: Surface, coordinator: ()) {
        view.removeMonitor()
        view.action = nil
        view.enhancement.remove()
        view.layers.detach()
    }
}

struct MacRoutePicker: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.player = player
        picker.setRoutePickerButtonColor(.white, for: .normal)
        return picker
    }
    func updateNSView(_ picker: AVRoutePickerView, context: Context) { picker.player = player }
}
