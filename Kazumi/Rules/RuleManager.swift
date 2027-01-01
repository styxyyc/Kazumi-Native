import KazumiCore
import SwiftUI
import UniformTypeIdentifiers

struct RuleManager: View {
    @Environment(AppModel.self) private var app
    @State private var message: String?
    @State private var removal: InstalledRule?
    @State private var importing = false
    @State private var draft: DraftRule?
    @State private var recover = false
    var body: some View {
        @Bindable var store = app.ruleStore
        List {
            #if os(macOS)
            Section {
                RuleInstallAction()
                NavigationLink {
                    RuleBrowserDestination()
                } label: {
                    Label("逐条安装规则", systemImage: "checklist")
                }.accessibilityIdentifier("macChooseRules")
            } footer: {
                Text("一键安装只补齐当前仓库中的规则。逐条安装时，可离线安装随附规则，也可从当前仓库选择。新规则可用时会启用，已有规则和开关保持不变。")
            }
            #endif
            Section {
                Toggle("播放时自动匹配视频源", isOn: $store.automaticMatching)
                    .accessibilityIdentifier("automaticSourceMatching")
                #if os(macOS)
                if store.automaticMatching {
                    Toggle("卡顿时自动换线或换源", isOn: $store.macAutoRecovery)
                        .accessibilityIdentifier("macAutoRecovery")
                    Toggle("开播前试播比较线路", isOn: $store.macCompareSources)
                        .accessibilityIdentifier("macCompareSources")
                }
                #else
                if store.automaticMatching {
                    Picker("提前准备备用源", selection: $store.standbyPolicy) {
                        Text("仅非计费网络").tag(StandbyPolicy.unmetered)
                        Text("允许蜂窝网络").tag(StandbyPolicy.all)
                        Text("关闭").tag(StandbyPolicy.off)
                    }
                    .accessibilityIdentifier("sourceStandbyPolicy")
                }
                #endif
                if store.automaticMatching,
                    let last = store.enabled.first(where: { $0.id == store.lastSuccessfulID })
                {
                    LabeledContent("上次播放成功", value: last.name)
                }
            } footer: {
                #if os(macOS)
                Text(
                    "持续卡顿 4 秒或短时间内多次卡顿时，会从当前位置试播同一集的备用线路和已启用来源。原线路恢复后会停止查找。普通线路已开始播放后，若系统明确报告播放失败且允许自动恢复，会直接尝试从原进度接续。自动匹配最多同时向三个来源发送番名，试播会额外消耗流量。手动选源、本地文件和已存网址不参与。"
                )
                #else
                VStack(alignment: .leading, spacing: 6) {
                    Text("自动匹配会向已启用的来源发送公开番名，按出画速度和下载带宽选源。手动选源、本地文件和已存网址不参与。")
                    if store.automaticMatching {
                        Text("试播和提前准备会额外消耗流量。低电量或低数据模式下暂停预备。关闭预备后，卡顿时仍会尝试从原进度换源。")
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                #endif
            }
            Section {
                NavigationLink {
                    RuleCatalogPage()
                } label: {
                    Label("规则仓库", systemImage: "shippingbox")
                }.accessibilityIdentifier("catalog")
                #if os(iOS)
                NavigationLink {
                    RuleCatalogPage(showingPicks: true)
                } label: {
                    BundledRulesLabel()
                }
                .accessibilityIdentifier("browseBundledRules")
                #endif
                Button("从文件导入", systemImage: "doc.badge.plus") { importing = true }
                Button("粘贴规则或链接", systemImage: "doc.on.clipboard") { draft = DraftRule(text: "") }
                Button("新建规则", systemImage: "plus") { draft = DraftRule(text: DraftRule.template) }
                    .accessibilityIdentifier("newRule")
                Button("打开离线示例", systemImage: "testtube.2") { draft = DraftRule(text: RuleExample.json) }
                    .accessibilityIdentifier("exampleRule")
            } footer: {
                Text("请只添加可信且有权使用的视频源。规则会向列出的站点发送搜索词或请求分集，停用后不再参与搜索。")
            }
            Section {
                if let warning = store.loadError {
                    Text(warning).foregroundStyle(.red)
                    Button("保留原文件并重建规则列表") { recover = true }
                }
                if store.rules.isEmpty { Text("尚未添加规则").foregroundStyle(.secondary) }
                ForEach(store.rules) { item in
                    HStack(spacing: 14) {
                        Toggle(
                            isOn: Binding(
                                get: { item.enabled },
                                set: { enabled in
                                    do { try store.enable(item.id, enabled) } catch {
                                        message = readableError(error)
                                    }
                                })
                        ) { Text(item.rule.name) }
                        .labelsHidden().accessibilityLabel("启用" + item.rule.name)
                        .toggleStyle(.switch)
                        .disabled(!item.rule.canExecute)
                        NavigationLink {
                            RuleInfo(rule: item.rule)
                        } label: {
                            RuleLabel(rule: item.rule)
                        }.accessibilityIdentifier("rule-\(item.id)")
                    }
                    .rowActions {
                        Button("删除", systemImage: "trash", role: .destructive) { removal = item }
                        Button("编辑", systemImage: "pencil") {
                            draft = DraftRule(text: item.rule.json, original: item.id)
                        }.tint(.indigo)
                    }
                }
                .onMove { positions, destination in
                    do { try store.move(positions, destination) } catch { message = readableError(error) }
                }
            } header: {
                HStack {
                    Text("已启用 \(store.enabled.count) / \(store.rules.count)")
                    Spacer()
                    #if os(iOS)
                    if store.rules.count > 1 { EditButton() }
                    #else
                    if store.rules.count > 1 { Text("拖动排序").foregroundStyle(.secondary) }
                    #endif
                }
            }
        }
        .navigationTitle("视频源规则")
        .inlineTitle()
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .plainText, .text]) { result in
            do {
                let data = try LocalFiles.read(result.get())
                draft = DraftRule(text: String(decoding: data, as: UTF8.self))
            } catch { message = readableError(error) }
        }
        .sheet(item: $draft) { draft in RuleEditor(draft: draft) }
        .confirmationDialog("保留本机原文件并新建空规则列表？", isPresented: $recover, titleVisibility: .visible) {
            Button("保留原件并重建") {
                do { try store.recover() } catch { message = readableError(error) }
            }
        }
        .confirmationDialog(
            "删除规则？已有的观看记录和本地视频会保留。",
            isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                do { if let removal { try store.remove(removal.id) } } catch { message = readableError(error) }
            }
        }
        .statusMessage($message)
    }
}

struct UnsupportedSearchPostNotice: View {
    var body: some View {
        Label(MediaError.unsupportedSearchPost.localizedDescription, systemImage: "lock.trianglebadge.exclamationmark")
            .font(.footnote).foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct RuleLabel: View {
    let rule: SourceRule
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(rule.name + "  v" + rule.version).font(.headline)
            Text("API \(rule.level) · " + rule.mode).font(.caption).foregroundStyle(.secondary)
            Text(rule.targets.joined(separator: "、")).lineLimit(3).font(.caption).foregroundStyle(.secondary)
            if rule.isExample {
                Label("练习用规则，仅供离线解析测试", systemImage: "testtube.2").font(.footnote).foregroundStyle(.secondary)
            } else if rule.searchPostRequiresSameOrigin {
                UnsupportedSearchPostNotice()
            } else if !rule.canExecute {
                Label("仅可查看，执行需使用公开 HTTPS 地址", systemImage: "lock.trianglebadge.exclamationmark").foregroundStyle(
                    .orange
                ).font(.footnote)
            } else if rule.deprecated {
                Text("上游已停用").font(.caption).foregroundStyle(.orange)
            }
        }.padding(.vertical, 3)
    }
}

private struct DraftRule: Identifiable {
    let id = UUID()
    var text: String
    var original: String?
    static let template = #"""
        {
          "api": "10",
          "type": "anime",
          "name": "",
          "version": "1.0",
          "baseURL": "https://",
          "useWebview": true,
          "useNativePlayer": true,
          "usePost": false,
          "muliSources": true,
          "searchURL": "https://",
          "searchList": "",
          "searchName": "",
          "searchResult": "",
          "chapterRoads": "",
          "chapterResult": ""
        }
        """#
}

private struct RuleInfo: View {
    let rule: SourceRule
    @Environment(AppModel.self) private var app
    @State private var draft: DraftRule?
    private var installed: InstalledRule? { app.ruleStore.rules.first { $0.id == rule.id } }
    private var current: SourceRule { installed?.rule ?? rule }
    private var previous: SourceRule? { installed?.previous }
    @State private var restore = false
    @State private var notice: String?
    var body: some View {
        List {
            Section {
                RuleLabel(rule: current)
                if let installed {
                    LabeledContent(
                        "规则来源", value: app.ruleStore.bookmarks.label(installed.origin, endpoint: installed.repositorySource))
                }
            }
            Section {
                NavigationLink {
                    RuleLab(rule: current)
                } label: {
                    Label("离线测试", systemImage: "testtube.2")
                }
                NavigationLink {
                    RuleSearchPage(rules: [current])
                } label: {
                    Label("在线测试搜索与分集", systemImage: "play.circle")
                }
                .disabled(!current.canExecute)
                Button("编辑规则", systemImage: "square.and.pencil") {
                    draft = DraftRule(text: current.json, original: current.id)
                }
                .accessibilityIdentifier("editRule")
                if let previous {
                    Button("恢复到上个版本 v" + previous.version, systemImage: "arrow.uturn.backward") { restore = true }
                        .accessibilityIdentifier("rollbackRule")
                }
                ShareLink(item: current.shareLink) { Label("分享规则链接", systemImage: "square.and.arrow.up") }
                ShareLink(item: current.json) { Label("分享 JSON", systemImage: "doc.text") }
            }
            Section("规则内容") {
                Text(current.json).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            }
        }
        .navigationTitle(current.name)
        .sheet(item: $draft) { draft in RuleEditor(draft: draft) }
        .confirmationDialog("恢复上个版本？", isPresented: $restore, titleVisibility: .visible) {
            Button("恢复") {
                do { try app.ruleStore.restore(rule.id) } catch { notice = readableError(error) }
            }
        } message: {
            Text(previous?.targets.joined(separator: "、") ?? "")
        }
        .statusMessage($notice)
    }
}

private struct RuleEditor: View {
    let draft: DraftRule
    @State private var text: String
    @State private var document: JSONValue
    @State private var structured: Bool
    @State private var validated: [SourceRule] = []
    @State private var issue: String?
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    init(draft: DraftRule) {
        self.draft = draft
        _text = State(initialValue: draft.text)
        let parsed = try? JSONValue(data: Data(draft.text.utf8))
        _document = State(initialValue: parsed ?? .object([:]))
        _structured = State(initialValue: parsed?.object.isEmpty == false)
    }

    private var mode: Binding<Bool> {
        Binding(
            get: { structured },
            set: { next in
                do {
                    if next {
                        if text.trimmed.hasPrefix("{") {
                            document = try JSONValue(data: Data(text.utf8))
                        } else {
                            let imported = try SourceRule.importing(text)
                            guard imported.count == 1, let rule = imported.first else {
                                throw MediaError.message("表单只支持单条规则。多条规则请直接点“检查”。")
                            }
                            document = rule.raw
                        }
                    } else {
                        text = try encode()
                    }
                    structured = next
                } catch { issue = readableError(error) }
            })
    }

    private func encode() throws -> String { String(decoding: try document.encoded(pretty: true), as: UTF8.self) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                if validated.isEmpty {
                    Picker("编辑方式", selection: mode) {
                        Text("表单").tag(true)
                        Text("JSON").tag(false)
                    }.pickerStyle(.segmented).padding(.horizontal)
                    #if os(macOS)
                    .columnSwipe(mode, in: [true, false], feedback: false)
                    #endif
                    if structured {
                        RuleForm(document: $document, editorMode: mode)
                    } else {
                        rawEditor
                            #if os(iOS)
                            .contentShape(Rectangle())
                            .columnSwipe(mode, in: [true, false], feedback: false)
                            #endif
                    }
                } else {
                    validation
                }
            }
            #if os(iOS)
            .sensoryFeedback(.selection, trigger: structured)
            #endif
            .navigationTitle(draft.original != nil ? "编辑规则" : draft.text == DraftRule.template ? "新建规则" : "导入规则")
            .inlineTitle()
            .toolbar {
                CloseButton()
                ToolbarItem(placement: .confirmationAction) {
                    Button(validated.isEmpty ? "检查" : "保存", action: validateOrSave)
                        .disabled(!structured && text.trimmed.isEmpty)
                        .accessibilityIdentifier("checkOrSaveRule")
                }
            }
            .statusMessage($issue)
        }
    }

    private var rawEditor: some View {
        VStack {
            HStack {
                Text("JSON 或 kazumi:// 分享链接").foregroundStyle(.secondary).font(.footnote)
                Spacer()
                PasteButton(payloadType: String.self) { values in text = values.joined(separator: "\n") }
                    .controlSize(.small)
            }
            #if os(macOS)
            .columnSwipe(mode, in: [true, false], feedback: false)
            #endif
            TextEditor(text: $text).font(.system(.footnote, design: .monospaced))
                .scrollContentBackground(.hidden)
                .autocorrectionDisabled().preserveCase()
                .padding(10).background(Color.tileBackground, in: .rect(cornerRadius: 18))
                .accessibilityIdentifier("ruleJSON")
        }.padding(.horizontal).padding(.bottom)
    }

    private var validation: some View {
        List {
            ForEach(validated) { rule in
                Section {
                    RuleLabel(rule: rule)
                    if let oldID = draft.original, rule.id != oldID {
                        Text("名称已改变，将另存为新规则，原有规则和作品关联都会保留。")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if let prior = app.ruleStore.rules.first(where: { $0.id == rule.id }), prior.rule != rule
                    {
                        Text("将替换 v\(prior.rule.version)，可以从详情恢复上一版本。")
                            .font(.footnote).foregroundStyle(.orange)
                        if prior.rule.targets != rule.targets {
                            Text("原域名为 " + prior.rule.targets.joined(separator: "、") + "。域名改变，保存后需重新启用。")
                                .font(.footnote).foregroundStyle(.orange)
                        }
                    }
                    NavigationLink {
                        RuleLab(rule: rule)
                    } label: {
                        Label("离线测试", systemImage: "testtube.2")
                    }.accessibilityIdentifier("lab-\(rule.id)")
                    if rule.canExecute {
                        NavigationLink {
                            RuleSearchPage(rules: [rule])
                        } label: {
                            Label("在线测试", systemImage: "network")
                        }
                    }
                } header: {
                    Text("检查通过")
                }
            }
            Section {
                Button("继续编辑") { validated = [] }
            } footer: {
                Text("检查只校验规则格式，网站可访问性及播放兼容性需要单独验证。")
            }
        }
    }

    private func validateOrSave() {
        do {
            if validated.isEmpty {
                let input = try structured ? encode() : text
                let rules = try SourceRule.importing(input)
                guard draft.original == nil || rules.count == 1 else { throw MediaError.message("编辑时一次只能保存一条规则。") }
                validated = rules
            } else {
                try app.ruleStore.install(validated, replacing: draft.original)
                dismiss()
            }
        } catch { issue = readableError(error) }
    }
}

struct CatalogInstall: View {
    let item: CatalogRule
    let repository: any RuleCatalogProviding
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var rule: SourceRule?
    @State private var fileSource: RuleEndpoint?
    @State private var replacement: InstalledRule.Revision?
    private enum LoadFailure {
        case unsupportedPost
        case retryable(String)
    }
    @State private var failure: LoadFailure?
    @State private var error: String?
    @State private var revision = 0

    var body: some View {
        Group {
            if let rule {
                let existing = app.ruleStore.rules.first { $0.id == rule.id }
                let origin = RuleOrigin(repository: repository.base)
                let bookmarks = app.ruleStore.bookmarks
                let sourceName = bookmarks.label(origin, endpoint: fileSource)
                let review = item.action(for: existing?.revision, from: origin) == .review
                let keepLocal = existing.map { !item.canReplace($0.rule, from: origin) } ?? false
                List {
                    Section {
                        RuleLabel(rule: rule)
                        LabeledContent("仓库来源", value: sourceName)
                    } footer: {
                        if rule.searchPostRequiresSameOrigin {
                            Text(existing == nil ? "可查看规则和离线测试，暂不支持安装。" : "保留已安装的规则，不替换现有版本。")
                        } else {
                            Text("只在确认来源可信且有使用权限时添加。安装后可随时停用或移除。")
                        }
                    }
                    if let existing, review || existing.rule != rule {
                        Section(review ? "核对来源" : "已安装的规则") {
                            LabeledContent(
                                "已装 v" + existing.rule.version,
                                value: bookmarks.label(existing.origin, endpoint: existing.repositorySource))
                            if Set(existing.rule.targets) != Set(rule.targets) {
                                LabeledContent("原域名", value: existing.rule.targets.joined(separator: "、"))
                                LabeledContent("新域名", value: rule.targets.joined(separator: "、"))
                                if !keepLocal && !rule.searchPostRequiresSameOrigin {
                                    Text("目标域名有变化，替换后会暂停使用，请核对后重新启用。")
                                        .font(.footnote).foregroundStyle(.orange)
                                }
                            } else {
                                Text("目标域名不变").font(.footnote).foregroundStyle(.secondary)
                            }
                            if review {
                                Text("同名规则的来源不一致或尚未确认。一键更新和重试都会保留已装规则。")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    NavigationLink {
                        RuleLab(rule: rule)
                    } label: {
                        Label("离线测试", systemImage: "testtube.2")
                    }
                    .accessibilityIdentifier("catalogLab")
                    if existing?.rule == rule {
                        Label(review ? "内容一致，已保留原有来源" : "已安装当前版本", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.secondary)
                    } else if keepLocal {
                        Text("本地版本相同或更新，已保留本地规则。请刷新索引。")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if !rule.searchPostRequiresSameOrigin {
                        Button(existing == nil ? "安装规则" : "替换已有规则", systemImage: "plus.circle.fill") {
                            if review { replacement = existing?.revision }
                            else { install(rule, origin: origin, expected: existing?.revision) }
                        }
                    }
                    DisclosureGroup("查看 JSON") {
                        Text(rule.json).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    }
                }
                .alert(
                    "确认替换已有规则？",
                    isPresented: Binding(get: { replacement != nil }, set: { if !$0 { replacement = nil } }),
                    presenting: replacement
                ) { expected in
                    Button("取消", role: .cancel) {}
                    Button("替换已有规则", role: .destructive) {
                        install(rule, origin: origin, expected: expected)
                    }
                } message: { expected in
                    Text("用“\(sourceName)”的 v\(rule.version) 替换已装的 v\(expected.rule.version)。之后将跟随该仓库更新，可从规则详情恢复上一版。")
                }
            } else if let failure {
                switch failure {
                case .unsupportedPost:
                    ContentUnavailableView(
                        "规则不兼容", systemImage: "lock.trianglebadge.exclamationmark",
                        description: Text(MediaError.unsupportedSearchPost.localizedDescription))
                case .retryable(let message):
                    LoadProblem(message: message) { revision += 1 }
                }
            } else {
                ProgressView("正在核对规则")
            }
        }
        .navigationTitle(item.name).inlineTitle()
        .task(id: revision) {
            failure = nil
            do {
                let (result, source) = try await repository.verifiedDownload(item)
                try Task.checkCancellation()
                fileSource = source
                rule = result
            } catch MediaError.unsupportedSearchPost {
                if !Task.isCancelled { failure = .unsupportedPost }
            } catch {
                if !Task.isCancelled {
                    failure = .retryable(
                        error is CancellationError ? "网络已更改，请重试。" : "规则文件读取失败。" + readableError(error))
                }
            }
        }
        .statusMessage($error)
    }

    private func install(_ rule: SourceRule, origin: RuleOrigin, expected: InstalledRule.Revision?) {
        do {
            try CatalogInstaller.installPreview(
                rule, source: fileSource, item: item, origin: origin, expected: expected, store: app.ruleStore)
            dismiss()
        } catch { self.error = readableError(error) }
    }
}
