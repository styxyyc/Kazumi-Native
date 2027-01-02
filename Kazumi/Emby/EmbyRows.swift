import KazumiCore
import SwiftUI

struct EmbyRows: View {
    let client: EmbyClient
    let account: EmbyAccount
    var parent: EmbyItem?
    var resume = false
    @State private var listing = EmbyListing()
    @State private var draft = ""

    var body: some View {
        List {
            if parent == nil && !resume { searchBar }
            ForEach(listing.page?.items ?? []) { item in
                NavigationLink {
                    if item.folder {
                        EmbyRows(client: client, account: account, parent: item)
                    } else {
                        EmbyDetail(client: client, account: account, item: item)
                    }
                } label: {
                    VStack(alignment: .leading) {
                        if let series = item.SeriesName { Text(series).font(.caption).foregroundStyle(.secondary) }
                        Text((item.IndexNumber.map { "\($0) · " } ?? "") + item.Name)
                        if item.seconds > 0 { Text("上次看到 \(Int(item.seconds)) 秒").font(.caption) }
                    }
                }
            }
            if listing.pending != nil {
                ProgressView()
            } else {
                if let failure = listing.failure {
                    Text(EmbyAccess.explain(failure))
                } else if listing.page?.items.isEmpty == true && listing.page?.nextOffset == nil {
                    Text(listing.term == nil ? "暂无内容" : "没有找到电影或剧集")
                }
                if listing.page?.nextOffset != nil {
                    Button("加载更多") { listing.more() }
                }
                Button("刷新") { listing.refresh() }
            }
        }
        .navigationTitle(parent?.Name ?? (resume ? "继续观看" : "媒体库"))
        .onAppear {
            if resume && listing.pending == nil { listing.refresh() }
        }
        .task(id: listing.pending?.id) {
            guard let request = listing.pending else { return }
            do {
                let page = try await client.list(account, parent: parent?.id, resume: resume,
                                                 offset: request.offset, search: request.term)
                try Task.checkCancellation()
                listing.finish(request, result: .success(page))
            } catch {
                guard !Task.isCancelled else { return }
                listing.finish(request, result: .failure(error as? EmbyFailure ?? .network))
            }
        }
    }

    private var searchBar: some View {
        Section {
            HStack {
                TextField("搜索电影或剧集", text: $draft)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit { listing.submit(draft) }
                    .onChange(of: draft) { _, value in
                        if value.isEmpty { listing.clear() }
                    }
                Button("搜索") { listing.submit(draft) }
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if !draft.isEmpty || listing.term != nil {
                    Button("清空") {
                        draft = ""
                        listing.clear()
                    }
                }
            }
            .buttonStyle(.borderless)
        } footer: {
            if listing.term != nil { Text("当前显示上次提交的服务器搜索结果") }
        }
    }
}
