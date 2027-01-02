import KazumiCore
import SwiftUI

struct DetailSynopsis: View {
    @Environment(\.kazumiTint) private var theme
    let show: Show
    let wide: Bool
    let desktop: Bool
    @Binding var expanded: Bool

    var body: some View {
        if !show.summary.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                if desktop && wide {
                    Text("简介").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                }
                Button {
                    withAnimation(.snappy) { expanded.toggle() }
                } label: {
                    let layout =
                        wide && !desktop
                        ? AnyLayout(HStackLayout(alignment: .lastTextBaseline, spacing: 16))
                        : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                    layout {
                        Text(show.summary).lineLimit(expanded ? nil : (desktop && wide ? 5 : (wide ? 2 : 3))).font(
                            desktop && wide ? .body : .subheadline
                        )
                        .lineSpacing(4).multilineTextAlignment(.leading)
                        if show.summary.count > 60 {
                            Text(expanded ? "收起" : "展开简介").foregroundStyle(theme).font(.footnote.bold())
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain)
                if expanded {
                    Text(
                        [
                            show.studio, show.date.nonEmpty, show.rank.flatMap { $0 > 0 ? "排名 #\($0)" : nil },
                            show.votes.map { "\($0) 人评分" },
                        ]
                        .compactMap { $0 }.joined(separator: "  ·  ")
                    )
                    .font(.footnote).foregroundStyle(.secondary)
                    if !show.tags.isEmpty {
                        Text(show.tags.prefix(8).joined(separator: "  ·  ")).font(.footnote).foregroundStyle(
                            .secondary)
                    }
                }
            }
        }
    }
}
