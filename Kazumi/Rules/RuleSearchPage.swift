import KazumiCore
import SwiftUI

struct RuleSearchPage: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    let rules: [SourceRule]
    let request: PlayRequest?
    let choose: ((Playlist) -> Void)?
    @State private var input: String
    @State private var search = SourceSearch()
    @State private var sourceID: String?
    @State private var verificationRule: SourceRule?
    @State private var editingTitle: SourceSearch.Result?
    @State private var expanded = false
    @FocusState private var typing: Bool

    init(
        rules: [SourceRule], keyword: String = "", request: PlayRequest? = nil, choose: ((Playlist) -> Void)? = nil
    ) {
        self.rules = rules
        self.request = request
        self.choose = choose
        _input = State(initialValue: keyword)
    }

    private var isMultiSourcePlayback: Bool {
        request?.action == .play && search.results.count > 1
    }

    private var hasAdditionalResults: Bool {
        request?.action == .play && search.results.count > rules.count
    }

    private var additionalSources: [SourceRule] {
        guard request?.action == .play, search.results.contains(where: \.completed) else { return [] }
        let used = Set(search.results.map(\.id))
        return app.ruleStore.enabled.filter { !used.contains($0.id) }
    }

    private var submittableKeyword: String? {
        guard let text = input.nonEmpty, !search.running || text != search.query else { return nil }
        return text
    }

    var body: some View {
        // Keep the selected tab while its previous hits are replaced or can be restored.
        let matches = search.results.filter {
            !$0.hits.isEmpty || ($0.id == sourceID && (!$0.completed || search.canRestore($0)))
        }
        let available = additionalSources
        let visible = search.matches.filter { sourceID == nil || sourceID == $0.id }
        List {
            querySection(available)
            resultSections(matches: matches, visible: visible)
        }
        .columnSwipe($sourceID, in: matches.count > 1 ? [nil] + matches.map { Optional($0.id) } : [])
        .onChange(of: matches.map(\.id)) { _, ids in
            if let sourceID, !ids.contains(sourceID) || ids.count < 2 { self.sourceID = nil }
        }
        .onChange(of: search.missing.filter { search.canRestore($0) }.map(\.id)) { old, new in
            if new.contains(where: { !old.contains($0) }) { expanded = true }
        }
        .navigationTitle(request == nil ? "测试规则" : "匹配作品")
        .inlineTitle()
        .scrollDismissesKeyboard(.interactively)
        .onAppear { search.open(input, providers: rules, transport: app.ruleTransport) }
        .onDisappear { search.cancel() }
        .sheet(item: $verificationRule) { rule in
            ProviderVerification(rule: rule) {
                search.retry(only: rule.id, transport: app.ruleTransport)
            }
        }
        .sheet(item: $editingTitle) { item in
            SourceTitleEditor(
                item: item, original: request?.show.differentTitle,
                aliases: request?.show.catalogAliases ?? [], title: item.keyword
            ) { title in
                guard canEdit(item) else { return }
                if item.hits.isEmpty {
                    search.search(title, only: item.id, transport: app.ruleTransport)
                } else {
                    search.reviseTitle(title, for: item, transport: app.ruleTransport)
                }
            }
        }
    }

    private func querySection(_ available: [SourceRule]) -> some View {
        Section {
            HStack {
                TextField("输入搜索词", text: $input)
                    .submitLabel(.search).onSubmit { submit() }.autocorrectionDisabled()
                    .focused($typing).accessibilityIdentifier("providerKeyword")
                    .accessibilityHint("提交时会将片名发送到全部 \(rules.count) 个来源。", isEnabled: rules.count > 1)
                Button(rules.count > 1 ? "搜索全部" : "搜索") { submit() }
                    .disabled(submittableKeyword == nil)
            }
            if !available.isEmpty {
                Menu {
                    ForEach(available) { rule in
                        Button(rule.name + " · " + (rule.base.host() ?? "")) {
                            guard let keyword = input.nonEmpty, additionalSources.contains(rule) else { return }
                            typing = false
                            sourceID = nil
                            search.append(rule, keyword: keyword, transport: app.ruleTransport)
                        }
                    }
                } label: {
                    Label("再查一个来源", systemImage: "plus.magnifyingglass")
                }
                .disabled(input.nonEmpty == nil)
                .accessibilityIdentifier("appendSource")
            }
        } footer: {
            if request == nil { Text("测试会请求所选规则的搜索地址，选中结果后继续测试分集解析。") }
            if !available.isEmpty, let keyword = input.nonEmpty {
                Text("追加时只向所选来源发送“\(keyword)”。")
            }
            if hasAdditionalResults {
                if rules.count == 1, let first = rules.first {
                    Text("上方搜索和回车仍只查“\(first.name)”。")
                } else {
                    Text("上方搜索和回车仍只查原选的 \(rules.count) 个来源。")
                }
            }
        }
    }

    @ViewBuilder private func resultSections(matches: [SourceSearch.Result], visible: [SourceSearch.Result]) -> some View {
        if !search.results.isEmpty {
            if search.running || !search.pending.isEmpty || matches.count > 1
                || (!hasAdditionalResults && search.query != input.trimmed)
            {
                progress(matches)
            }
            if !app.discovery.offline, search.offersProxySettings(for: app.network.route) {
                CatalogProxyRecoveryLink().disabled(search.running)
            }
            ForEach(visible) { group in
                Section {
                    ForEach(group.hits) { hit in
                        NavigationLink {
                            RoadPicker(rule: group.provider, hit: hit, request: request, choose: choose)
                        } label: {
                            Text(hit.title).lineLimit(3)
                        }
                    }
                } header: {
                    resultHeader(group)
                }
            }
            if !search.missing.isEmpty {
                Section {
                    if !search.running && !search.failed.isEmpty && search.results.count > 1 {
                        Button("重试 \(search.failed.count) 个失败的来源", systemImage: "arrow.clockwise") {
                            search.retry(transport: app.ruleTransport)
                        }.accessibilityIdentifier("retrySourceSearch")
                    }
                    if matches.isEmpty && !search.running {
                        failures
                    } else {
                        DisclosureGroup(isExpanded: $expanded) {
                            failures
                        } label: {
                            Text("未匹配的来源 · \(search.missing.count)")
                        }
                    }
                }
            }
        }
    }

    private func canEdit(_ item: SourceSearch.Result) -> Bool {
        request?.action == .play && app.ruleStore.enabled.contains(item.provider)
    }

    @ViewBuilder private func resultHeader(_ item: SourceSearch.Result) -> some View {
        let label = Text(sourceLabel(item))
        if canEdit(item) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    label
                    Spacer()
                    titleActions(item)
                }
                VStack(alignment: .leading) {
                    label
                    adaptiveTitleActions(item)
                }
            }
            .textCase(nil)
        } else {
            label
        }
    }

    @ViewBuilder private func adaptiveTitleActions(_ item: SourceSearch.Result) -> some View {
        #if os(iOS)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 20) { titleActions(item) }
            VStack(alignment: .leading, spacing: 8) { titleActions(item) }
        }
        #else
        titleActions(item)
        #endif
    }

    @ViewBuilder private func titleActionLabel(_ text: LocalizedStringKey) -> some View {
        #if os(iOS)
        Text(text).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        #else
        Text(text)
        #endif
    }

    @ViewBuilder private func titleActions(_ item: SourceSearch.Result) -> some View {
        if item.issue == nil, !item.hits.isEmpty || isMultiSourcePlayback {
            Button {
                guard canEdit(item) else { return }
                typing = false
                editingTitle = item
            } label: {
                titleActionLabel("换片名搜索")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("在\(item.provider.name)换片名搜索")
            .accessibilityIdentifier("changeSourceTitle-\(item.id)")
        }
        if search.canRestore(item) {
            Button {
                guard canEdit(item), search.canRestore(item) else { return }
                search.restore(item)
            } label: {
                titleActionLabel("恢复上次结果")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("恢复\(item.provider.name)上次结果")
            .accessibilityHint("不重新发送搜索词")
            .accessibilityIdentifier("restoreSourceResults-\(item.id)")
        }
    }

    private func sourceLabel(_ item: SourceSearch.Result) -> String {
        if request?.action != .play && item.keyword == search.query { return item.provider.name }
        return "\(item.provider.name) · 搜索“\(item.keyword)”"
    }

    @ViewBuilder private func sourceFilter(_ matches: [SourceSearch.Result]) -> some View {
        let picker = Picker("显示来源", selection: $sourceID) {
            Text("全部").tag(String?.none)
            ForEach(matches) { item in
                Text(item.provider.name).tag(Optional(item.id))
            }
        }
        .accessibilityIdentifier("matchedSourceFilter")
        #if os(iOS)
        ViewThatFits(in: .horizontal) {
            if matches.count <= 3 && !typeSize.isAccessibilitySize {
                picker.pickerStyle(.segmented)
            }
            picker.pickerStyle(.menu)
        }
        #else
        picker.pickerStyle(.menu)
        #endif
    }

    @ViewBuilder private func progress(_ matches: [SourceSearch.Result]) -> some View {
        let count = search.results.count
        let remaining = search.pending
        let pending = remaining.count
        Section {
            if search.running {
                HStack {
                    ProgressView(value: Double(count - pending), total: Double(count))
                    Text("\(count - pending)/\(count)").monospacedDigit().foregroundStyle(.secondary)
                    Button("停止") { search.cancel() }.buttonStyle(.borderless)
                        .accessibilityIdentifier("cancelSourceSearch")
                }.accessibilityElement(children: .contain)
            } else if pending > 0 {
                Button("继续搜索其余 \(pending) 个来源", systemImage: "play.circle") {
                    search.resume(transport: app.ruleTransport)
                }.accessibilityIdentifier("resumeSourceSearch")
            }
            if matches.count > 1 { sourceFilter(matches) }
        } header: {
            if let item = remaining.first, pending == 1, hasAdditionalResults || item.keyword != search.query {
                Text(sourceLabel(item))
            } else if remaining.contains(where: { $0.keyword != search.query }) {
                Text("按各来源的片名搜索")
            } else if search.running || pending > 0 || (!hasAdditionalResults && search.query != input.trimmed) {
                Text("搜索“\(search.query)”")
            }
        }
    }

    @ViewBuilder private var failures: some View {
        ForEach(search.missing) { item in
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(sourceLabel(item))
                    Text(item.issue ?? "未找到匹配条目，请尝试其他片名。")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if canEdit(item) { adaptiveTitleActions(item) }
                }
                if item.issue != nil {
                    Spacer(minLength: 0)
                    if item.failure?.kind == .verify {
                        Button("原站验证") { verificationRule = item.provider }
                            .buttonStyle(.borderless).disabled(search.running)
                    }
                    Button("重试") { search.retry(only: item.id, transport: app.ruleTransport) }
                        .buttonStyle(.borderless).disabled(search.running && !isMultiSourcePlayback)
                        .accessibilityLabel("重试" + item.provider.name)
                        .accessibilityIdentifier("retryProvider-\(item.id)")
                }
            }
        }
    }

    private func submit() {
        guard let text = submittableKeyword else { return }
        typing = false
        expanded = false
        sourceID = nil
        search.search(text, providers: rules, transport: app.ruleTransport)
    }
}
