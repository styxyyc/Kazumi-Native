import KazumiCore
import SwiftUI

/// Each edit replaces just one leaf. Switching to raw JSON preserves all other fields, including future additions.
struct RuleForm: View {
    @Binding var document: JSONValue
    let editorMode: Binding<Bool>
    @State private var advanced: Advanced?
    private struct Advanced: Identifiable {
        let id: String
        let name: String
        let initial: String
    }

    var body: some View {
        Form {
            Section {
                field("name", "名称", "我的视频源")
                field("version", "版本", "1.0")
                Picker("规则 API", selection: string("api", default: "1")) {
                    ForEach(1...SourceRule.currentLevel, id: \.self) { level in
                        Text(String(level)).tag(String(level))
                    }
                }
                field("baseURL", "站点地址", "https://", url: true)
            } header: {
                swipeArea(Text("基本信息"))
            }
            Section {
                mode("searchMode")
                if value("searchMode").text.lowercased() == "api" {
                    endpoint("searchApiConfig")
                    field("searchApiConfig.listPath", "结果列表", "$.data[*]")
                    field("searchApiConfig.namePath", "标题", "$.name")
                    field("searchApiConfig.sourcePath", "条目 ID 或地址", "$.url")
                    field("searchApiConfig.sourceTemplate", "详情页模板", "可选，使用 @source")
                } else {
                    field("searchURL", "搜索网址", "https://…/search?q=@keyword", url: true)
                    Toggle("表单 POST", isOn: flag("usePost"))
                    field("searchList", "搜索结果行", "//li")
                    field("searchName", "行内标题", "//a")
                    field("searchResult", "行内链接", "//a")
                }
            } header: {
                swipeArea(Text("搜索"), key: "searchMode")
            } footer: {
                swipeArea(Text("用 @keyword 作为搜索词。XPath 行内选择器从每个结果行开始查找。"), key: "searchMode")
            }
            Section {
                mode("chapterMode")
                if value("chapterMode").text.lowercased() == "api" {
                    endpoint("chapterApiConfig")
                    Picker("响应格式", selection: string("chapterApiConfig.format", default: "nested")) {
                        Text("嵌套列表").tag("nested")
                        Text("分隔字符串").tag("delimited")
                    }
                    if value("chapterApiConfig.format").text == "delimited" {
                        field("chapterApiConfig.roadNamesPath", "线路名称", "$.data.names")
                        field("chapterApiConfig.roadEpisodesPath", "线路数据", "$.data.links")
                        field("chapterApiConfig.roadSeparator", "线路分隔符", "$$$")
                        field("chapterApiConfig.episodeSeparator", "分集分隔符", "#")
                        field("chapterApiConfig.fieldSeparator", "字段分隔符", "$")
                    } else {
                        field("chapterApiConfig.roadsPath", "线路列表", "$.data.roads[*]")
                        field("chapterApiConfig.roadNamePath", "线路名称", "$.name")
                        field("chapterApiConfig.episodesPath", "分集列表", "$.episodes[*]")
                        field("chapterApiConfig.episodeNamePath", "集名", "$.name")
                        field("chapterApiConfig.episodeUrlPath", "集地址", "$.url")
                    }
                    field("chapterApiConfig.episodePage.url", "播放页模板", "可选，使用 @episodeUrl")
                    json("chapterApiConfig.episodePage.query", "播放页查询参数")
                    json("chapterApiConfig.variables", "自定义路径变量")
                } else {
                    field("chapterRoads", "线路容器", "//ul")
                    field("chapterResult", "集链接", "//li/a")
                }
            } header: {
                swipeArea(Text("分集"), key: "chapterMode")
            } footer: {
                swipeArea(Text("使用 @source 引用上一步的条目，@roadNumber 与 @episodeNumber 从 1 开始。"), key: "chapterMode")
            }
            Section {
                Toggle("从网页取播放地址", isOn: flag("useWebview", default: true))
                field("userAgent", "User-Agent", "可选")
                field("referer", "Referer", "可选", url: true)
            } header: {
                swipeArea(Text("请求与播放"))
            } footer: {
                swipeArea(Text("部分播放服务器需要指定来源。Referer 仅应用于规则请求和初始网页，不保证传至 AVPlayer 的每个分片。请勿在规则中保存令牌、Cookie 或密码。"))
            }
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: [value("searchMode").text, value("chapterMode").text])
        #endif
        .scrollDismissesKeyboard(.immediately)
        .sheet(item: $advanced) { item in
            RuleJSONField(name: item.name, initial: item.initial) { node in set(item.id, node) }
        }
    }

    // Each non-editing surface belongs to one picker. No parent pan competes with the form rows.
    @ViewBuilder private func swipeArea<Content: View>(_ content: Content, key: String = "") -> some View {
        let area = content.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        if key.hasPrefix("search") {
            area.columnSwipe(string("searchMode", default: "xpath"), in: ["xpath", "api"], feedback: false)
        } else if key.hasPrefix("chapter") {
            area.columnSwipe(string("chapterMode", default: "xpath"), in: ["xpath", "api"], feedback: false)
        } else {
            area.columnSwipe(editorMode, in: [true, false], feedback: false)
        }
    }

    private func mode(_ key: String) -> some View {
        Picker("解析方式", selection: string(key, default: "xpath")) {
            Text("XPath").tag("xpath")
            Text("API").tag("api")
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier(key)
        #if os(macOS)
        .columnSwipe(string(key, default: "xpath"), in: ["xpath", "api"], feedback: false)
        #endif
    }

    @ViewBuilder private func endpoint(_ section: String) -> some View {
        let key = section + ".request"
        field(key + ".url", "请求网址", "https://", url: true)
        Picker("请求方式", selection: string(key + ".method", default: "GET")) {
            Text("GET").tag("GET")
            Text("POST").tag("POST")
        }
        json(key + ".query", "查询参数")
        json(key + ".headers", "请求头")
        if value(key + ".method").text.uppercased() == "POST" {
            Picker("请求体格式", selection: string(key + ".bodyType", default: "none")) {
                Text("无").tag("none")
                Text("JSON").tag("json")
                Text("表单").tag("form")
            }
            json(key + ".body", "请求体")
        }
    }

    private func json(_ key: String, _ name: String) -> some View {
        Button(name, systemImage: "curlybraces") {
            let node = value(key)
            let start = node == .null ? JSONValue.object([:]) : node
            let data = (try? start.encoded(pretty: true)) ?? Data()
            advanced = Advanced(id: key, name: name, initial: String(decoding: data, as: UTF8.self))
        }
    }

    private func field(_ key: String, _ title: String, _ hint: String, url: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            swipeArea(Text(title).font(.caption).foregroundStyle(.secondary), key: key)
            TextField(hint, text: string(key), axis: .vertical)
                .font(.system(.body, design: key == "name" ? .default : .monospaced))
                .inputKeyboard(url ? .url : .standard)
                .preserveCase().autocorrectionDisabled().lineLimit(1...5)
                .accessibilityLabel(title)
                .accessibilityIdentifier("ruleField-\(key)")
        }.padding(.vertical, 2)
    }

    private func value(_ path: String) -> JSONValue {
        path.split(separator: ".").reduce(document) { $0[String($1)] }
    }

    private func set(_ path: String, _ node: JSONValue) {
        func replacing(_ root: JSONValue, keys: ArraySlice<Substring>) -> JSONValue {
            guard let first = keys.first else { return node }
            var fields = root.object
            fields[String(first)] = replacing(root[String(first)], keys: keys.dropFirst())
            return .object(fields)
        }
        document = replacing(document, keys: path.split(separator: ".")[...])
    }

    private func string(_ key: String, default fallback: String = "") -> Binding<String> {
        Binding(
            get: {
                let raw = value(key).text
                if raw.isEmpty { return fallback }
                if key.hasSuffix(".method") { return raw.uppercased() }
                if key.hasSuffix("Mode") || key.hasSuffix(".bodyType") { return raw.lowercased() }
                return raw
            }, set: { set(key, .string($0)) })
    }

    private func flag(_ key: String, default fallback: Bool = false) -> Binding<Bool> {
        Binding(get: { value(key) == .null ? fallback : value(key).flag }, set: { set(key, .bool($0)) })
    }
}

private struct RuleJSONField: View {
    let name: String
    let initial: String
    let apply: (JSONValue) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var issue: String?
    var body: some View {
        NavigationStack {
            TextEditor(text: $text).font(.system(.footnote, design: .monospaced))
                .preserveCase().autocorrectionDisabled().padding()
                .navigationTitle(name).inlineTitle()
                .onAppear { text = initial }
                .toolbar {
                    CloseButton()
                    ToolbarItem(placement: .confirmationAction) {
                        Button("应用") {
                            do {
                                let value = try JSONValue(data: Data(text.utf8))
                                if name != "请求体", case .object = value {
                                    apply(value)
                                } else if name == "请求体" {
                                    apply(value)
                                } else {
                                    throw MediaError.message("请填写 JSON 对象。")
                                }
                                dismiss()
                            } catch { issue = readableError(error) }
                        }
                    }
                }
                .statusMessage($issue)
        }
    }
}
