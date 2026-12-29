import KazumiCore
import SwiftUI

struct RuleBookmarkSheet: View {
    let bookmarks: RuleBookmarks
    let source: String
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var name = ""
    @State private var newName = ""
    @State private var renaming: RuleBookmarks.Entry?
    @State private var removing: RuleBookmarks.Entry?
    @State private var switching: RuleBookmarks.Entry?
    @State private var error: String?

    private var current: RuleOrigin? { bookmarks.origin(for: source) }
    private var unsaved: Bool {
        current != .official && !bookmarks.entries.contains { $0.id == current }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if unsaved {
                        Label(bookmarks.label(current), systemImage: "checkmark.circle.fill")
                        Button("记住当前仓库") { rememberCurrent() }
                    }
                    row(.official)
                    ForEach(bookmarks.entries) { item in row(item) }
                } footer: {
                    Text("只加载选中的仓库。移除书签不会切换当前仓库，也不会删除已装规则。")
                }
                Section {
                    TextField("简称（选填）", text: $name)
                    TextField("HTTPS 仓库根地址", text: $address)
                        .autocorrectionDisabled().preserveCase().inputKeyboard(.url)
                    Button("保存到本机") {
                        do {
                            try bookmarks.remember(address, name: name)
                            name = ""
                            address = ""
                        } catch { self.error = readableError(error) }
                    }
                    .disabled(address.trimmed.isEmpty)
                } header: {
                    Text("添加仓库")
                } footer: {
                    Text("填写提供 index.json 的目录，不含账号、查询参数或片段。保存不会连接仓库。")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("管理规则仓库")
            .inlineTitle()
            .toolbar { CloseButton() }
            .alert(
                "重命名仓库", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }),
                presenting: renaming
            ) { item in
                TextField("简称（选填）", text: $newName)
                Button("取消", role: .cancel) {}
                Button("保存") {
                    do { try bookmarks.rename(item, to: newName) } catch { self.error = readableError(error) }
                }
            }
            .alert(
                "移除仓库书签？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                presenting: removing
            ) { item in
                Button("取消", role: .cancel) {}
                Button("移除书签", role: .destructive) {
                    do { try bookmarks.remove(item) } catch { self.error = readableError(error) }
                }
            } message: { item in
                Text("仅从列表移除“\(bookmarks.label(item.id))”。当前仓库和已装规则保持不变。")
            }
            .alert(
                "切换并加载仓库？", isPresented: Binding(get: { switching != nil }, set: { if !$0 { switching = nil } }),
                presenting: switching
            ) { item in
                Button("取消", role: .cancel) {}
                Button("记住当前仓库并切换") { rememberCurrent(then: item) }
                Button("仅切换", role: .destructive) { select(item) }
            } message: { item in
                Text("将加载“\(bookmarks.label(item.id))”。当前地址未保存到列表，仅切换后需要重新输入才能找回。")
            }
            .statusMessage($error)
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 360)
        #endif
    }

    private func row(_ item: RuleBookmarks.Entry) -> some View {
        let title = bookmarks.label(item.id)
        return HStack {
            if item.id == current {
                Label(title, systemImage: "checkmark.circle.fill")
                    .accessibilityValue("当前仓库")
            } else {
                Text(title)
                Spacer()
                Button("切换并加载") {
                    if unsaved { switching = item } else { select(item) }
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("切换并加载 " + title)
            }
            if item.id != .official {
                if item.id == current { Spacer() }
                Menu {
                    Button("重命名", systemImage: "pencil") {
                        newName = item.name
                        renaming = item
                    }
                    Button("移除书签", systemImage: "bookmark.slash", role: .destructive) { removing = item }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("管理 " + title)
            }
        }
    }

    private func rememberCurrent(then target: RuleBookmarks.Entry? = nil) {
        do {
            try bookmarks.remember(source, name: "")
            if let target { select(target) }
        } catch { self.error = readableError(error) }
    }

    private func select(_ item: RuleBookmarks.Entry) {
        bookmarks.select(item)
        dismiss()
    }
}
