import Foundation
import Observation

/// One manual handoff per player presentation, bound to the original network route.
@MainActor @Observable
public final class EmbyRecovery {
    private enum Phase { case initial, offered, requested, consumed, closed }
    private var phase = Phase.initial
    private let routing: CatalogRouting
    private let epoch: NetworkEpoch
    public private(set) var seconds: Double = 0
    public var offered: Bool { phase == .offered }
    public var requested: Bool { phase == .requested || phase == .consumed }
    public var current: Bool { phase != .closed && routing.snapshot.transportEpoch == epoch }

    public init(routing: CatalogRouting = .shared) {
        self.routing = routing
        epoch = routing.snapshot.transportEpoch
    }

    public func check() throws {
        try Task.checkCancellation()
        guard phase != .closed else { throw CancellationError() }
        guard current else { throw EmbyFailure.network }
    }

    public func remember(_ value: Double) {
        guard current, value.isFinite, value >= 0, value < 9e11 else { return }
        seconds = value
    }

    public func offer(for plan: EmbyPlayback) {
        guard phase == .initial, current, plan.canRecover, plan.snapshot.transportEpoch == epoch else { return }
        phase = .offered
    }

    public func request() {
        guard offered else { return }
        phase = .requested
    }

    public func close() { phase = .closed }

    public func switchPlan(client: EmbyClient, previous: EmbyPlayback, item: EmbyItem,
                           audio: Int?, subtitle: Int?, after stop: Task<Void, Never>?) async throws -> EmbyPlayback {
        guard phase == .requested, previous.canRecover, previous.item == item.id,
              previous.snapshot.transportEpoch == epoch else { throw EmbyFailure.incompatible }
        phase = .consumed
        await stop?.value
        try check()
        // Keep the full HLS timeline. The local player applies the saved seek once.
        let plan = try await client.negotiate(previous.account, item: item, source: previous.source,
            audio: previous.direct ? (audio ?? previous.audio) : (previous.audio ?? audio),
            subtitle: previous.subtitle ?? subtitle,
            compatible: true, resumeAt: seconds)
        try check()
        return plan
    }
}

extension EmbySource {
    /// Player option offsets and server stream indices are different namespaces.
    public func embeddedIndex(type: String, selected: Int?, count: Int) -> Int? {
        guard count > 0 else { return nil }
        guard let selected else { return type == "Subtitle" ? -1 : nil }
        let tracks = (MediaStreams ?? []).filter { $0.Type == type && $0.IsExternal != true }
        guard tracks.count == count, tracks.indices.contains(selected) else { return nil }
        return tracks[selected].Index
    }
}
