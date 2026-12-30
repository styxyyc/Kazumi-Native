import KazumiCore
import SwiftUI

struct TimingEditor: View {
    let show: Show
    var position: Double?
    var duration: Double?
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var intro = 0
    @State private var outro = 0
    @State private var initialized = false

    private var valid: Bool {
        guard let duration else { return true }
        return EpisodeTiming.limitsFit(duration: duration, intro: intro, outro: outro)
    }

    var body: some View {
        Form {
            Section {
                if let position, let duration {
                    LabeledContent("当前进度", value: MediaTime.string(position) + " / " + MediaTime.string(duration))
                        .monospacedDigit()
                }
                timing("片头", seconds: $intro)
                if let position {
                    setHere(
                        "片头到这里结束", symbol: "forward.end", seconds: $intro, offset: position, id: "useCurrentIntro")
                }
            } header: {
                Text(show.title).textCase(nil)
            }
            Section {
                timing("片尾", seconds: $outro)
                if let position, let duration {
                    setHere(
                        "片尾从这里开始", symbol: "backward.end", seconds: $outro, offset: duration - position,
                        id: "useCurrentOutro")
                }
            } footer: {
                if valid {
                    Text("设置对这部作品的各集生效。续播会保留原进度。跳过片尾需要开启自动连播，并且有紧接的下一集。")
                } else {
                    Text("片头和片尾过长，请为本集保留超过 5 秒的正片。").foregroundStyle(.red)
                }
            }
            if intro > 0 || outro > 0 {
                Button("还原为零") {
                    intro = 0; outro = 0
                }
                .accessibilityIdentifier("clearTiming")
            }
        }
        .navigationTitle("片头片尾").inlineTitle()
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") {
                    app.edit(show) {
                        $0.intro = intro; $0.outro = outro
                    }
                    dismiss()
                }
                .disabled(!valid)
                .accessibilityIdentifier("saveTiming")
            }
        }
        .onAppear {
            guard !initialized else { return }
            initialized = true
            intro = app.library.entries[show.id]?.intro ?? 0
            outro = app.library.entries[show.id]?.outro ?? 0
        }
    }

    private func timing(_ title: String, seconds: Binding<Int>) -> some View {
        LabeledContent(title) {
            HStack(spacing: 16) {
                Menu {
                    ForEach([0, 15, 30, 45, 60, 90, 120, 180], id: \.self) { value in
                        Button {
                            seconds.wrappedValue = value
                        } label: {
                            let text = value == 0 ? "不跳过" : MediaTime.string(Double(value))
                            if seconds.wrappedValue == value {
                                Label(text, systemImage: "checkmark")
                            } else {
                                Text(text)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(MediaTime.string(Double(seconds.wrappedValue))).monospacedDigit()
                        Image(systemName: "chevron.up.chevron.down").font(.caption)
                    }.frame(minHeight: 44)
                }
                .accessibilityLabel(title + "预设时长")
                .accessibilityValue("\(seconds.wrappedValue) 秒")
                Stepper(title + "时长", value: seconds, in: 0...3600)
                    .labelsHidden().accessibilityValue("\(seconds.wrappedValue) 秒")
            }
        }
    }

    private func setHere(
        _ title: String, symbol: String, seconds: Binding<Int>, offset: Double, id: String
    ) -> some View {
        let allowed = offset.isFinite && (1...3600).contains(offset.rounded())
        return Button(title, systemImage: symbol) {
            if allowed { seconds.wrappedValue = Int(offset.rounded()) }
        }.disabled(!allowed).accessibilityIdentifier(id)
    }
}
struct UpNextPrompt: View {
    let session: PlaybackSession
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        if let seconds = session.upcomingSeconds, let next = session.nextNumber {
            let running = seconds > 0 && session.engine.playing
            let label = session.queue.request.episodeLabel(next)
            let title = (running ? "\(seconds) 秒后播放" : "播放") + label
            let layout =
                size.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                Button {
                    session.declineNext()
                } label: {
                    Text("取消").frame(minHeight: 34)
                }
                .accessibilityLabel("取消本次连播")
                .accessibilityIdentifier("cancelUpcoming")
                Button {
                    session.playNextNow()
                } label: {
                    Label(title, systemImage: "forward.end.fill")
                        .monospacedDigit().frame(minHeight: 34)
                }
                .accessibilityLabel("立即播放" + label)
                .accessibilityValue(running ? "\(seconds) 秒后自动播放" : "已暂停")
                .accessibilityIdentifier("playNextNow")
            }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(.glass)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.bottom, 8)
        }
    }
}
