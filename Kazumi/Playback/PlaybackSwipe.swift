import Foundation

/// The initial direction owns the entire touch, including vertical movement during a seek.
enum PlaybackSwipe {
    case skip(start: Double, anchor: CGPoint, fine: Bool = false)
    enum Level { case brightness, volume }
    case level(Level, start: CGFloat, value: CGFloat)
    case close
    case ignore

    static func vertical(
        from point: CGPoint, translation: CGSize, in size: CGSize, brightness: CGFloat?, volume: CGFloat
    ) -> Self {
        guard abs(translation.height) > 1.8 * abs(translation.width) else { return .ignore }
        if point.y <= max(72, size.height * 0.18) {
            return translation.height > 0 ? .close : .ignore
        }
        if point.x < size.width / 2 {
            guard let brightness else { return .ignore }
            return .level(.brightness, start: brightness, value: brightness)
        }
        return .level(.volume, start: volume, value: volume)
    }

    static func adjusted(_ start: CGFloat, translation: CGFloat, height: CGFloat) -> CGFloat {
        let span = min(500, max(180, height * 0.65))
        return min(1, max(0, start - translation / span))
    }

    private static let minimumLift: CGFloat = 36

    var hint: String? {
        guard case .skip(_, let anchor, let fine) = self, anchor.y >= Self.minimumLift else { return nil }
        return fine ? "精细定位" : "上移微调"
    }

    mutating func preview(at point: CGPoint, in size: CGSize, duration: Double) -> Double? {
        guard case let .skip(start, anchor, fine) = self else { return nil }
        let span = min(160, max(30, duration / 5))
        let delta = Double((point.x - anchor.x) / max(1, size.width)) * span
        let time = min(max(0, start + (fine ? delta / 10 : delta)), duration)

        // Keep the original vertical reference and leave a gap between entry and exit.
        let lift = max(Self.minimumLift, min(72, size.height * 0.16, anchor.y * 0.65))
        let nextFine = anchor.y >= Self.minimumLift && anchor.y - point.y >= (fine ? lift * 0.6 : lift)
        if nextFine != fine {
            self = .skip(start: time, anchor: CGPoint(x: point.x, y: anchor.y), fine: nextFine)
        }
        return time
    }
}
