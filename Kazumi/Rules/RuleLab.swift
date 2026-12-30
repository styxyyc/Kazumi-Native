import KazumiCore
import SwiftUI
import UniformTypeIdentifiers

enum RuleExample {
    static let json = #"""
        {
          "name": "本地练习",
          "api": "10",
          "version": "1.0",
          "type": "anime",
          "baseURL": "https://video.example.invalid/",
          "searchURL": "https://video.example.invalid/search?q=@keyword",
          "searchList": "//article",
          "searchName": "//a",
          "searchResult": "//a",
          "chapterRoads": "//ul",
          "chapterResult": "//li/a",
          "useWebview": false,
          "useNativePlayer": true,
          "muliSources": true
        }
        """#
    static let results = #"""
        <html><body>
          <article><a href="/show/42">暮色湖畔</a></article>
          <article><a href="/show/43">夏日来信</a></article>
        </body></html>
        """#
    static let episodes = #"""
        <html><body>
          <ul>
            <li><a href="/a/1.mp4">第 1 集</a></li>
            <li><a href="/a/2.mp4">第 2 集</a></li>
          </ul>
          <ul>
            <li><a href="/b/1.m3u8">EP01</a></li>
            <li><a href="/b/2.m3u8">EP02</a></li>
          </ul>
        </body></html>
        """#
}

private struct RuleReport: Sendable {
    var hits: [RuleHit] = []
    var search: String?
    var searchNote: String?
    var searchCounts: XPathSearchCounts?
    var selected: String?
    var roads: [SourceRoad] = []
    var detail: String?
    var detailNote: String?
    var roadCounts: XPathRoadCounts?
    var total: Int { roads.reduce(0) { $0 + $1.episodes.count } }

    var searchDiagnostic: String? {
        guard let counts = searchCounts else { return searchNote }
        guard counts.rows > 0 else { return "未找到结果行，请检查“搜索结果行”。" }
        var parts = ["匹配 \(counts.rows) 行"]
        if counts.missingTitles > 0 { parts.append("\(counts.missingTitles) 行缺少标题") }
        if counts.invalidLinks > 0 { parts.append("\(counts.invalidLinks) 行链接无效") }
        if hits.isEmpty { parts.append("无可用条目") }
        return parts.joined(separator: "，")
    }

    var roadDiagnostic: String? {
        guard let counts = roadCounts else { return detailNote }
        guard counts.roads > 0 else { return "未找到线路，请检查“线路容器”。" }
        var parts = ["匹配 \(counts.roads) 条线路"]
        if counts.nodes > 0 { parts.append("\(counts.nodes) 个分集节点") }
        if counts.emptyRoads > 0 { parts.append("\(counts.emptyRoads) 条线路未匹配到分集") }
        if counts.invalidLinks > 0 { parts.append("\(counts.invalidLinks) 个分集地址无效") }
        let summary = parts.joined(separator: "，")
        return counts.emptyRoads > 0 ? summary + "。请检查“集链接”。" : summary
    }

    @concurrent static func run(
        _ rule: SourceRule, term: String, result: String, chapters: String, source: String,
        previous: Self?
    ) async throws -> Self {
        func preview(_ request: URLRequest) -> String {
            [request.httpMethod ?? "GET", request.url?.host ?? ""].joined(separator: " · ")
        }
        var report = Self()
        if let previous {
            report.search = previous.search
            report.searchNote = previous.searchNote
            report.searchCounts = previous.searchCounts
            report.hits = previous.hits
        } else {
            do {
                if term.nonEmpty != nil { report.search = try preview(rule.searchRequest(for: term)) }
                if result.utf8.count > 2 << 20 {
                    report.searchNote = "搜索样本超过 2 MB，请缩小后重试。"
                } else if let sample = result.nonEmpty {
                    let search = try rule.inspectSearch(Data(sample.utf8))
                    report.hits = search.hits
                    report.searchCounts = search.xpath
                    if search.xpath == nil && report.hits.isEmpty { report.searchNote = "搜索样本未匹配到条目。" }
                } else {
                    report.searchNote = "未提供搜索样本。"
                }
            } catch {
                report.searchNote = report.search == nil && term.nonEmpty != nil
                    ? "无法生成搜索请求，请检查搜索规则。"
                    : "搜索解析失败，请检查搜索规则和样本格式。"
            }
        }
        try Task.checkCancellation()
        report.selected = source.nonEmpty ?? report.hits.first?.source
        guard let selected = report.selected else {
            report.detailNote = chapters.utf8.count <= 2 << 20 && chapters.nonEmpty == nil
                ? "未提供分集样本。" : "缺少来源，请提供匹配的搜索样本或手动填写 @source。"
            return report
        }
        do {
            report.detail = try preview(rule.chapterRequest(for: selected))
            if chapters.utf8.count > 2 << 20 {
                report.detailNote = "分集样本超过 2 MB，请缩小后重试。"
            } else if let rows = chapters.nonEmpty {
                let detail = try rule.inspectRoads(Data(rows.utf8), source: selected)
                report.roads = detail.roads
                report.roadCounts = detail.xpath
                if detail.xpath == nil && report.roads.isEmpty { report.detailNote = "分集样本未匹配到线路。" }
            } else {
                report.detailNote = "未提供分集样本。"
            }
        } catch {
            report.detailNote = report.detail == nil
                ? "无法生成分集请求，请检查来源和分集规则。"
                : "分集解析失败，请检查分集规则和样本格式。"
        }
        return report
    }
}

struct RuleLab: View {
    let rule: SourceRule
    @State private var term = "暮色湖畔"
    @State private var source = ""
    @State private var chosen: RuleHit?
    @State private var results: String
    @State private var chapters: String
    @State private var report: RuleReport?
    @State private var running: Task<Void, Never>?
    @State private var editor: Sample?
    private enum Sample: String, Identifiable { case search = "搜索响应", detail = "分集响应"; var id: String { rawValue } }

    init(rule: SourceRule) {
        self.rule = rule
        _results = State(initialValue: rule.isExample ? RuleExample.results : "")
        _chapters = State(initialValue: rule.isExample ? RuleExample.episodes : "")
    }

    var body: some View {
        List {
            Section {
                LabeledContent(rule.name, value: rule.mode)
                TextField("搜索词", text: input($term))
                TextField("可选，手动指定 @source", text: input($source))
                    .preserveCase().autocorrectionDisabled()
                if let chosen { LabeledContent("已选来源", value: chosen.title) }
                edit(.search, content: results)
                edit(.detail, content: chapters)
            } footer: {
                Text("粘贴或导入网站的 HTML 或 JSON 响应。默认使用首个搜索结果的 @source。测试只在本机解析，不访问网络。")
            }
            Button("运行本地测试", systemImage: "play.circle.fill", action: { start() })
                .disabled(running != nil || (term.nonEmpty == nil && source.nonEmpty == nil && chosen == nil))
                .accessibilityIdentifier("runRuleLab")
            if running != nil { ProgressView("正在解析") }
            if let report {
                Section(report.hits.isEmpty ? "搜索结果" : "搜索结果 · \(report.hits.count)") {
                    if let search = report.search { LabeledContent("搜索请求", value: search) }
                    if let note = report.searchDiagnostic { Text(note) }
                    let selection = chosen?.source ?? report.selected
                    ForEach(report.hits.prefix(60)) { hit in
                        Button {
                            start(hit: hit)
                        } label: {
                            HStack {
                                Text(hit.title).foregroundStyle(.primary)
                                Spacer()
                                if hit.source == selection {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }.buttonStyle(.borderless)
                        .disabled(running != nil)
                        .accessibilityAddTraits(hit.source == selection ? .isSelected : [])
                    }
                }
                if running == nil {
                    Section("分集线路") {
                        if let detail = report.detail { LabeledContent("分集请求", value: detail) }
                        if let note = report.roadDiagnostic { Text(note) }
                        if !report.roads.isEmpty {
                            Text("\(report.roads.count) 条线路，共 \(report.total) 个分集链接")
                                .font(.headline).accessibilityIdentifier("ruleLabSummary")
                            ForEach(Array(report.roads.enumerated()), id: \.offset) { _, road in
                                DisclosureGroup(road.name + " · \(road.episodes.count) 集") {
                                    ForEach(road.episodes.prefix(60)) { ep in
                                        LabeledContent(ep.name, value: ep.url.host ?? "")
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .onDisappear { if running != nil { invalidate() } }
        .navigationTitle("离线测试").inlineTitle()
        .sheet(item: $editor) { sample in
            SampleEditor(title: sample.rawValue, value: sample == .search ? results : chapters) { next in
                if sample == .search {
                    results = next
                    chosen = nil
                } else {
                    chapters = next
                }
                invalidate()
            }
        }
    }

    private func edit(_ kind: Sample, content: String) -> some View {
        Button {
            editor = kind
        } label: {
            LabeledContent(
                kind.rawValue,
                value: content.utf8.count <= 2 << 20 && content.nonEmpty == nil
                    ? "未提供，点按添加" : ByteCountFormatter.string(fromByteCount: Int64(content.utf8.count), countStyle: .file))
        }.disabled(running != nil)
    }

    private func input(_ field: Binding<String>) -> Binding<String> {
        Binding(get: { field.wrappedValue }, set: { value in
            field.wrappedValue = value
            chosen = nil
            invalidate()
        })
    }

    private func invalidate() {
        running?.cancel()
        running = nil
        report = nil
    }

    private func start(hit: RuleHit? = nil) {
        guard running == nil else { return }
        let previous = hit == nil ? nil : report
        if let hit {
            source = ""
            chosen = hit
        } else {
            report = nil
        }
        let term = term, source = chosen?.source ?? source, results = results, chapters = chapters
        running = Task {
            let output = try? await RuleReport.run(
                rule, term: term, result: results, chapters: chapters, source: source, previous: previous)
            guard !Task.isCancelled else { return }
            report = output
            running = nil
        }
    }
}

private struct SampleEditor: View {
    let title: String
    @State var value: String
    let save: (String) -> Void
    @State private var files = false
    @State private var issue: String?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            VStack {
                HStack {
                    Button("从文件选取", systemImage: "folder") { files = true }
                    Spacer()
                    PasteButton(payloadType: String.self) { value = $0.joined(separator: "\n") }
                }
                TextEditor(text: $value).font(.system(.footnote, design: .monospaced))
                    .preserveCase().autocorrectionDisabled()
            }.padding()
                .navigationTitle(title).inlineTitle()
                .toolbar {
                    CloseButton()
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") {
                            save(value); dismiss()
                        }
                    }
                }
                .fileImporter(isPresented: $files, allowedContentTypes: [.html, .json, .plainText, .text]) {
                    result in
                    do { value = String(decoding: try LocalFiles.read(result.get()), as: UTF8.self) } catch {
                        issue = readableError(error)
                    }
                }
                .statusMessage($issue)
        }
    }
}
