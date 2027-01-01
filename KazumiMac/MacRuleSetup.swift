import KazumiCore
import SwiftUI

struct MacInstallRulesButton: View {
    @Environment(AppModel.self) private var app
    @AppStorage("ruleRepository") private var source = ""
    @State private var customSource: String?
    @State private var pending: RuleSetup.Preview?
    var compact = false

    var body: some View {
        let setup = app.ruleSetup
        let installer = setup.installer
        VStack(alignment: .leading, spacing: 8) {
            if setup.busy {
                HStack {
                    if let active = installer.active {
                        Text("安装中 \(installer.processed)/\(active.items.count)").monospacedDigit()
                    } else {
                        Text("读取规则索引…")
                    }
                    Spacer(minLength: 4)
                    Button("取消") { setup.cancel() }.buttonStyle(.borderless).disabled(installer.cancelling)
                }
                if let active = installer.active {
                    ProgressView(value: Double(installer.processed), total: Double(active.items.count))
                }
            } else {
                if let message = setup.message {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        ViewThatFits(in: .horizontal) {
                            Text(message).fixedSize()
                            Text(message.replacingOccurrences(of: "，", with: "\n"))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Button {
                            setup.dismiss()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 14)).foregroundStyle(.secondary)
                                .frame(width: 24, height: 24).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("关闭安装结果").help("关闭安装结果")
                    }
                }
                if app.ruleStore.rules.isEmpty && (source.trimmed.isEmpty || source == RuleRepository.official) {
                    RuleSourceMenu(compact: true)
                        .font(.caption).disabled(setup.catalog.busy || pending != nil)
                        .help("只为默认公开规则仓库选路。安装前请确认索引来源。")
                    if !compact || setup.canRetry {
                        Text("可选 GitHub Raw、GitCode、jsDelivr、gh-proxy 或 ghfast。")
                            .foregroundStyle(.secondary).font(.caption)
                    }
                }
                if !compact || app.ruleStore.rules.isEmpty || (setup.message != nil && setup.canRetry) {
                    Button {
                        if source.trimmed.isEmpty || source == RuleRepository.official {
                            setup.install(source: "", store: app.ruleStore, preview: { pending = $0 })
                        } else {
                            customSource = source
                        }
                    } label: {
                        Label(
                            setup.message != nil && setup.canRetry ? "重试安装" : "一键安装规则",
                            systemImage: "arrow.down.circle"
                        )
                        .frame(maxWidth: .infinity, minHeight: 24)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(app.ruleStore.loadError != nil || setup.catalog.busy)
                    .help("从当前仓库安装缺少的规则。保留已安装项，启用后匹配番名会访问相应站点。")
                    .accessibilityIdentifier("macInstallRules")
                }
            }
        }
        .onChange(of: app.network.ruleMode) { _, _ in pending = nil }
        .onChange(of: source) { _, _ in
            pending = nil
            customSource = nil
            setup.dismiss()
        }
        .alert(
            "确认仓库来源",
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            presenting: pending
        ) { request in
            Button("取消", role: .cancel) {}
            Button("确认安装") { setup.confirm(request, store: app.ruleStore) }
        } message: { request in
            Text(request.plan.preview(repository: "KazumiRules", mode: app.network.ruleMode))
        }
        .alert(
            "从自定义仓库安装？",
            isPresented: Binding(
                get: { customSource != nil }, set: { if !$0 { customSource = nil } }
            ), presenting: customSource
        ) { address in
            Button("取消", role: .cancel) {}
            Button("安装缺少的规则") {
                if address == source { setup.install(source: address, store: app.ruleStore) }
            }
        } message: { address in
            let bookmarks = app.ruleStore.bookmarks
            Text("来自“\(bookmarks.label(bookmarks.origin(for: address)))”。只添加缺少的规则，可用项会启用。请确认你信任此来源。")
        }
    }
}
