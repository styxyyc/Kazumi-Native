import KazumiCore
import SwiftUI

struct TMDBCredit: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Link(destination: URL(string: "https://www.themoviedb.org/")!) {
                Image("TMDB").renderingMode(.original).resizable().scaledToFit().frame(maxWidth: 126)
                    .accessibilityLabel("The Movie Database")
            }
            Text(verbatim: "This product uses the TMDB API but is not endorsed or certified by TMDB.")
                .font(.footnote).foregroundStyle(.secondary)
        }.padding(.vertical, 5)
    }
}

struct ArtworkSettings: View {
    @Environment(AppModel.self) private var app
    @State private var confirm = false
    @State private var notice: String?
    var body: some View {
        Form {
            if app.services.artwork != nil {
                Section {
                    Label("已启用剧照", systemImage: "checkmark.circle.fill")
                    Button("关闭并删除令牌", role: .destructive) { confirm = true }
                }
            } else {
                TokenSection(title: "API Read Access Token", action: "验证并启用剧照") { token in
                    try await app.services.connectArtwork(token)
                }
            }
            Section {
                Text("启用后，打开番剧详情时会向 TMDB 发送公开的番名和年份，读取匹配的分集剧照。本地视频优先提取画面，个人文件名不会发送。")
                Text("分季或编号不同的作品可以从详情的“更多”中指定 TMDB 剧集和季号。剧照不会影响播放或观看进度。")
                Link("获取 TMDB API 读取令牌", destination: URL(string: "https://www.themoviedb.org/settings/api")!)
            }.font(.subheadline)
            Section { TMDBCredit() }
        }
        .navigationTitle("TMDB 剧照")
        .confirmationDialog("关闭剧照并删除本机令牌？", isPresented: $confirm, titleVisibility: .visible) {
            Button("关闭并删除", role: .destructive) {
                Task {
                    do { try await app.services.removeArtwork() } catch { notice = readableError(error) }
                }
            }
        }
        .statusMessage($notice)
    }
}

struct SeasonEditor: View {
    let show: Show
    let current: SeasonStills?
    let failure: String?
    let reload: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var identifier = ""
    @State private var season = 1
    @State private var offset = 0
    @State private var notice: String?
    @State private var checking = false
    private var selection: TMDBSeason? {
        guard let id = Int(identifier.trimmed) else { return nil }
        return TMDBSeason(series: id, season: season, offset: offset)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(show.title).font(.headline)
                    if let current {
                        LabeledContent("可用剧照", value: "\(current.images.count) 集")
                        if let page = URL(
                            string:
                                "https://www.themoviedb.org/tv/\(current.source.series)/season/\(current.source.season)"
                        ) {
                            Link("在 TMDB 核对第 \(current.source.season) 季", destination: page)
                        }
                    } else {
                        Text(failure ?? "还没有匹配到可用的剧照。").font(.subheadline).foregroundStyle(.secondary)
                    }
                    if let page = try? WebAddress.adding(
                        ["query": show.original.nonEmpty ?? show.title],
                        to: URL(string: "https://www.themoviedb.org/search/tv")!)
                    {
                        Link("在 TMDB 搜索本作", destination: page)
                    }
                }
                Section {
                    TextField("TMDB 剧集 ID", text: $identifier).inputKeyboard(.digits)
                    Stepper("第 \(season) 季", value: $season, in: 0...9999)
                    Stepper("第 1 集对应第 \(offset+1) 集", value: $offset, in: 0...5000)
                    Button("验证并使用此设置") { Task { await apply() } }.disabled(selection == nil)
                } header: {
                    Text("手动匹配")
                } footer: {
                    Text("剧集 ID 是 TMDB 网址中 /tv/ 后的数字。特别篇通常为第 0 季。若下半季从第 13 集开始，将对应集数改成 13。")
                }
                Button("恢复自动匹配") {
                    do { try app.services.setSeries(nil, for: show.id); reload(); dismiss() } catch {
                        notice = readableError(error)
                    }
                }
            }
            .disabled(checking).overlay { if checking { ProgressView() } }
            .navigationTitle("分集剧照").inlineTitle()
            .toolbar { if !checking { CloseButton() } }
            .interactiveDismissDisabled(checking)
            .onAppear {
                if let item = app.services.links[show.id] ?? current?.source {
                    identifier = String(item.series); season = item.season; offset = max(0, item.offset)
                }
            }
            .statusMessage($notice)
        }
    }

    private func apply() async {
        guard let selection, let service = app.services.artwork, !checking else { return }
        checking = true
        defer { checking = false }
        do {
            guard let found = try await service.stills(show, link: selection), !found.images.isEmpty else {
                notice = "这个季号或集数没有可用剧照，请核对后重试。"; return
            }
            try app.services.setSeries(selection, for: show.id)
            reload()
            dismiss()
        } catch { notice = readableError(error) }
    }
}
