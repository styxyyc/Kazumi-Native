import KazumiCore
import SwiftUI

struct SourceTitleEditor: View {
    let item: SourceSearch.Result
    let original: String?
    let aliases: [String]
    @State var title: String
    let search: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    private var canSubmit: Bool { !title.trimmed.isEmpty && title.trimmed != item.keyword }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("片名", text: $title)
                        .preserveCase().autocorrectionDisabled()
                        .submitLabel(.search).onSubmit { submit() }
                        .accessibilityIdentifier("sourceTitleField")
                    if let original, original != title.trimmed {
                        Button("使用原名 · " + original) { title = original }
                            .accessibilityIdentifier("useOriginalSourceTitle")
                    }
                    if !aliases.isEmpty {
                        Menu("选择别名") {
                            ForEach(aliases, id: \.self) { alias in
                                Button(alias) { title = alias }
                            }
                        }
                        .accessibilityHint("选中后只填入片名，确认搜索后才发送")
                        .accessibilityIdentifier("chooseSourceAlias")
                    }
                } header: {
                    Text("仅搜索“\(item.provider.name)”")
                } footer: {
                    Text("片名只会发送到这个来源，其他来源的搜索结果会保留。")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("换片名搜索").inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.accessibilityIdentifier("cancelSourceTitle")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("搜索", action: submit).disabled(!canSubmit)
                        .accessibilityIdentifier("submitSourceTitle")
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 240)
        #else
        .presentationDetents([.medium, .large])
        #endif
    }

    private func submit() {
        guard canSubmit else { return }
        dismiss()
        search(title.trimmed)
    }
}
