import KazumiCore
import SwiftUI

struct RoadPicker: View {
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
                    roadHeader(road, at: roadIndex, matches: matches, suggested: suggested)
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

    private func roadHeader(
        _ road: SourceRoad, at roadIndex: Int, matches: [Int]?, suggested: (index: Int, saved: RuleBinding?)?
    ) -> some View {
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
