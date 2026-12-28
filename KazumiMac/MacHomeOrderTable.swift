import AppKit
import SwiftUI

/// A local table drag keeps the insertion line and edge scrolling native.
struct MacHomeOrderTable: NSViewRepresentable {
    let preferences: HomePreferences
    let rows: [HomeShelf]
    let hidden: Set<HomeShelf>

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        makeTable(using: context.coordinator)
    }

    func makeTable(using coordinator: Coordinator) -> NSScrollView {
        let scroll = NSScrollView(frame: .init(x: 0, y: 0, width: 420, height: 320))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let table = NSTableView(frame: scroll.contentView.bounds)
        table.autoresizingMask = [.width]
        table.headerView = nil
        table.style = .inset
        table.rowHeight = 39
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        let column = NSTableColumn(identifier: .init("home"))
        column.resizingMask = .autoresizingMask
        column.minWidth = 260
        column.width = table.bounds.width
        table.addTableColumn(column)
        table.allowsMultipleSelection = false
        table.allowsColumnReordering = false
        table.allowsEmptySelection = true
        table.setAccessibilityLabel("首页栏目顺序")
        table.registerForDraggedTypes([Coordinator.type])
        table.setDraggingSourceOperationMask(.move, forLocal: true)
        table.setDraggingSourceOperationMask([], forLocal: false)
        table.dataSource = coordinator
        table.delegate = coordinator
        scroll.documentView = table
        coordinator.table = table
        table.reloadData()
        return scroll
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        context.coordinator.update(self)
    }

    @MainActor final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        static let type = NSPasteboard.PasteboardType("app.kazumi.home-shelf")
        private var model: MacHomeOrderTable
        weak var table: NSTableView?
        private var focus: HomeShelf?

        init(_ model: MacHomeOrderTable) { self.model = model }

        func update(_ next: MacHomeOrderTable) {
            let changed = model.rows != next.rows || model.hidden != next.hidden
            model = next
            guard changed, let table else { return }
            table.reloadData()
            if let focus, let index = next.rows.firstIndex(of: focus) {
                table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
                table.scrollRowToVisible(index)
            }
            focus = nil
        }

        func numberOfRows(in tableView: NSTableView) -> Int { model.rows.count }

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
            guard model.rows.indices.contains(row) else { return nil }
            let item = NSPasteboardItem()
            item.setString(model.rows[row].rawValue, forType: Self.type)
            return item
        }

        func source(_ name: String?, gap: Int) -> HomeShelf? {
            guard model.rows == model.preferences.order, (0...model.rows.count).contains(gap),
                  let name, let item = HomeShelf(rawValue: name), let index = model.rows.firstIndex(of: item),
                  gap != index, gap != index + 1 else { return nil }
            return item
        }

        func insertionGap(_ row: Int, operation: NSTableView.DropOperation, y: CGFloat) -> Int {
            guard operation == .on, model.rows.indices.contains(row), let table else { return row }
            return y < table.rect(ofRow: row).midY ? row : row + 1
        }

        func tableView(_ tableView: NSTableView, validateDrop info: any NSDraggingInfo,
                       proposedRow row: Int, proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
            guard info.draggingSource as? NSTableView === tableView else { return [] }
            let y = tableView.convert(info.draggingLocation, from: nil).y
            let gap = insertionGap(row, operation: operation, y: y)
            guard source(info.draggingPasteboard.string(forType: Self.type), gap: gap) != nil else { return [] }
            tableView.setDropRow(gap, dropOperation: .above)
            return .move
        }

        func tableView(_ tableView: NSTableView, acceptDrop info: any NSDraggingInfo, row: Int,
                       dropOperation operation: NSTableView.DropOperation) -> Bool {
            guard info.draggingSource as? NSTableView === tableView else { return false }
            let y = tableView.convert(info.draggingLocation, from: nil).y
            let gap = insertionGap(row, operation: operation, y: y)
            guard let item = source(info.draggingPasteboard.string(forType: Self.type), gap: gap) else { return false }
            return move(item, to: gap)
        }

        func move(_ item: HomeShelf, to gap: Int) -> Bool {
            guard model.preferences.move(item, toGap: gap) else { return false }
            focus = item
            return true
        }

        @objc private func show(_ sender: NSButton) {
            guard let key = sender.identifier?.rawValue, let item = HomeShelf(rawValue: key) else { return }
            model.preferences.setVisible(sender.state == .on, for: item)
        }

        @objc private func shift(_ sender: NSButton) {
            guard let key = sender.identifier?.rawValue, let item = HomeShelf(rawValue: key),
                  let index = model.preferences.order.firstIndex(of: item) else { return }
            _ = move(item, to: index + (sender.tag < 0 ? -1 : 2))
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let item = model.rows[row]
            let visible = !model.hidden.contains(item)
            let grip = NSImageView(image: NSImage(systemSymbolName: "line.3.horizontal",
                                                 accessibilityDescription: "拖动排序")!)
            grip.contentTintColor = .secondaryLabelColor
            let label = NSTextField(labelWithString: item.title)
            label.font = .systemFont(ofSize: 14, weight: .medium)
            label.textColor = visible ? .labelColor : .secondaryLabelColor
            label.setContentHuggingPriority(.defaultLow, for: .horizontal)
            let toggle = NSButton(checkboxWithTitle: "", target: self, action: #selector(show(_:)))
            toggle.state = visible ? .on : .off
            toggle.identifier = .init(item.rawValue)
            toggle.setAccessibilityLabel("显示" + item.title)
            toggle.setAccessibilityIdentifier("homeRow-" + item.rawValue)

            func arrow(_ up: Bool) -> NSButton {
                let hint = (up ? "上移" : "下移") + item.title
                let image = NSImage(systemSymbolName: up ? "chevron.up" : "chevron.down",
                                    accessibilityDescription: hint)!
                let button = NSButton(image: image, target: self, action: #selector(shift(_:)))
                button.identifier = .init(item.rawValue)
                button.tag = up ? -1 : 1
                button.bezelStyle = .accessoryBarAction
                button.isBordered = false
                button.widthAnchor.constraint(equalToConstant: 26).isActive = true
                button.isEnabled = up ? row > 0 : row + 1 < model.rows.count
                button.toolTip = hint
                button.setAccessibilityLabel(hint)
                return button
            }

            let stack = Row(views: [grip, label, arrow(true), arrow(false), toggle])
            stack.alignment = .centerY
            stack.spacing = 9
            stack.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 10)
            return stack
        }
    }

    /// Pass clicks on the title, grip and whitespace through to the table.
    private final class Row: NSStackView {
        override func hitTest(_ point: NSPoint) -> NSView? {
            let hit = super.hitTest(point)
            return hit is NSButton ? hit : nil
        }
    }
}
