import Foundation
import Network
import Synchronization

/// Only coarse, in-memory properties. Two networks with the same characteristics
/// can be indistinguishable, so manual refresh can also invalidate a generation.
public struct NetworkPathFingerprint: Equatable, Sendable {
    public enum Status: Sendable { case satisfied, unsatisfied, requiresConnection }
    public enum Interface: Sendable, Hashable { case wifi, cellular, ethernet, loopback, other }

    public let status: Status
    public let interfaces: Set<Interface>
    public let constrained: Bool
    public let expensive: Bool

    public init(
        status: Status, interfaces: Set<Interface>, constrained: Bool = false, expensive: Bool = false
    ) {
        self.status = status
        self.interfaces = interfaces
        self.constrained = constrained
        self.expensive = expensive
    }

    public init(_ path: NWPath) {
        status =
            path.status == .satisfied
            ? .satisfied : (path.status == .unsatisfied ? .unsatisfied : .requiresConnection)
        var active = Set<Interface>()
        if path.usesInterfaceType(.wifi) { active.insert(.wifi) }
        if path.usesInterfaceType(.cellular) { active.insert(.cellular) }
        if path.usesInterfaceType(.wiredEthernet) { active.insert(.ethernet) }
        if path.usesInterfaceType(.loopback) { active.insert(.loopback) }
        if path.usesInterfaceType(.other) { active.insert(.other) }
        interfaces = active
        constrained = path.isConstrained
        expensive = path.isExpensive
    }

    public var metered: Bool { expensive || interfaces.contains(.cellular) }
}

public struct NetworkEpoch: Hashable, Sendable {
    public fileprivate(set) var generation: UInt64 = 0
    public fileprivate(set) var configurationVersion: UInt64 = 0
    fileprivate var sourceVersion: UInt64 = 0

    var transport: Self {
        var result = self
        result.sourceVersion = 0
        return result
    }
}

public struct NetworkSnapshot: Equatable, Sendable {
    public fileprivate(set) var epoch = NetworkEpoch()
    public fileprivate(set) var route: CatalogRoute
    public fileprivate(set) var path: NetworkPathFingerprint?
    public fileprivate(set) var catalogEnabled = true
    fileprivate(set) var sources = SourceSelection()

    /// Provider verification and active media depend on the actual route,
    /// not on which public metadata or rule service the user just selected.
    public var transportEpoch: NetworkEpoch { epoch.transport }

    func isOnlineHandover(from previous: Self) -> Bool {
        previous.path?.status == .satisfied && path?.status == .satisfied && path != previous.path
            && epoch.generation == previous.epoch.generation &+ 1
            && epoch.configurationVersion == previous.epoch.configurationVersion
            && epoch.sourceVersion == previous.epoch.sourceVersion
    }
}

/// Route and epoch are always captured together, including by synchronous HTTP callers.
public final class CatalogRouting: Sendable {
    public static let shared = CatalogRouting()
    private struct State {
        var snapshot: NetworkSnapshot
        var proxyUntil: [String: ContinuousClock.Instant] = [:]
        var observers: [UUID: AsyncStream<Void>.Continuation] = [:]
    }
    private let state: Mutex<State>

    public init(_ selection: CatalogRoute = .system) {
        state = Mutex(State(snapshot: NetworkSnapshot(route: selection)))
    }

    public var snapshot: NetworkSnapshot { state.withLock { $0.snapshot } }
    public var route: CatalogRoute { snapshot.route }

    public func select(_ route: CatalogRoute) {
        update {
            guard $0.route != route else { return }
            $0.route = route
            $0.epoch.configurationVersion &+= 1
            $0.epoch.generation &+= 1
        }
    }

    public func observe(_ path: NetworkPathFingerprint) {
        update {
            guard $0.path != path else { return }
            // A first online sample usually arrives during the first screen load.
            if $0.path != nil || path.status != .satisfied {
                $0.epoch.generation &+= 1
            }
            $0.path = path
        }
    }

    public func setCatalogEnabled(_ enabled: Bool) {
        update {
            guard $0.catalogEnabled != enabled else { return }
            $0.catalogEnabled = enabled
            $0.epoch.sourceVersion &+= 1
        }
    }

    func selectSource<Value: Equatable>(_ key: WritableKeyPath<SourceSelection, Value>, _ value: Value) {
        update {
            guard $0.sources[keyPath: key] != value else { return }
            $0.sources[keyPath: key] = value
            $0.epoch.sourceVersion &+= 1
        }
    }

    // System routing may vary by host (PAC). Remember only positive network
    // evidence for fixed public origins. A route hint never changes transport.
    func observedProxy(for host: String, epoch: NetworkEpoch, now: ContinuousClock.Instant = .now) {
        guard PublicResourcePolicy.proxyOrigins.contains(host)
        else { return }
        state.withLock {
            guard $0.snapshot.epoch == epoch, $0.snapshot.route == .system else { return }
            $0.proxyUntil[host] = now + .seconds(300)
        }
    }

    func prefersOrigin(_ host: String, snapshot: NetworkSnapshot, now: ContinuousClock.Instant = .now) -> Bool {
        if case .proxy = snapshot.route { return true }
        return state.withLock {
            $0.snapshot.epoch == snapshot.epoch && ($0.proxyUntil[host] ?? now) > now
        }
    }

    public func resetHealth() {
        update { $0.epoch.generation &+= 1 }
    }

    /// Read the latest snapshot on each signal. Coalescing never replays a stale route.
    public func changes() -> AsyncStream<Void> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        continuation.onTermination = { [weak self] _ in
            self?.state.withLock { $0.observers[id] = nil }
        }
        state.withLock { $0.observers[id] = continuation }
        continuation.yield()
        return stream
    }

    private func update(_ change: (inout NetworkSnapshot) -> Void) {
        let listeners = state.withLock { value -> [AsyncStream<Void>.Continuation] in
            let previous = value.snapshot
            change(&value.snapshot)
            if previous.transportEpoch != value.snapshot.transportEpoch { value.proxyUntil.removeAll() }
            return previous == value.snapshot ? [] : Array(value.observers.values)
        }
        for listener in listeners { listener.yield() }
    }
}
