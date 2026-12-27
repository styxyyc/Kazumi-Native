#if os(macOS)
import CoreGraphics

/// Receives the measured detail pane, after the system sidebar and divider.
public struct MacBrowserLayout: Equatable, Sendable {
    public let size: CGSize

    public init(_ size: CGSize) {
        self.size = size
    }

    public var wide: Bool { size.width >= 690 }

    public func showcaseHeight(accessibilityHeight: CGFloat?) -> CGFloat {
        accessibilityHeight ?? min(425, max(260, min(size.width * 0.40, size.height * 0.52)))
    }

    public var welcomeHeight: CGFloat { min(372, max(258, size.height * 0.49)) }

    // Keep enough space for both episode rows, including their action buttons.
    public static func wideDetail(width: CGFloat, accessibility: Bool) -> Bool {
        !accessibility && width > 760
    }

    public func detailHeight(wide: Bool) -> CGFloat {
        min(wide ? 410 : 330, max(wide ? 332 : 244, size.height * 0.48))
    }
}

public struct MacPlayerLayout: Equatable, Sendable {
    public let volumeWidth: CGFloat
    public let transportSpacing: CGFloat

    public init(width: CGFloat) {
        volumeWidth = width > 808 ? 88 : 54
        transportSpacing = width > 808 ? 16 : 7
    }
}

/// Destinations in logical content coordinates. A short final page stays at
/// the trailing edge. Its predecessor is a page boundary, not end - stride.
public struct MacShelfPage: Equatable, Sendable {
    public enum Target: Equatable, Sendable {
        case leading, offset(CGFloat), trailing
    }

    public let previous: Target?
    public let next: Target?

    public init(
        contentWidth: CGFloat = 0, viewport: CGFloat = 0, offset: CGFloat = 0,
        itemWidth: CGFloat = 0, spacing: CGFloat = 0
    ) {
        let pitch = itemWidth + spacing
        let end = contentWidth - viewport
        let tolerance: CGFloat = 1
        guard itemWidth > tolerance, spacing >= 0, pitch.isFinite, viewport.isFinite, viewport > 0,
            end.isFinite, end > tolerance, offset.isFinite
        else {
            previous = nil
            next = nil
            return
        }
        // A row of N cards has N - 1 gaps. Rounding this down without the
        // last gap leaves a fully visible card on the next page.
        let stride = max(1, floor((viewport + spacing) / pitch)) * pitch
        let current = min(end, max(0, offset))
        let back = (ceil((current - tolerance) / stride) - 1) * stride
        let forward = (floor((current + tolerance) / stride) + 1) * stride
        previous = current > tolerance ? (back <= tolerance ? .leading : .offset(back)) : nil
        next = current < end - tolerance ? (forward >= end - tolerance ? .trailing : .offset(forward)) : nil
    }
}
#endif
