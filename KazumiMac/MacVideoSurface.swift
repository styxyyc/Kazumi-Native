import AVKit
import SwiftUI

/// Route keys only while this particular video window is key. A sheet,
/// text editor, VoiceOver or any other app window keeps normal AppKit input.
struct MacVideoSurface: NSViewRepresentable {
    let workspace: MacWorkspace
    let session: PlaybackSession
    let action: (Key) -> Void

    enum Key { case toggle, back, forward, quieter, louder, mute, fullScreen, escape }

    final class Surface: NSView {
        let video = AVPlayerLayer()
        weak var workspace: MacWorkspace?
        var action: ((Key) -> Void)?
        private var monitor: Any?

        override func makeBackingLayer() -> CALayer { video }
        override var acceptsFirstResponder: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeMonitor()
            guard let window else { return }
            workspace?.connectPlayerWindow(window)
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.backgroundColor = .black
            window.makeFirstResponder(self)
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                self.workspace?.connectPlayerWindow(window)
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, window.isKeyWindow, event.window === window,
                    window.attachedSheet == nil, !(window.firstResponder is NSTextView),
                    event.modifierFlags.intersection([.command, .option, .shift, .control]).isEmpty,
                    !NSWorkspace.shared.isVoiceOverEnabled, let action = self.action,
                    let key = Self.key(event.keyCode, text: event.charactersIgnoringModifiers)
                else { return event }
                if !event.isARepeat || [.back, .forward, .quieter, .louder].contains(key) {
                    action(key)
                }
                return nil
            }
        }

        static func key(_ code: UInt16, text: String?) -> Key? {
            switch code {
            case 49: .toggle
            case 53: .escape
            case 123: .back
            case 124: .forward
            case 125: .quieter
            case 126: .louder
            default:
                switch text?.lowercased() {
                case "m": .mute
                case "f": .fullScreen
                default: nil
                }
            }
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
        view.video.player = session.engine.player
        session.picture.bind(to: view.video)
        return view
    }

    func updateNSView(_ view: Surface, context: Context) {
        view.video.videoGravity = session.fill ? .resizeAspectFill : .resizeAspect
        view.action = session.showingSheet || session.notice != nil || session.renderer.active ? nil : action
    }

    static func dismantleNSView(_ view: Surface, coordinator: ()) {
        view.removeMonitor()
        view.action = nil
        view.video.player = nil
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
