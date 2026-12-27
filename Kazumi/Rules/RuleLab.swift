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
    let hits: [RuleHit]
    let roads: [SourceRoad]
    let search: String
    let detail: String?
    var total: Int { roads.reduce(0) { $0 + $1.episodes.count } }

    @concurrent static func run(
        _ rule: SourceRule, term: String, result: String, chapters: String, source: String
    ) async throws -> Self {
        guard result.utf8.count <= 2 << 20, chapters.utf8.count <= 2 << 20 else { throw MediaError.tooLarge }
        func preview(_ request: URLRequest) -> String {
            [request.httpMethod ?? "GET", request.url?.host ?? ""].joined(separator: " · ")
        }
        let search = try preview(rule.searchRequest(for: term))
        let hits = try result.nonEmpty.map { try rule.parseSearch(Data($0.utf8)) } ?? []
        try Task.checkCancellation()
        let selected = source.nonEmpty ?? hits.first?.source
        var detail: String?
        var roads: [SourceRoad] = []
        if let selected {
            detail = try preview(rule.chapterRequest(for: selected))
            if let rows = chapters.nonEmpty {
                roads = try rule.parseRoads(Data(rows.utf8), source: selected)
            }
        } else if chapters.nonEmpty != nil {
            throw MediaError.message("没有解析出条目，请检查搜索样本，或手动指定分集请求的 @source。")
        }
        return RuleReport(hits: hits, roads: roads, search: search, detail: detail)
    }
}

struct RuleLab: View {
    let rule: SourceRule
    @State private var term = "暮色湖畔"
    @State private var source = ""
    @State private var results: String
    @State private var chapters: String
    @State private var report: RuleReport?
    @State private var problem: String?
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
                TextField("搜索词", text: $term)
                TextField("可选，手动指定 @source", text: $source)
                    .preserveCase().autocorrectionDisabled()
                edit(.search, content: results)
                edit(.detail, content: chapters)
            } footer: {
                Text("粘贴或导入网站的 HTML 或 JSON 响应。默认使用首个搜索结果的 @source。测试只在本机解析，不访问网络。")
            }
            Button("运行本地测试", systemImage: "play.circle.fill", action: start)
                .disabled(running != nil || term.nonEmpty == nil)
                .accessibilityIdentifier("runRuleLab")
            if running != nil { ProgressView("正在解析") }
            if let problem { Text(problem).foregroundStyle(.orange) }
            if let report {
                Section("请求预览") {
                    if !chapters.trimmed.isEmpty {
                        Text("\(report.roads.count) 条线路，共 \(report.total) 个分集链接")
                            .font(.headline).accessibilityIdentifier("ruleLabSummary")
                    }
                    LabeledContent("搜索", value: report.search)
                    if let detail = report.detail { LabeledContent("分集", value: detail) }
                }.font(.subheadline)
                if !results.trimmed.isEmpty {
                    Section("搜索结果 · \(report.hits.count)") {
                        if report.hits.isEmpty { Text("未匹配条目，请核对结果行、标题或地址选择器。") }
                        ForEach(report.hits.prefix(60)) { hit in
                            Button {
                                source = hit.source
                                start()
                            } label: {
                                HStack {
                                    Text(hit.title).foregroundStyle(.primary)
                                    Spacer()
                                    if hit.source == (source.nonEmpty ?? report.hits.first?.source) {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }.buttonStyle(.borderless)
                        }
                    }
                }
                if !chapters.trimmed.isEmpty {
                    Section {
                        if report.roads.isEmpty { Text("未匹配分集，请核对选择器和网址。") }
                        ForEach(Array(report.roads.enumerated()), id: \.offset) { _, road in
                            DisclosureGroup(road.name + " · \(road.episodes.count) 集") {
                                ForEach(road.episodes.prefix(60)) { ep in
                                    LabeledContent(ep.name, value: ep.url.host ?? "")
                                }
                            }
                        }
                    } header: {
                        Text("解析结果")
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .onDisappear { running?.cancel() }
        .onChange(of: term) { _, _ in report = nil }
        .onChange(of: source) { _, _ in report = nil }
        .navigationTitle("离线测试").inlineTitle()
        .sheet(item: $editor) { sample in
            SampleEditor(title: sample.rawValue, value: sample == .search ? results : chapters) { next in
                if sample == .search { results = next } else { chapters = next }
                report = nil; problem = nil
            }
        }
    }

    private func edit(_ kind: Sample, content: String) -> some View {
        Button {
            editor = kind
        } label: {
            LabeledContent(
                kind.rawValue,
                value: content.isEmpty
                    ? "添加" : ByteCountFormatter.string(fromByteCount: Int64(content.utf8.count), countStyle: .file))
        }.disabled(running != nil)
    }

    private func start() {
        guard running == nil else { return }
        report = nil
        problem = nil
        let term = term, source = source, results = results, chapters = chapters
        running = Task {
            defer { running = nil }
            do {
                let output = try await RuleReport.run(
                    rule, term: term, result: results, chapters: chapters, source: source)
                guard !Task.isCancelled, self.term == term, self.source == source else { return }
                report = output
            } catch { if !Task.isCancelled { problem = readableError(error) } }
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
