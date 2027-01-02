import KazumiCore
import SwiftUI

struct EmbyDetail: View {
    let client: EmbyClient
    let account: EmbyAccount
    let item: EmbyItem
    @State private var detail: EmbyItem?
    @State private var version = ""
    @State private var audio: Int?
    @State private var subtitle: Int?
    @State private var compatible = false
    @State private var session: EmbySession?
    @State private var choice: EmbyChoice?
    @State private var message: String?
    @State private var reload = UUID()

    var body: some View {
        Form {
            if let message {
                Text(message)
                Button("重新获取") { reload = UUID() }
            } else if let detail, let sources = detail.MediaSources,
                      let source = sources.first(where: { $0.id == version }) {
                Picker("媒体版本", selection: $version) {
                    ForEach(Array(sources.enumerated()), id: \.element.id) { index, entry in
                        Text("\(index + 1) · " + (entry.Name ?? entry.Container ?? "视频")).tag(entry.id)
                    }
                }.onChange(of: version) { audio = nil; subtitle = nil }
                tracks(source, type: "Audio", selection: $audio)
                tracks(source, type: "Subtitle", selection: $subtitle)
                Toggle("请求服务器兼容流", isOn: $compatible)
                Text("指定音轨或字幕会请求服务器兼容流，可能需要转码权限。播放时可在播放器内切换可用的内嵌轨道。")
                    .foregroundStyle(.secondary).font(.footnote)
                Button(detail.seconds > 0 ? "从 \(MediaTime.string(detail.seconds)) 继续" : "播放") {
                    let preferences = MediaPreferences()
                    let selected = MediaPreferences(audio: preferences.audio,
                        subtitles: subtitle == -1 ? .off : preferences.subtitles)
                    session = EmbySession(engine: AppleEngine(preferences: selected))
                    choice = EmbyChoice(source: version, audio: audio, subtitle: subtitle, compatible: compatible)
                }
            } else { ProgressView() }
        }
        .navigationTitle(item.Name)
        .task(id: reload) {
            message = nil
            detail = nil
            await session?.waitForStop()
            guard !Task.isCancelled else { return }
            session = nil
            do {
                let value = try await client.detail(account, id: item.id)
                guard let first = value.MediaSources?.first else { message = "没有可播放的视频版本。"; return }
                if value.MediaSources?.contains(where: { $0.id == version }) != true { version = first.id }
                detail = value
            } catch { message = EmbyAccess.explain(error) }
        }
        #if os(iOS)
        .fullScreenCover(item: $choice, onDismiss: { reload = UUID() }, content: player)
        #else
        .sheet(item: $choice, onDismiss: { reload = UUID() }, content: player)
        #endif
    }

    @ViewBuilder private func player(_ option: EmbyChoice) -> some View {
        if let detail, let session {
            EmbyPlayer(client: client, account: account, item: detail, choice: option, session: session)
        }
    }

    private func tracks(_ source: EmbySource, type: String, selection: Binding<Int?>) -> some View {
        Picker(type == "Audio" ? "音轨" : "字幕", selection: selection) {
            Text("默认").tag(nil as Int?)
            if type == "Subtitle" { Text("关闭").tag(Optional(-1)) }
            ForEach((source.MediaStreams ?? []).filter { $0.Type == type }) { track in
                Text(track.label).tag(Optional(track.id))
            }
        }
    }
}
