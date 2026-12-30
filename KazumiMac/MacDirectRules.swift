import KazumiCore

typealias MacRulePick = BundledRulePick
typealias MacRuleProbe = BundledRuleProbe

extension MacRuleSetup {
    @discardableResult
    func installPicks(_ chosen: [MacRulePick], store: RuleStore) throws -> Int {
        guard !busy, !catalog.busy else { throw MediaError.message("请等待当前安装结束。") }
        let added = try store.installPicks(chosen)
        if added > 0 { dismiss() }
        return added
    }
}
