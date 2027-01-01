import AVFoundation

/// A second seek inherits the first start barrier. Late completions are ignored.
@MainActor final class PlayerSeek {
    private var pending: (id: UUID, beforeStart: Bool)?
    var active: Bool { pending != nil }
    var beforeStart: Bool { pending?.beforeStart == true }

    func invalidate() { pending = nil }

    func seek(
        _ player: AVPlayer, to time: Double, beforeStart: Bool,
        completion: @escaping @MainActor @Sendable (Bool, Bool) -> Void
    ) {
        let deferred = beforeStart || self.beforeStart
        let tolerance = deferred ? CMTime.zero : CMTime(seconds: 0.1, preferredTimescale: 600)
        let token = UUID()
        pending = (token, deferred)
        player.seek(
            to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: tolerance,
            toleranceAfter: tolerance
        ) { [weak self] completed in
            DispatchQueue.main.async {
                guard let self, self.pending?.id == token else { return }
                self.invalidate()
                completion(completed, deferred)
            }
        }
    }
}
