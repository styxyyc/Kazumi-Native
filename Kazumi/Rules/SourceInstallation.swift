import KazumiCore
import SwiftUI

struct SourceInstallation: View {
    @Environment(AppModel.self) private var app
    let available: [SourceRule]
    let neededSetup: Bool
    @Binding var catalog: Bool
    @Binding var bundled: Bool

    var body: some View {
        #if os(macOS)
        if available.isEmpty || app.ruleSetup.busy || (neededSetup && app.ruleSetup.message != nil) {
            Section {
                RuleInstallAction(compact: !available.isEmpty)
            } footer: {
                Text("从当前仓库添加缺少的规则。可用项将启用，匹配时会向对应站点发送番名。")
            }
        }
        #endif
        if available.isEmpty {
            Section {
                #if os(macOS)
                Button("逐条安装规则", systemImage: "checklist") { catalog = true }
                    .accessibilityIdentifier("browseSourceCatalog")
                #else
                Button("从规则仓库添加", systemImage: "shippingbox") { catalog = true }
                    .accessibilityIdentifier("browseSourceCatalog")
                Button { bundled = true } label: { BundledRulesLabel() }
                    .accessibilityIdentifier("browseBundledRules")
                #endif
                NavigationLink {
                    RuleManager()
                } label: {
                    Label(
                        app.ruleStore.rules.isEmpty ? "导入或创建规则" : "管理已停用的规则", systemImage: "slider.horizontal.3"
                    )
                }.accessibilityIdentifier("manageSources")
            } header: {
                Text("添加视频源")
            } footer: {
                Text("Bangumi 提供番剧资料。请选择你有权使用的视频源，或打开自己的视频。")
            }
        }
    }
}

#if os(macOS)
struct RulePlatformViews: Sendable {
    let install: @MainActor @Sendable (Bool) -> AnyView
    let browser: @MainActor @Sendable (Bool) -> AnyView
}

extension EnvironmentValues {
    @Entry var rulePlatformViews: RulePlatformViews?
}

struct RuleInstallAction: View {
    @Environment(\.rulePlatformViews) private var views
    var compact = false
    var body: some View { views?.install(compact) }
}

struct RuleBrowserDestination: View {
    @Environment(\.rulePlatformViews) private var views
    var returnToSource = false
    var body: some View { views?.browser(returnToSource) }
}
#endif
