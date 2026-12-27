import AVKit
import KazumiCore
import SwiftUI

struct PlaybackDiagnostics: View {
    @State private var engine = AppleEngine()
    @State private var pageVerified = false
    @State private var checkedSeek = false
    @State private var message: String?

    var body: some View {
        List {
            Section {
                VideoPlayer(player: engine.player)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .listRowInsets(EdgeInsets())
            } footer: {
                Text("《暮色湖畔》是随应用提供的原创静音测试片。")
            }
            Section("设备自检") {
                row("网页媒体地址", pageVerified)
                row("H.264 解码", engine.ready && engine.videoSize.width > 0)
                row("跳转到 10 秒", checkedSeek)
                LabeledContent(
                    "播放时间", value: MediaTime.string(engine.position) + " / " + MediaTime.string(engine.duration)
                )
                .monospacedDigit()
                if let message = message ?? engine.problem { Text(message).foregroundStyle(.red) }
            }
            Button("重新测试") { Task { await check() } }
        }
        .navigationTitle("播放诊断")
        .task { await check() }
        .onChange(of: engine.position) { _, position in
            if position > 10.5 && engine.playing { checkedSeek = true }
        }
        .onDisappear { engine.stop() }
    }

    private func row(_ name: String, _ ok: Bool) -> some View {
        LabeledContent(name) {
            if ok { Label("通过", systemImage: "checkmark.circle.fill").foregroundStyle(.green) } else { Text("待验证") }
        }
    }

    private func check() async {
        checkedSeek = false; pageVerified = false; message = nil
        guard let url = Bundle.main.url(forResource: "Dusk", withExtension: "mp4") else {
            message = "找不到测试片。"; return
        }
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-fixtureHLS"),
            let local = URL(string: "http://127.0.0.1:18374/Dusk.m3u8")
        {
            engine.load(local, userAgent: "KazumiNative-Fixture/1.0", resumeAt: 10)
        } else {
            engine.load(url, resumeAt: 10)
        }
        #else
        engine.load(url, resumeAt: 10)
        #endif
        do {
            let address = try WebAddress.checked("https://example.org/test/")
            let html = #"<video preload="none"><source src="scene.mp4" type="video/mp4"></video>"#
            let result = try await PageResolver().resolve(address, html: html)
            pageVerified = result.absoluteString == "https://example.org/test/scene.mp4"
        } catch { if !Task.isCancelled { message = readableError(error) } }
    }
}
