import Foundation
import KazumiCore
import Observation

/// Consent belongs to a verified episode and transport epoch. A retry must
/// never silently turn a controlled range request into a direct request.
@MainActor @Observable final class ProxyMP4Selection {
    private let routing: CatalogRouting
    private var pending: (token: PlaybackToken, epoch: NetworkEpoch)?
    private(set) var required = false

    init(routing: CatalogRouting = .shared) { self.routing = routing }

    func reset() { required = false; dismiss() }
    func dismiss() { pending = nil }
    func confirm() { required = true }
    func isStale(_ epoch: NetworkEpoch) -> Bool { pending.map { $0.epoch != epoch } ?? false }

    func offer(
        _ rule: SourceRule, epoch: NetworkEpoch, token: PlaybackToken, queue: Playlist,
        track: PlayTrack, showingSheet: Bool, permits: (SourceRule) -> Bool
    ) -> Bool {
        let snapshot = routing.snapshot
        guard permits(rule), case .proxy = snapshot.route,
            epoch == snapshot.transportEpoch, snapshot.path?.status != .unsatisfied,
            !queue.manualRuleSelection, !queue.isTest, !queue.request.download, queue.show.id > 0,
            !showingSheet, queue.lookup?.hasNext != true,
            queue.lookup == nil || queue.request.number == track.number,
            queue.hasSingleMatch(for: track, rule: rule)
        else { return false }
        pending = (token, epoch)
        return true
    }

    func confirmable(
        _ track: PlayTrack, accepts: (PlaybackToken) -> Bool, permits: (SourceRule) -> Bool
    ) -> PlaybackToken? {
        guard let pending, accepts(pending.token), pending.epoch == routing.snapshot.transportEpoch,
            let rule = track.rule, permits(rule) else { return nil }
        return pending.token
    }

    func begin(_ rule: SourceRule, queue: Playlist, automatic: Bool, permits: (SourceRule) -> Bool) -> Bool {
        guard queue.manualRuleSelection, queue.lookup == nil, !automatic,
            !queue.isTest, !queue.request.download, queue.binding?.ruleID == rule.id
        else { return false }
        // Keep a retry or a network change from handing this item to a direct player.
        required = true
        return permits(rule)
    }

    func issue(
        text: String?, failure: PlaybackFailure?, queue: Playlist, track: PlayTrack, label: String,
        confirmed: Bool, permits: (SourceRule) -> Bool
    ) -> String? {
        if pending != nil {
            guard confirmed else { return "来源或网络已变更，请重新选择视频源。" }
            return "《\(queue.show.title)》\(label) · \(track.provider)（MP4）"
        }
        guard let text else { return nil }
        guard required, let failure else { return text }
        if let rule = track.rule, !permits(rule) { return "原规则已停用或变更，请点“换源”重新选择。" }
        guard case .proxy = routing.route else {
            return "本集使用的指定代理已关闭或不可用。请恢复代理，或点“换源”重新选择。"
        }
        if (failure.reason.kind == .invalidData || failure.reason.kind == .segment),
            failure.reason.status == nil || failure.reason.status == 200 || failure.reason.status == 416
        {
            return "无法按需读取这条 MP4。来源需支持分段读取，并能确认文件版本一致。请点“换源”选择其他线路。"
        }
        return text
    }
}
