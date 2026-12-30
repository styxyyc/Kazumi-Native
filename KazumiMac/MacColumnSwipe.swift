import AppKit
import SwiftUI

extension View {
    // Keep the same binding and order as iOS. AppKit owns the swipe feedback.
    func columnSwipe<Value: Equatable>(
        _ selection: Binding<Value>, in values: [Value], feedback _: Bool = true
    ) -> some View {
        overlay {
            if values.count > 1 {
                MacColumnSwipe(selection: selection, values: values)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityHidden(true)
            }
        }
    }
}

private struct MacColumnSwipe<Value: Equatable>: NSViewRepresentable {
    let selection: Binding<Value>
    let values: [Value]
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    func makeNSView(context: Context) -> Area { Area() }

    func updateNSView(_ view: Area, context: Context) {
        view.selection = selection
        view.values = enabled && !voiceOver ? values : []
    }

    static func dismantleNSView(_ view: Area, coordinator: ()) {
        view.selection = nil
    }

    final class Area: NSView {
        var selection: Binding<Value>?
        var values: [Value] = []

        private var acceptsSwipe: Bool {
            guard let window, window.isKeyWindow, window.attachedSheet == nil,
                NSEvent.pressedMouseButtons == 0
            else { return false }
            // Search focuses its field on entry. Leave selections and composition
            // alone, but allow a swipe over the results while the caret is idle.
            if let editor = window.firstResponder as? NSTextView,
                editor.hasMarkedText() || editor.selectedRange().length > 0
            { return false }
            return values.count > 1
        }

        // Only claim a horizontal gesture at its start. AppKit keeps clicks,
        // drags, vertical scrolling, momentum and the navigation edges.
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = window?.currentEvent, event.window === window,
                event.type == .scrollWheel || event.type == .swipe, acceptsSwipe,
                event.modifierFlags.intersection([.control, .option, .command, .shift]).isEmpty,
                super.hitTest(point) != nil
            else { return nil }
            if let editor = window?.firstResponder as? NSText,
                editor.visibleRect.contains(editor.convert(event.locationInWindow, from: nil))
            { return nil }
            let location = convert(event.locationInWindow, from: nil)
            let inset = min(32, bounds.width * 0.1)
            guard bounds.insetBy(dx: inset, dy: 0).contains(location) else { return nil }
            if event.type == .swipe { return event.deltaX == 0 ? nil : self }
            guard event.phase == .began, event.momentumPhase.isEmpty, event.hasPreciseScrollingDeltas,
                NSEvent.isSwipeTrackingFromScrollEventsEnabled,
                abs(event.scrollingDeltaX) > 1.6 * abs(event.scrollingDeltaY)
            else { return nil }
            return self
        }

        override func scrollWheel(with event: NSEvent) {
            guard event.phase == .began, let selection else { return }
            let start = selection.wrappedValue
            // Match the physical swipe direction with either scrolling preference.
            let left = event.isDirectionInvertedFromDevice ? event.scrollingDeltaX < 0 : event.scrollingDeltaX > 0
            event.trackSwipeEvent(
                options: [.lockDirection, .clampGestureAmount], dampenAmountThresholdMin: -1, max: 1
            ) { [weak self] amount, phase, complete, stop in
                if phase == .cancelled { stop.pointee = true; return }
                guard complete, abs(amount) == 1, let self, let current = self.selection,
                    current.wrappedValue == start
                else { return }
                self.move(left ? 1 : -1)
            }
        }

        override func swipe(with event: NSEvent) {
            if event.deltaX != 0 { move(event.deltaX > 0 ? 1 : -1) }
        }

        private func move(_ step: Int) {
            guard acceptsSwipe, let selection, let index = values.firstIndex(of: selection.wrappedValue),
                values.indices.contains(index + step)
            else { return }
            selection.wrappedValue = values[index + step]
        }
    }
}
