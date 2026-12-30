import AVFoundation
import KazumiCore
import SwiftUI

struct SourceLookupProgress: View {
    @Environment(AppModel.self) private var app
    let lookup: PlaybackLookup
    @State private var visible = false

    var body: some View {
        Color.black.opacity(visible ? 0.25 : 0)
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .overlay {
                if visible {
                    VStack(spacing: 14) {
                        ProgressView("正在连接视频源")
                        Text(lookup.status).font(.subheadline).foregroundStyle(.secondary)
                            .lineLimit(2).multilineTextAlignment(.center)
                        HStack(spacing: 16) {
                            Button("取消", role: .cancel) { app.cancelLookup() }
                                .accessibilityIdentifier("cancelLookup")
                            Button("手动选源") { app.chooseSourceInstead() }
                                .accessibilityIdentifier("chooseSourceInstead")
                        }
                        .buttonStyle(.glass)
                    }
                    .padding(26).frame(maxWidth: 340)
                    .glassEffect(.regular, in: .rect(cornerRadius: 30))
                    .padding()
                    .accessibilityElement(children: .contain)
                    .accessibilityAddTraits(.isModal)
                }
            }
            .task(id: ObjectIdentifier(lookup)) {
                // A fast lookup goes straight to the player without flashing a dialog.
                visible = false
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                if !Task.isCancelled { visible = true }
            }
    }
}

/// Reuse only evidence from the current episode. Opening the picker must
/// never trigger another matching or media request.
private struct PlaybackSources: View {
    let session: PlaybackSession
    let choose: (Playlist) -> Void

    var body: some View {
        Section("当前来源") {
            let size = session.engine.surface.isReadyForDisplay ? resolution(session.engine.player) : nil
            Label(label(session.track, size), systemImage: "play.rectangle")
            if let failure = session.failure {
                Text(failure.localizedDescription).font(.footnote).foregroundStyle(.secondary)
                Button("重试当前来源") {
                    choose(
                        Playlist(
                            request: session.request, tracks: session.queue.tracks, initial: session.index,
                            binding: session.queue.binding, roads: session.queue.roads))
                }
            }
        }
        #if os(iOS)
        if let candidate = recent {
            Section {
                Button {
                    guard let current = recent, current.queue.id == candidate.queue.id else {
                        session.notice = "试播结果已过期，请重新选择来源。"
                        return
                    }
                    var manual = current.queue
                    manual.lookup = nil
                    choose(manual)
                } label: {
                    let track = candidate.queue.tracks[candidate.queue.initial]
                    Label(label(track, resolution(candidate.preview.player)), systemImage: "rectangle.stack")
                }
                .accessibilityIdentifier("selectPreviewedSource")
            } header: {
                Text("本集最近试播")
            } footer: {
                Text("已静音解码出画面，声音需在播放时确认。")
            }
        }
        #endif
    }

    #if os(iOS)
    private var recent: SourceSelection.Candidate? {
        guard session.canAutoSelect, session.mayPrepareStandby, let candidate = session.standby.recent,
            candidate.queue.show.id == session.show.id
        else { return nil }
        let track = candidate.queue.tracks[candidate.queue.initial]
        guard track.number == session.track.number, let rule = track.rule, session.permitsRule(rule)
        else { return nil }
        return candidate
    }
    #endif

    private func label(_ track: PlayTrack, _ size: String?) -> String {
        track.provider + (size.map { " · " + $0 } ?? "")
    }

    private func resolution(_ player: AVPlayer) -> String? {
        guard let size = player.currentItem?.presentationSize,
            (1...65536).contains(size.width), (1...65536).contains(size.height)
        else { return nil }
        return "\(Int(size.width.rounded())) × \(Int(size.height.rounded()))"
    }
}

struct SourceSetupPlayback: View {
    let request: PlayRequest
    var inCatalog = false
    @Environment(AppModel.self) private var app

    var body: some View {
        if app.ruleStore.automaticMatching, !app.ruleStore.enabled.isEmpty,
            app.sheet?.id == request.id.uuidString, request.show.id > 0, request.action == .play
        {
            if inCatalog {
                VStack(spacing: 8) {
                    Text("点按后会向参与匹配的站点发送片名《\(request.show.title)》。")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        .lineLimit(2)
                    playButton.buttonStyle(.borderedProminent).controlSize(.large)
                }
                .padding(.horizontal).padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(.bar)
            } else {
                playButton
            }
        }
    }

    private var playButton: some View {
        Button("自动匹配并播放" + request.episodeLabel(request.number), systemImage: "play.fill") {
            app.playAfterSetup(request)
        }
        .accessibilityIdentifier(inCatalog ? "catalogPlayAfterSetup" : "playAfterSourceSetup")
    }
}

struct SourcePicker: View {
    let request: PlayRequest
    var playback: PlaybackSession? = nil
    let choose: (Playlist) -> Void
    @Environment(AppModel.self) private var app
    @State private var alias = ""
    @State private var initialized = false
    @State private var neededSetup = false
    @State private var catalog = false
    #if os(iOS)
    @State private var bundled = false
    #endif
    private var ruleList: [SourceRule] {
        var available = app.ruleStore.enabled
        if let id = app.library.entries[request.show.id]?.binding?.ruleID,
            let index = available.firstIndex(where: { $0.id == id }), index > 0
        {
            let preferred = available.remove(at: index)
            available.insert(preferred, at: 0)
        }
        return available
    }
    private var keyword: String { alias.nonEmpty ?? request.show.title }
    private var setupRequest: PlayRequest? {
        neededSetup && keyword == request.show.title ? request : nil
    }

    private func suggestionRows(
        _ items: [PlaybackLookup.Suggestion], among suggestions: [PlaybackLookup.Suggestion]
    ) -> some View {
        ForEach(items) { item in
            let source = suggestions.filter { $0.rule.id == item.rule.id }
            let number = source.prefix { $0.id != item.id }.count + 1
            let label = source.count > 1 ? "\(item.rule.name) · 候选 \(number)" : item.rule.name
            NavigationLink {
                RoadPicker(rule: item.rule, hit: item.hit, request: request, choose: choose)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.hit.title).lineLimit(2)
                    Text(label).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .accessibilityLabel("\(item.hit.title)，\(label)，\(item.exactTitle ? "片名或原名相同" : "其他搜索结果")")
            .accessibilityIdentifier("confirmSource-\(item.rule.id)")
        }
    }

    var body: some View {
        let available = ruleList
        List {
            Section {
                HStack(spacing: 14) {
                    if request.show.image != nil {
                        Poster(show: request.show, badge: false).frame(width: 56)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(request.show.title).font(.headline).lineLimit(2)
                            .accessibilityIdentifier("sourceShowTitle")
                        Text(request.episodeLabel(request.number) + "  " + request.title(request.number))
                            .foregroundStyle(.secondary).font(.subheadline).lineLimit(2)
                    }
                }
                if let description = request.explanation {
                    Label(description, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(
                        .secondary)
                }
                if let setupRequest { SourceSetupPlayback(request: setupRequest) }
            }
            if let playback {
                PlaybackSources(session: playback, choose: choose)
            }
            if keyword == request.show.title {
                let suggestions = request.suggestions.filter { available.contains($0.rule) }
                let exact = suggestions.filter(\.exactTitle)
                if !exact.isEmpty {
                    Section {
                        suggestionRows(exact, among: suggestions)
                    } header: {
                        Text("请确认匹配的作品 · 片名或原名相同")
                    } footer: {
                        Text("请核对季度和分集。")
                    }
                }
                let others = suggestions.filter { !$0.exactTitle }
                if !others.isEmpty {
                    Section(exact.isEmpty ? "请确认匹配的作品" : "其他搜索结果") {
                        suggestionRows(others, among: suggestions)
                    }
                }
            }
            if let entry = app.library.entries[request.show.id] {
                let file = entry.files[request.number].flatMap(LocalFiles.location)
                if (file != nil && !request.download) || entry.links[request.number] != nil {
                    Section("已关联") {
                        if file != nil && !request.download {
                            Button("播放本地视频", systemImage: "film") {
                                if let queue = Playlist.local(entry, request: request, selected: .file) {
                                    choose(queue)
                                }
                            }
                        }
                        if let url = entry.links[request.number] {
                            Button(
                                (request.download ? "从网址下载 · " : "播放网址 · ") + (url.host() ?? ""),
                                systemImage: "link"
                            ) {
                                if let queue = Playlist.local(entry, request: request, selected: .link) {
                                    choose(queue)
                                }
                            }
                        }
                    }
                }
            }
            if !available.isEmpty {
                Section {
                    HStack(spacing: 8) {
                        TextField(request.show.title, text: $alias)
                            .autocorrectionDisabled()
                            .preserveCase()
                            .accessibilityLabel("用于匹配的片名")
                        if keyword != request.show.title {
                            Button {
                                alias = request.show.title
                            } label: {
                                Image(systemName: "arrow.uturn.backward")
                                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless).accessibilityLabel("恢复默认片名")
                        }
                    }
                    if let other = request.show.differentTitle, other != keyword {
                        Button("使用原名 · " + other) { alias = other }.font(.subheadline)
                    }
                    if available.count > 1 {
                        NavigationLink {
                            RuleSearchPage(rules: available, keyword: keyword, request: request, choose: choose)
                        } label: {
                            Label("搜索全部 \(available.count) 个来源", systemImage: "rectangle.stack.badge.play")
                        }
                        .accessibilityIdentifier("searchAllSources")
                    }
                } header: {
                    Text("匹配片名")
                } footer: {
                    Text("搜索时会将上面的片名发送到你选择的网站。也可以单独选择一个来源。")
                }
            }
            #if os(macOS)
            if available.isEmpty || app.ruleSetup.busy || (neededSetup && app.ruleSetup.message != nil) {
                Section {
                    MacInstallRulesButton(compact: !available.isEmpty)
                } footer: {
                    Text("从当前仓库添加缺少的规则。可用项将启用，匹配时会向对应站点发送番名。")
                }
            }
            #endif
            if available.isEmpty {
                Section {
                    #if os(macOS)
                    Button("逐条安装规则", systemImage: "checklist") { catalog = true }
                        .accessibilityIdentifier("browseSourceCatalog")
                    #else
                    Button("从规则仓库添加", systemImage: "shippingbox") { catalog = true }
                        .accessibilityIdentifier("browseSourceCatalog")
                    Button { bundled = true } label: { BundledRulesLabel() }
                        .accessibilityIdentifier("browseBundledRules")
                    #endif
                    NavigationLink {
                        RuleManager()
                    } label: {
                        Label(
                            app.ruleStore.rules.isEmpty ? "导入或创建规则" : "管理已停用的规则", systemImage: "slider.horizontal.3"
                        )
                    }.accessibilityIdentifier("manageSources")
                } header: {
                    Text("添加视频源")
                } footer: {
                    Text("Bangumi 提供番剧资料。请选择你有权使用的视频源，或打开自己的视频。")
                }
            }
            Section {
                NavigationLink {
                    OpenMediaView(request: request, choose: choose)
                } label: {
                    Label(
                        request.download ? "输入下载网址" : "选取文件或输入网址", systemImage: request.download ? "link" : "folder"
                    )
                }.accessibilityIdentifier("linkOwnMedia")
            }
            if !available.isEmpty {
                Section("已启用的视频源") {
                    #if os(macOS)
                    Button("逐条安装规则", systemImage: "checklist") { catalog = true }
                        .accessibilityIdentifier("browseSourceCatalog")
                    #endif
                    ForEach(available) { rule in
                        NavigationLink {
                            RuleSearchPage(rules: [rule], keyword: keyword, request: request, choose: choose)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(rule.name)
                                    Text(rule.base.host() ?? "").font(.footnote).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if app.library.entries[request.show.id]?.binding?.ruleID == rule.id {
                                    Text("上次使用").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
        }
        .onAppear {
            if !initialized {
                neededSetup = available.isEmpty
                alias = request.show.title
                initialized = true
            }
        }
        .navigationDestination(isPresented: $catalog) {
            #if os(macOS)
            MacRuleBrowser(returnToSource: true)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if let setupRequest, !app.ruleSetup.busy, !app.ruleSetup.catalog.busy {
                        SourceSetupPlayback(request: setupRequest, inCatalog: true)
                    }
                }
            #else
            RuleCatalogPage(returnToSource: true, setupRequest: setupRequest)
            #endif
        }
        #if os(iOS)
        .navigationDestination(isPresented: $bundled) {
            RuleCatalogPage(returnToSource: true, setupRequest: setupRequest, showingPicks: true)
        }
        #endif
        .toolbar {
            if !available.isEmpty {
                ToolbarItem(placement: .appAction) {
                    NavigationLink {
                        RuleManager()
                    } label: {
                        Label("管理视频源", systemImage: "slider.horizontal.3")
                    }.accessibilityIdentifier("manageSources")
                }
            }
        }
        .navigationTitle(request.download ? "选择下载来源" : "选择视频源")
        .inlineTitle()
    }
}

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

private struct SourceTitleEditor: View {
    let item: SourceSearch.Result
    let original: String?
    let aliases: [String]
    @State var title: String
    let search: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    private var canSubmit: Bool { !title.trimmed.isEmpty && title.trimmed != item.keyword }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("片名", text: $title)
                        .preserveCase().autocorrectionDisabled()
                        .submitLabel(.search).onSubmit { submit() }
                        .accessibilityIdentifier("sourceTitleField")
                    if let original, original != title.trimmed {
                        Button("使用原名 · " + original) { title = original }
                            .accessibilityIdentifier("useOriginalSourceTitle")
                    }
                    if !aliases.isEmpty {
                        Menu("选择别名") {
                            ForEach(aliases, id: \.self) { alias in
                                Button(alias) { title = alias }
                            }
                        }
                        .accessibilityHint("选中后只填入片名，确认搜索后才发送")
                        .accessibilityIdentifier("chooseSourceAlias")
                    }
                } header: {
                    Text("仅搜索“\(item.provider.name)”")
                } footer: {
                    Text("片名只会发送到这个来源，其他来源的搜索结果会保留。")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("换片名搜索").inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.accessibilityIdentifier("cancelSourceTitle")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("搜索", action: submit).disabled(!canSubmit)
                        .accessibilityIdentifier("submitSourceTitle")
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 240)
        #else
        .presentationDetents([.medium, .large])
        #endif
    }

    private func submit() {
        guard canSubmit else { return }
        dismiss()
        search(title.trimmed)
    }
}

private struct RoadPicker: View {
    @Environment(AppModel.self) private var app
    let rule: SourceRule
    let hit: RuleHit
    let request: PlayRequest?
    let choose: ((Playlist) -> Void)?
    @State private var roads: [SourceRoad] = []
    @State private var selection = 0
    @State private var query = ""
    @State private var issue: String?
    @State private var failure: (message: String, reason: NetworkFailure)?
    @State private var verifying = false

    var body: some View {
        Group {
            if let failure {
                VStack {
                    LoadProblem(message: failure.message) { self.failure = nil }
                    if failure.reason.kind == .verify {
                        Button("原站验证") { verifying = true }.padding()
                    } else if request?.action == .play, !app.discovery.offline,
                        failure.reason.offersProxySettings(for: app.network.route)
                    {
                        CatalogProxyRecoveryLink().padding()
                    }
                }
            } else if roads.isEmpty {
                // Returning from settings keeps the failure visible until an explicit retry.
                ProgressView("正在读取线路").task { await loadRoads() }
            } else if roads.indices.contains(selection) {
                let roadIndex = selection
                let road = roads[roadIndex]
                let matches = road.matchingEpisodeIndices(for: query)
                let suggested = matches == nil ? request.flatMap { suggestion(for: $0, on: roadIndex) } : nil
                List {
                    Section {
                        Picker("播放线路", selection: $selection) {
                            ForEach(roads.indices, id: \.self) { i in
                                Text(roads[i].name + " · \(roads[i].episodes.count) 项").tag(i)
                            }
                        }.accessibilityIdentifier("sourceRoad")
                        if let request {
                            if let suggested {
                                let index = suggested.index
                                if let label = road.episodes[index].number, label != request.number {
                                    Text("来源第 \(label) 集对应本季第 \(request.number) 集。")
                                        .font(.subheadline)
                                }
                                Button(
                                    request.action == .chooseDownloads
                                        ? "选择下载集数"
                                        : (request.download ? "下载" : "播放") + request.episodeLabel(request.number),
                                    systemImage: request.download ? "arrow.down.circle" : "play.fill"
                                ) { play(index, request, on: roadIndex, saved: suggested.saved) }
                                .accessibilityIdentifier("playMatchedEpisode")
                                if request.action != .chooseDownloads, road.episodes.count > 1 {
                                    NavigationLink {
                                        if let queue = try? matched(index, request, saved: suggested.saved) {
                                            DownloadSelection(queue: queue)
                                        } else {
                                            ContentUnavailableView(
                                                "无法确认集号", systemImage: "exclamationmark.triangle",
                                                description: Text("请返回选择其他线路，或手动确认本集。"))
                                        }
                                    } label: {
                                        Label("选集下载", systemImage: "arrow.down.circle")
                                    }
                                    .accessibilityIdentifier("downloadFromSource")
                                }
                            } else if matches == nil {
                                alternateRoad(for: request)
                            }
                            if request.download || matches == nil {
                                Text(
                                    request.download
                                        ? "请核对分集。仅下载你有权保存的视频，下载进度在媒体库中查看。"
                                        : "选择的条目会关联到《\(request.show.title)》\(request.episodeLabel(request.number))。可辨认的后续集数自动对应，重复集号和特别篇需单独确认。"
                                )
                                .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Section("来源条目 · \(matches?.count ?? road.episodes.count) 项") {
                        if let matches {
                            if matches.isEmpty {
                                Text("当前线路没有匹配的条目。请换个集号、名称或线路。")
                                Button("清除查找") { query = "" }
                            }
                            ForEach(matches, id: \.self) { index in
                                row(road.episodes[index], at: index, on: roadIndex, suggested: false)
                            }
                        } else {
                            ForEach(road.episodes.indices, id: \.self) { index in
                                row(
                                    road.episodes[index], at: index, on: roadIndex,
                                    suggested: suggested?.index == index)
                            }
                        }
                    }
                    .id(roadIndex)
                }
                .searchable(text: $query, prompt: "按集号或名称查找来源条目")
                .autocorrectionDisabled()
                .safeAreaInset(edge: .top, spacing: 0) {
                    if matches != nil, let request {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("选中条目将关联\(associationLabel(for: request))").font(.subheadline.weight(.medium))
                            Text(verbatim: request.show.title).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal).padding(.vertical, 8).background(.bar)
                    }
                }
            }
        }
        .navigationTitle(hit.title)
        .inlineTitle()
        .sheet(isPresented: $verifying) {
            ProviderVerification(rule: rule) { failure = nil }
        }
        .statusMessage($issue)
    }

    private func associationLabel(for request: PlayRequest) -> String {
        if query.nonEmpty != nil, let episode = request.episode(request.number), episode.seasonPosition != nil {
            return episode.labelWithSeason
        }
        return "本季第 \(request.number) 集"
    }

    private func loadRoads() async {
        do {
            let results = try await rule.roads(source: hit.source, using: app.ruleTransport)
            guard !Task.isCancelled else { return }
            roads = results
        } catch {
            guard !Task.isCancelled else { return }
            let reason = NetworkFailure.classify(error)
            let message = request?.action == .play && reason.status == 407
                ? reason.localizedDescription : readableError(error)
            failure = (message, reason)
        }
    }

    @ViewBuilder private func row(
        _ episode: SourceEpisode, at index: Int, on road: Int, suggested: Bool
    ) -> some View {
        if let request {
            Button {
                play(index, request, on: road)
            } label: {
                HStack {
                    Text(episode.selectionTitle).foregroundStyle(.primary)
                    Spacer()
                    Text("原列表第 \(index + 1) 项").font(.caption).foregroundStyle(Color.primary)
                    if suggested {
                        Image(systemName: request.download ? "arrow.down.circle.fill" : "play.circle.fill")
                            .font(.title2)
                    }
                }.contentShape(Rectangle())
            }
            .accessibilityIdentifier("sourceEpisode-\(index)")
            .accessibilityHint("关联到《\(request.show.title)》\(associationLabel(for: request))")
        } else {
            LabeledContent(episode.selectionTitle, value: episode.url.host() ?? "未识别地址")
        }
    }

    private func candidate(on road: Int) -> RuleBinding {
        RuleBinding(ruleID: rule.id, source: hit.source, title: hit.title, road: road)
    }

    private func suggestion(for request: PlayRequest, on road: Int) -> (index: Int, saved: RuleBinding?)? {
        SourceLineup.suggestion(
            for: request.number, catalog: request.show.id > 0 ? request.episodes : [],
            roads: roads, candidate: candidate(on: road), saved: app.library.entries[request.show.id]?.binding)
    }

    @ViewBuilder private func alternateRoad(for request: PlayRequest) -> some View {
        let target = request.episodeLabel(request.number)
        if roads.count > 1, let other = roads.indices.first(where: {
            $0 != selection && suggestion(for: request, on: $0) != nil
        }) {
            Button {
                selection = other
            } label: {
                Label("切换到「\(roads[other].name)」核对\(target)", systemImage: "arrow.left.arrow.right")
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityHint("只切换线路，仍需确认分集")
            .accessibilityIdentifier("switchToMatchedRoad")
        } else {
            Label("没有找到唯一的\(target)，请在下面手动选择。", systemImage: "info.circle")
                .font(.subheadline)
        }
    }

    private func matched(_ index: Int, _ request: PlayRequest, saved: RuleBinding? = nil) throws -> Playlist {
        return try Playlist.provider(
            request, rule: rule, match: saved ?? candidate(on: selection), roads: roads,
            chooseIndex: saved == nil ? index : nil)
    }

    private func play(_ index: Int, _ request: PlayRequest, on road: Int, saved: RuleBinding? = nil) {
        guard selection == road else { return }
        do { choose?(try matched(index, request, saved: saved)) } catch { issue = readableError(error) }
    }
}
