import Foundation
import Synchronization

/// A report is constructed from closed sets and numbers. It never receives a
/// URL, hostname, proxy value, episode title, error text or request headers.
public struct NetworkDiagnostic: Sendable, Equatable {
    public enum Step: Sendable, Hashable {
        case calendar, original, accelerated, index, rule, playback(PlaybackStage)

        public var label: String {
            switch self {
            case .calendar: "资料 · 公开时间表"
            case .original: "封面 · 原图"
            case .accelerated: "封面 · 加速"
            case .index: "规则 · 索引"
            case .rule: "规则 · 文件"
            case .playback(let stage): "播放 · " + stage.rawValue
            }
        }
    }

    public enum Target: String, Sendable, CaseIterable {
        case catalog = "资料 1", catalogMirror = "资料 2 自定义镜像", original = "图片 1", accelerated = "图片 2"
        case github = "规则 1 GitHub Raw", gitCode = "规则 2 GitCode", jsDelivr = "规则 3 jsDelivr"
        case ghProxy = "规则 4 gh-proxy", ghFast = "规则 5 ghfast"
        case custom = "自定义 1", player = "当前视频", relay = "受控回环", local = "本地文件", unknown = "未知"
        case mp4Range = "MP4 分段读取"

        init(_ source: RuleEndpoint?) {
            switch source {
            case .raw: self = .github
            case .gitCode: self = .gitCode
            case .jsDelivr: self = .jsDelivr
            case .ghProxy: self = .ghProxy
            case .ghFast: self = .ghFast
            case nil: self = .custom
            }
        }
    }

    public enum Mode: String, Sendable {
        case system = "跟随系统", proxy = "指定代理", invalid = "配置无效", local = "本机"
        public init(_ route: CatalogRoute) {
            switch route {
            case .system: self = .system
            case .proxy: self = .proxy
            case .invalid: self = .invalid
            }
        }
    }

    public enum Result: Sendable, Equatable {
        case validated, observed, cached, stale, absent, notObserved, skipped, failed(NetworkErrorKind)
        public var label: String {
            switch self {
            case .validated: "实网校验通过"
            case .observed: "已观测"
            case .cached: "缓存命中"
            case .stale: "过期缓存"
            case .absent: "未命中缓存"
            case .notObserved: "未确认"
            case .skipped: "未执行"
            case .failed(let kind): kind.rawValue
            }
        }
    }

    public let step: Step
    public let target: Target
    public let mode: Mode
    public let result: Result
    public let proxyObserved: Bool
    public let status: Int?
    public let elapsedMilliseconds: Int?
    public let networkMilliseconds: Int?
    public let attemptedTargets: [Target]

    public init(
        _ step: Step, target: Target, mode: Mode, result: Result, proxyObserved: Bool = false,
        status: Int? = nil, elapsed: Duration? = nil, networkMilliseconds: Int? = nil,
        attemptedTargets: [Target] = []
    ) {
        self.step = step
        self.target = target
        self.mode = mode
        self.result = result
        self.proxyObserved = proxyObserved
        self.status = status.flatMap { (100...599).contains($0) ? $0 : nil }
        self.elapsedMilliseconds = elapsed.map { Int(min(max($0, .zero), .seconds(86400)) / .milliseconds(1)) }
        self.networkMilliseconds = networkMilliseconds.flatMap { (0...86400000).contains($0) ? $0 : nil }
        self.attemptedTargets = attemptedTargets
    }

    public var detail: String {
        var components = [target.rawValue, mode.rawValue]
        if mode != .local { components.append(proxyObserved ? "观测到代理" : "出口未知") }
        if let status { components.append("HTTP \(status)") }
        if let networkMilliseconds { components.append("实网 \(networkMilliseconds) 毫秒") }
        if let elapsedMilliseconds {
            if case .playback = step {
                components.append("本次打开后 \(elapsedMilliseconds) 毫秒")
            } else {
                components.append("用时 \(elapsedMilliseconds) 毫秒")
            }
        }
        if attemptedTargets.count > 1 {
            components.append("请求顺序 " + attemptedTargets.map(\.rawValue).joined(separator: " → "))
        }
        return components.joined(separator: " · ")
    }

    public var line: String { step.label + " · " + result.label + " · " + detail }
}

public struct NetworkDiagnosticReport: Identifiable, Sendable {
    public static let policyVersion = "1.1"
    public enum Platform: String, Sendable { case iOS, iPadOS, macOS }
    public let id: UUID
    public let text: String

    public init(
        _ rows: [NetworkDiagnostic], platform: Platform, version: String, build: String,
        os: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion, id: UUID = UUID()
    ) {
        self.id = id
        // Bundle metadata can be changed when packaging. Accept only the
        // product's numeric version/build syntax, never an arbitrary string.
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        let release =
            (1...3).contains(parts.count)
                && parts.allSatisfy {
                    (1...5).contains($0.count) && $0.utf8.allSatisfy { (48...57).contains($0) }
                } ? version : "未知"
        let number =
            (1...8).contains(build.count) && build.utf8.allSatisfy { (48...57).contains($0) } ? build : "未知"
        let header = [
            "Kazumi 网络诊断 · " + id.uuidString.prefix(8),
            "\(platform.rawValue) \(os.majorVersion).\(os.minorVersion).\(os.patchVersion) · 版本 \(release)（\(number)） · 策略 \(Self.policyVersion)",
        ]
        text = (header + rows.map(\.line)).joined(separator: "\n")
    }
}

/// Per operation only. Reduce metrics inside the delegate. Do not retain the
/// original transaction, which can include endpoints and network addresses.
final class DiagnosticMetrics: Sendable {
    // A rule download also checks the selected publication. Keep those index
    // requests with their parent operation, even if an earlier hedge finishes late.
    @TaskLocal static var phase: NetworkDiagnostic.Step?

    struct Record: Sendable {
        let target: NetworkDiagnostic.Target
        let step: NetworkDiagnostic.Step
        var status: Int?
        var milliseconds: Int?
        var proxy = false
    }

    final class Attempt: Sendable {
        private let value: Mutex<Record>
        let phase: NetworkDiagnostic.Step

        init(_ target: NetworkDiagnostic.Target, _ step: NetworkDiagnostic.Step) {
            phase = DiagnosticMetrics.phase ?? step
            value = Mutex(Record(target: target, step: step))
        }
        var record: Record { value.withLock { $0 } }
        func status(_ code: Int?) { value.withLock { $0.status = code } }

        func finish(_ metrics: URLSessionTaskMetrics) {
            let network = metrics.transactionMetrics.filter { $0.resourceFetchType == .networkLoad }
            guard !network.isEmpty else { return }
            let elapsed = metrics.taskInterval.duration
            value.withLock {
                $0.proxy = network.allSatisfy(\.isProxyConnection)
                if elapsed.isFinite, (0...86400).contains(elapsed) { $0.milliseconds = Int(elapsed * 1000) }
            }
        }
    }

    private let attempts = Mutex<[Attempt]>([])
    func begin(_ category: RequestCategory?, request: URLRequest) -> Attempt? {
        let target: NetworkDiagnostic.Target
        switch category {
        case .publicCatalog: target = request.url?.host == "api.bgm.tv" ? .catalog : .catalogMirror
        case .artwork: target = request.url?.host == "wsrv.nl" ? .accelerated : .original
        case .ruleIndex, .ruleFile:
            guard let source = RuleEndpoint.allCases.first(where: { $0.host == request.url?.host })
            else { return nil }
            target = .init(source)
        case .customRepository: target = .custom
        default: return nil
        }
        let step: NetworkDiagnostic.Step
        switch category {
        case .publicCatalog: step = .calendar
        case .artwork: step = target == .accelerated ? .accelerated : .original
        case .ruleIndex: step = .index
        case .ruleFile: step = .rule
        case .customRepository: step = request.url?.lastPathComponent == "index.json" ? .index : .rule
        default: return nil
        }
        let attempt = Attempt(target, step)
        attempts.withLock { $0.append(attempt) }
        return attempt
    }

    /// Keep the dispatch order, including failures. Never attribute a losing
    /// request's proxy, status or timing to the winner or to the whole group.
    func take(
        _ step: NetworkDiagnostic.Step, target: NetworkDiagnostic.Target?
    ) -> (
        selected: Record?, order: [NetworkDiagnostic.Target]
    ) {
        attempts.withLock { list in
            defer { list.removeAll() }
            let records = list.filter { $0.phase == step }.map(\.record)
            var order: [NetworkDiagnostic.Target] = []
            for record in records where !order.contains(record.target) {
                order.append(record.target)
            }
            let selected: Record?
            if let target {
                selected = records.last { $0.step == step && $0.target == target }
            } else {
                selected = records.count == 1 && records.first?.step == step ? records.first : nil
            }
            return (selected, order)
        }
    }
}
