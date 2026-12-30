#if os(iOS)
import SwiftUI
import UIKit

extension View {
    func columnSwipe<Value: Equatable>(
        _ selection: Binding<Value>, in values: [Value], feedback: Bool = true
    ) -> some View {
        gesture(ColumnPan(enabled: values.count > 1) { step in
            guard let index = values.firstIndex(of: selection.wrappedValue),
                values.indices.contains(index + step)
            else { return }
            selection.wrappedValue = values[index + step]
        })
        .sensoryFeedback(.selection, trigger: feedback ? selection.wrappedValue : nil)
    }
}

private struct ColumnPan: UIGestureRecognizerRepresentable {
    let enabled: Bool
    let move: (Int) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.isEnabled = enabled
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        pan.isEnabled = enabled
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        guard pan.state == .ended else { return }
        let delta = pan.translation(in: pan.view)
        guard abs(delta.x) >= 50, abs(delta.x) > abs(delta.y) * 1.6 else { return }
        move(delta.x < 0 ? 1 : -1)
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let pan = gesture as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y) * 1.6
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let window = touch.window, touch.type == .direct else { return false }
            let x = touch.location(in: window).x
            guard x > 32, x < window.bounds.width - 32 else { return false }
            // Leave text selection, native controls and nested horizontal shelves alone.
            var current = touch.view
            while let view = current {
                if view is UITextInput || view is UIControl { return false }
                if let scroll = view as? UIScrollView, scroll.isScrollEnabled,
                    scroll.alwaysBounceHorizontal
                        || scroll.contentSize.width > scroll.bounds.width + 1
                { return false }
                if view === gesture.view { break }
                current = view.superview
            }
            return true
        }

        func gestureRecognizer(
            _ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            guard let scroll = other.view as? UIScrollView else { return false }
            return other === scroll.panGestureRecognizer
        }
    }
}
#endif
