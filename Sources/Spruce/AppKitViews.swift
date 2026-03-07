import AppKit
import SwiftUI

struct SidebarOutlineView: NSViewRepresentable {
    @ObservedObject var model: ExplorerModel

    func makeCoordinator() -> SidebarCoordinator {
        SidebarCoordinator(model: model)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let outlineView = NSOutlineView()
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        column.title = "Folders"
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        outlineView.style = .sourceList
        outlineView.headerView = nil
        outlineView.rowSizeStyle = .default
        outlineView.focusRingType = .none
        outlineView.delegate = context.coordinator
        outlineView.dataSource = context.coordinator

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.documentView = outlineView

        context.coordinator.outlineView = outlineView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.model = model
        context.coordinator.beginProgrammaticUpdate()
        defer { context.coordinator.endProgrammaticUpdate() }
        context.coordinator.outlineView?.reloadData()
        context.coordinator.restoreExpansion()
        context.coordinator.selectCurrentPath()
        context.coordinator.revealCurrentPathIfNeeded()
    }
}

@MainActor
final class SidebarCoordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
    var model: ExplorerModel
    weak var outlineView: NSOutlineView?
    private var isApplyingSelection = false
    private var isProgrammaticTreeUpdate = false
    private var lastHandledRevealRequest = UUID()

    init(model: ExplorerModel) {
        self.model = model
    }

    func beginProgrammaticUpdate() {
        isProgrammaticTreeUpdate = true
    }

    func endProgrammaticUpdate() {
        isProgrammaticTreeUpdate = false
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        let node = item as? FolderNode ?? model.rootNode
        return node.children.count
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let node = item as? FolderNode else {
            return false
        }

        return node.accessState != .unavailable
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        let node = item as? FolderNode ?? model.rootNode
        return node.children[index]
    }

    func outlineViewItemWillExpand(_ notification: Notification) {
        if isProgrammaticTreeUpdate {
            return
        }

        guard let node = notification.userInfo?["NSObject"] as? FolderNode else {
            return
        }

        let didLoadChildren = model.loadChildren(of: node)

        if didLoadChildren {
            outlineView?.reloadItem(node, reloadChildren: true)
        }

        model.setExpanded(true, for: node.url)
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
        if isProgrammaticTreeUpdate {
            return
        }

        guard let node = notification.userInfo?["NSObject"] as? FolderNode else {
            return
        }

        model.setExpanded(false, for: node.url)
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        if isApplyingSelection || isProgrammaticTreeUpdate {
            return
        }

        guard let outlineView,
              outlineView.selectedRow >= 0,
              let node = outlineView.item(atRow: outlineView.selectedRow) as? FolderNode else {
            return
        }

        model.selectTreeNode(node.url)
    }

    func outlineView(
        _ outlineView: NSOutlineView,
        viewFor tableColumn: NSTableColumn?,
        item: Any
    ) -> NSView? {
        guard let node = item as? FolderNode else {
            return nil
        }

        let identifier = NSUserInterfaceItemIdentifier("SidebarCell")
        let cell = outlineView.makeView(withIdentifier: identifier, owner: nil) as? NSTableCellView ?? {
            let cell = NSTableCellView()
            cell.identifier = identifier

            let imageView = NSImageView(frame: NSRect(x: 4, y: 2, width: 16, height: 16))
            imageView.imageScaling = .scaleProportionallyDown
            cell.imageView = imageView
            cell.addSubview(imageView)

            let textField = NSTextField(labelWithString: "")
            textField.frame = NSRect(x: 26, y: 0, width: 260, height: 20)
            textField.lineBreakMode = .byTruncatingMiddle
            cell.textField = textField
            cell.addSubview(textField)

            return cell
        }()

        cell.textField?.stringValue = node.displayName
        cell.textField?.textColor = node.accessState == .restricted ? .secondaryLabelColor : .labelColor

        let symbolName = node.accessState == .restricted ? "lock.fill" : "folder.fill"
        cell.imageView?.image = NSImage(
            systemSymbolName: symbolName,
            accessibilityDescription: node.displayName
        )
        cell.imageView?.contentTintColor = node.accessState == .restricted ? .secondaryLabelColor : .controlAccentColor

        return cell
    }

    func restoreExpansion() {
        guard let outlineView else {
            return
        }

        if !outlineView.isItemExpanded(model.rootNode) {
            outlineView.expandItem(model.rootNode)
        }

        expandChildren(of: model.rootNode, in: outlineView)
    }

    func selectCurrentPath() {
        guard let outlineView, let targetPath = model.selectedTreePath else {
            return
        }

        let row = row(for: targetPath, in: outlineView)
        guard row >= 0 else {
            return
        }

        if outlineView.selectedRow != row {
            isApplyingSelection = true
            outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            isApplyingSelection = false
        }
    }

    func revealCurrentPathIfNeeded() {
        guard let outlineView else {
            return
        }

        let revealRequest = model.sidebarRevealRequest
        guard revealRequest != lastHandledRevealRequest else {
            return
        }

        lastHandledRevealRequest = revealRequest

        guard let targetPath = model.selectedTreePath else {
            return
        }

        let row = row(for: targetPath, in: outlineView)
        guard row >= 0 else {
            return
        }

        centerRow(row, in: outlineView)
    }

    private func expandChildren(of node: FolderNode, in outlineView: NSOutlineView) {
        guard model.expandedPaths.contains(node.url.path) else {
            return
        }

        if model.loadChildren(of: node) {
            outlineView.reloadItem(node, reloadChildren: true)
        }

        if !outlineView.isItemExpanded(node) {
            outlineView.expandItem(node)
        }

        for child in node.children where model.expandedPaths.contains(child.url.path) {
            expandChildren(of: child, in: outlineView)
        }
    }

    private func row(for path: String, in outlineView: NSOutlineView) -> Int {
        for row in 0..<outlineView.numberOfRows {
            guard let node = outlineView.item(atRow: row) as? FolderNode else {
                continue
            }

            if node.url.path == path {
                return row
            }
        }

        return -1
    }

    private func centerRow(_ row: Int, in outlineView: NSOutlineView) {
        guard let scrollView = outlineView.enclosingScrollView else {
            outlineView.scrollRowToVisible(row)
            return
        }

        let rowRect = outlineView.rect(ofRow: row)
        guard !rowRect.isEmpty else {
            return
        }

        let contentView = scrollView.contentView
        let visibleRect = contentView.documentVisibleRect
        let targetY = rowRect.midY - (visibleRect.height / 2)
        let maxY = max(0, outlineView.bounds.height - visibleRect.height)
        let clampedY = min(max(targetY, 0), maxY)

        contentView.scroll(to: NSPoint(x: visibleRect.origin.x, y: clampedY))
        scrollView.reflectScrolledClipView(contentView)
    }
}

@MainActor
final class ToolbarFilterFocusController {
    static let shared = ToolbarFilterFocusController()

    weak var searchField: NSSearchField?

    func register(_ searchField: NSSearchField) {
        self.searchField = searchField
    }

    func unregister(_ searchField: NSSearchField) {
        guard self.searchField === searchField else {
            return
        }

        self.searchField = nil
    }

    @discardableResult
    func focusCurrentField() -> Bool {
        guard let searchField,
              let window = searchField.window else {
            return false
        }

        window.makeFirstResponder(searchField)
        searchField.selectText(nil)
        return true
    }
}

struct ToolbarFilterField: NSViewRepresentable {
    @Binding var text: String
    let focusRequest: UUID

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, focusRequest: focusRequest)
    }

    func makeNSView(context: Context) -> NSSearchField {
        let searchField = NSSearchField(frame: NSRect(x: 0, y: 0, width: 260, height: 0))
        searchField.delegate = context.coordinator
        searchField.placeholderString = "Filter current folder"
        searchField.sendsSearchStringImmediately = true
        searchField.stringValue = text
        ToolbarFilterFocusController.shared.register(searchField)
        return searchField
    }

    func updateNSView(_ searchField: NSSearchField, context: Context) {
        context.coordinator.text = $text
        ToolbarFilterFocusController.shared.register(searchField)

        if searchField.stringValue != text {
            searchField.stringValue = text
        }

        context.coordinator.focusIfNeeded(searchField, for: focusRequest)
    }

    static func dismantleNSView(_ searchField: NSSearchField, coordinator: Coordinator) {
        ToolbarFilterFocusController.shared.unregister(searchField)
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>
        private var lastHandledFocusRequest: UUID

        init(text: Binding<String>, focusRequest: UUID) {
            self.text = text
            self.lastHandledFocusRequest = focusRequest
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let searchField = notification.object as? NSSearchField else {
                return
            }

            if text.wrappedValue != searchField.stringValue {
                text.wrappedValue = searchField.stringValue
            }
        }

        func focusIfNeeded(_ searchField: NSSearchField, for request: UUID) {
            guard request != lastHandledFocusRequest else {
                return
            }

            lastHandledFocusRequest = request

            DispatchQueue.main.async {
                guard searchField.window != nil else {
                    return
                }

                searchField.window?.makeFirstResponder(searchField)
                searchField.selectText(nil)
            }
        }
    }
}

struct FileTableView: NSViewRepresentable {
    @ObservedObject var model: ExplorerModel

    func makeCoordinator() -> FileTableCoordinator {
        FileTableCoordinator(model: model)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let tableView = NSTableView()
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = true
        tableView.focusRingType = .none
        tableView.rowSizeStyle = .default
        tableView.delegate = context.coordinator
        tableView.dataSource = context.coordinator
        tableView.target = context.coordinator
        tableView.doubleAction = #selector(FileTableCoordinator.handleDoubleClick(_:))

        let nameColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(FileSortColumn.name.rawValue))
        nameColumn.title = "Name"
        nameColumn.width = 280
        nameColumn.sortDescriptorPrototype = NSSortDescriptor(
            key: FileSortColumn.name.rawValue,
            ascending: true,
            selector: #selector(NSString.localizedStandardCompare(_:))
        )
        tableView.addTableColumn(nameColumn)

        let dateColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(FileSortColumn.modifiedAt.rawValue))
        dateColumn.title = "Date Modified"
        dateColumn.width = 170
        dateColumn.sortDescriptorPrototype = NSSortDescriptor(
            key: FileSortColumn.modifiedAt.rawValue,
            ascending: false
        )
        tableView.addTableColumn(dateColumn)

        let kindColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(FileSortColumn.kind.rawValue))
        kindColumn.title = "Type"
        kindColumn.width = 160
        kindColumn.sortDescriptorPrototype = NSSortDescriptor(
            key: FileSortColumn.kind.rawValue,
            ascending: true,
            selector: #selector(NSString.localizedStandardCompare(_:))
        )
        tableView.addTableColumn(kindColumn)

        let sizeColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(FileSortColumn.size.rawValue))
        sizeColumn.title = "Size"
        sizeColumn.width = 100
        sizeColumn.sortDescriptorPrototype = NSSortDescriptor(
            key: FileSortColumn.size.rawValue,
            ascending: false
        )
        tableView.addTableColumn(sizeColumn)

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.documentView = tableView
        scrollView.drawsBackground = false

        context.coordinator.tableView = tableView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.model = model
        context.coordinator.reloadDataIfNeeded()
        context.coordinator.applySelection()
        context.coordinator.applySortDescriptor()
    }
}

@MainActor
final class FileTableCoordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()
    private static let workspace = NSWorkspace.shared

    var model: ExplorerModel
    weak var tableView: NSTableView?
    private var isApplyingSelection = false
    private var isApplyingSortDescriptor = false
    private var renderedItemPaths: [String] = []

    init(model: ExplorerModel) {
        self.model = model
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        model.displayedItems.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = model.displayedItems[row]
        let identifier = tableColumn?.identifier ?? NSUserInterfaceItemIdentifier("cell")
        let cell = tableView.makeView(withIdentifier: identifier, owner: nil) as? NSTableCellView ?? makeCell(for: identifier)

        switch tableColumn?.identifier.rawValue {
        case FileSortColumn.name.rawValue:
            cell.textField?.stringValue = item.name
            let icon = Self.workspace.icon(forFile: item.url.path)
            icon.size = NSSize(width: 16, height: 16)
            cell.imageView?.image = icon
        case FileSortColumn.modifiedAt.rawValue:
            if let date = item.modifiedAt {
                cell.textField?.stringValue = Self.dateFormatter.string(from: date)
            } else {
                cell.textField?.stringValue = "—"
            }
        case FileSortColumn.kind.rawValue:
            cell.textField?.stringValue = item.kind
        case FileSortColumn.size.rawValue:
            if item.isDirectory {
                cell.textField?.stringValue = "—"
            } else if let size = item.size {
                cell.textField?.stringValue = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
            } else {
                cell.textField?.stringValue = "—"
            }
        default:
            cell.textField?.stringValue = ""
        }

        return cell
    }

    private func makeCell(for identifier: NSUserInterfaceItemIdentifier) -> NSTableCellView {
        let cell = NSTableCellView()
        cell.identifier = identifier

        if identifier.rawValue == FileSortColumn.name.rawValue {
            let imageView = NSImageView()
            imageView.translatesAutoresizingMaskIntoConstraints = false
            imageView.imageScaling = .scaleProportionallyDown
            cell.imageView = imageView
            cell.addSubview(imageView)

            let textField = makeTextField()
            cell.textField = textField
            cell.addSubview(textField)

            NSLayoutConstraint.activate([
                imageView.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
                imageView.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                imageView.widthAnchor.constraint(equalToConstant: 16),
                imageView.heightAnchor.constraint(equalToConstant: 16),
                textField.leadingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: 6),
                textField.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
                textField.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
        } else {
            let textField = makeTextField()
            cell.textField = textField
            cell.addSubview(textField)

            NSLayoutConstraint.activate([
                textField.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
                textField.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
                textField.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
        }

        return cell
    }

    private func makeTextField() -> NSTextField {
        let textField = NSTextField(labelWithString: "")
        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.lineBreakMode = .byTruncatingMiddle
        textField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return textField
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if isApplyingSelection {
            return
        }

        guard let tableView else {
            return
        }

        model.selectItems(at: tableView.selectedRowIndexes)
    }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        if isApplyingSortDescriptor {
            return
        }

        guard let descriptor = tableView.sortDescriptors.first,
              let key = descriptor.key,
              let column = FileSortColumn(rawValue: key) else {
            return
        }

        model.updateSort(column: column, ascending: descriptor.ascending)
    }

    @objc
    func handleDoubleClick(_ sender: Any?) {
        _ = sender

        guard let tableView else {
            return
        }

        let row = tableView.clickedRow

        guard row >= 0, model.displayedItems.indices.contains(row) else {
            return
        }

        model.open(item: model.displayedItems[row])
    }

    func reloadDataIfNeeded() {
        guard let tableView else {
            return
        }

        let itemPaths = model.displayedItems.map(\.url.path)

        if renderedItemPaths != itemPaths {
            renderedItemPaths = itemPaths
            tableView.reloadData()
        }
    }

    func applySelection() {
        guard let tableView else {
            return
        }

        let indexes = IndexSet(
            model.displayedItems.enumerated().compactMap { index, item in
                model.selectedItemPaths.contains(item.url.path) ? index : nil
            }
        )

        if tableView.selectedRowIndexes != indexes {
            isApplyingSelection = true
            tableView.selectRowIndexes(indexes, byExtendingSelection: false)
            isApplyingSelection = false
        }
    }

    func applySortDescriptor() {
        guard let tableView else {
            return
        }

        let descriptor = NSSortDescriptor(
            key: model.sortColumn.rawValue,
            ascending: model.sortAscending
        )

        if tableView.sortDescriptors != [descriptor] {
            isApplyingSortDescriptor = true
            tableView.sortDescriptors = [descriptor]
            isApplyingSortDescriptor = false
        }
    }
}
