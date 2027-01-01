import Foundation

/// Only stage and typed status cross the diagnostic boundary.
public struct PlaybackFailure: LocalizedError, Sendable, Equatable {
    public let stage: PlaybackStage
    public let reason: NetworkFailure

    public init(_ stage: PlaybackStage, _ reason: NetworkFailure) {
        self.stage = stage
        self.reason = reason
    }

    public init(_ stage: PlaybackStage, error: Error) {
        if let failure = error as? Self { self = failure; return }
        // A malformed result disqualifies this candidate. An explicit
        // network-policy failure, in contrast, stops the automatic path.
        if stage == .page, let value = error as? MediaError, case .badAddress = value {
            self.init(stage, NetworkFailure(.invalidData))
            return
        }
        var cause = error
        var reason = NetworkFailure.classify(cause)
        for _ in 0..<4 where reason.kind == .invalidData && reason.status == nil {
            guard let next = (cause as NSError).userInfo[NSUnderlyingErrorKey] as? Error else { break }
            cause = next
            reason = NetworkFailure.classify(next)
        }
        if stage == .page, (cause as? URLError)?.code == .timedOut {
            reason = NetworkFailure(.pageTimeout)
        } else if reason.kind == .invalidData {
            let kind: NetworkErrorKind
            switch stage {
            case .matching: kind = .noMatch
            case .page, .preparing: kind = .invalidData
            case .manifest: kind = .manifest
            case .segment: kind = .segment
            case .decode, .firstFrame: kind = .decode
            case .audio: kind = .audio
            case .progress: kind = .stall
            }
            reason = NetworkFailure(kind, status: reason.status)
        }
        self.init(stage, reason)
    }

    public var blocksAutomaticRetry: Bool {
        switch reason.kind {
        case .auth, .verify, .tls, .policy, .rateLimit, .cancelled, .offline: true
        default: false
        }
    }

    public var errorDescription: String? {
        if stage == .preparing && reason.kind == .policy && reason.proxy && reason.status == nil {
            return "媒体准备已停止。此来源无法保证全程使用指定代理，请换源或播放本地内容。"
        }
        return "在“" + stage.rawValue + "”阶段遇到问题。" + reason.localizedDescription
    }
}
