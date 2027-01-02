import Foundation
import KazumiCore
import Observation

@MainActor @Observable
final class PlaybackDrag {
    var seeking: Double? {
        didSet { if seeking == nil { allowsStreamPreview = false } }
    }
    var allowsStreamPreview = false
    @ObservationIgnored private var start: Double?
    private(set) var returnPoint: Double?

    func clearReturn() {
        start = nil
        returnPoint = nil
    }

    func begin(_ engine: AppleEngine, reversible: Bool) {
        start = reversible ? engine.position : nil
        allowsStreamPreview = engine.hasNetworkStream
        // A slider can publish its new value before editing starts.
        if seeking == nil { seeking = engine.position }
    }

    func commit(_ time: Double, engine: AppleEngine, reversible: () -> Bool) -> Bool {
        defer { start = nil }
        engine.seek(time)
        seeking = nil
        // Use the synchronously clamped seek, never the preview or a delayed frame.
        guard let start, time.isFinite, abs(engine.position - start) >= 10, reversible() else { return false }
        returnPoint = start
        return true
    }

    func jump(
        _ seconds: Double, engine: AppleEngine, renderer: RendererSession?,
        seek: (Double) -> Void, flash: (String) -> Void
    ) {
        guard seconds.isFinite, seconds != 0, abs(seconds) < 1_000_000 else { return }
        if let renderer, renderer.active { renderer.seek(to: renderer.position + seconds); return }
        guard engine.hasTimeline, renderer?.stage != .loading else { return }
        let start = engine.position
        let duration = engine.duration
        if duration > 0, (seconds < 0 && start == 0) || (seconds > 0 && start >= duration) {
            let edge = seconds < 0 ? "片头" : "片尾"
            flash("已在\(edge) · \(MediaTime.string(min(start, duration)))")
            return
        }

        // The engine records the clamped target synchronously, including during rapid taps.
        seek(start + seconds)
        let target = engine.position
        guard duration > 0, target != start else { return }
        let direction = target > start ? "前进" : "后退"
        let distance = abs(target - start)
        let amount = distance < 1 ? "不足 1" : distance.formatted(.number.precision(.fractionLength(0...1)))
        flash("\(direction) \(amount) 秒 · \(MediaTime.string(target))")
    }
}
