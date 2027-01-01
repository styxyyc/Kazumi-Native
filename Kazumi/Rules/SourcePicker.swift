import KazumiCore
import SwiftUI

struct SourcePicker: View {
    let request: PlayRequest
    var playback: PlaybackSession? = nil
    let choose: (Playlist) -> Void
    @Environment(AppModel.self) private var app
    @State private var alias = ""
    @State private var initialized = false
    @State private var neededSetup = false
    @State private var catalog = false
    @State private var bundled = false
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
            details(available)
            matchTitle(available)
            SourceInstallation(
                available: available, neededSetup: neededSetup, catalog: $catalog, bundled: $bundled)
            enabledSources(available)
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
            RuleBrowserDestination(returnToSource: true)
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

    @ViewBuilder private func details(_ available: [SourceRule]) -> some View {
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
    }

    @ViewBuilder private func matchTitle(_ available: [SourceRule]) -> some View {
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
    }

    @ViewBuilder private func enabledSources(_ available: [SourceRule]) -> some View {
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
}
