import AppKit
import SwiftUI

private enum DraggingFileURLReader {
    static func urls(from pasteboard: NSPasteboard) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true,
        ]

        guard let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] else {
            return []
        }

        return urls.map(\.standardizedFileURL)
    }
}

final class WindowTitleObserverView: NSView {
    var onUpdateWindow: ((NSWindow?) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        DispatchQueue.main.async { [weak self] in
            self?.onUpdateWindow?(self?.window)
        }
    }

    func updateWindow() {
        DispatchQueue.main.async { [weak self] in
            self?.onUpdateWindow?(self?.window)
        }
    }
}

struct WindowTitleObserver: NSViewRepresentable {
    let title: String

    func makeNSView(context: Context) -> WindowTitleObserverView {
        let view = WindowTitleObserverView()
        view.onUpdateWindow = { window in
            guard let window, window.title != title else {
                return
            }

            window.title = title
        }
        return view
    }

    func updateNSView(_ nsView: WindowTitleObserverView, context: Context) {
        nsView.onUpdateWindow = { window in
            guard let window, window.title != title else {
                return
            }

            window.title = title
        }
        nsView.updateWindow()
    }
}

@MainActor
final class SidebarFocusController {
    static let shared = SidebarFocusController()

    weak var outlineView: NSOutlineView?

    func register(_ outlineView: NSOutlineView) {
        self.outlineView = outlineView
    }

    func unregister(_ outlineView: NSOutlineView) {
        guard self.outlineView === outlineView else {
            return
        }

        self.outlineView = nil
    }

    func contains(_ responder: NSResponder?) -> Bool {
        guard let outlineView else {
            return false
        }

        return responder === outlineView
    }

    @discardableResult
    func focusCurrentOutline() -> Bool {
        guard let outlineView,
              let window = outlineView.window else {
            return false
        }

        let selectedRow = outlineView.selectedRow
        if selectedRow >= 0 {
            outlineView.scrollRowToVisible(selectedRow)
        }

        window.makeFirstResponder(outlineView)
        return true
    }
}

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
        outlineView.registerForDraggedTypes([.fileURL])

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.documentView = outlineView

        context.coordinator.outlineView = outlineView
        SidebarFocusController.shared.register(outlineView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.model = model
        if let outlineView = context.coordinator.outlineView {
            SidebarFocusController.shared.register(outlineView)
        }
        context.coordinator.syncFromModel()
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: SidebarCoordinator) {
        if let outlineView = coordinator.outlineView {
            SidebarFocusController.shared.unregister(outlineView)
        }
    }
}

@MainActor
final class SidebarCoordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
    var model: ExplorerModel
    weak var outlineView: NSOutlineView?
    private var isApplyingSelection = false
    private var isProgrammaticTreeUpdate = false
    private var lastHandledRevealRequest = UUID()
    private var lastSyncedTreeRevision = -1
    private var lastSyncedExpandedPaths: Set<String> = []
    private var lastSyncedSelectedTreePath: String?

    init(model: ExplorerModel) {
        self.model = model
    }

    func beginProgrammaticUpdate() {
        isProgrammaticTreeUpdate = true
    }

    func endProgrammaticUpdate() {
        isProgrammaticTreeUpdate = false
    }

    func syncFromModel() {
        guard let outlineView else {
            return
        }

        let treeRevision = model.currentSidebarTreeRevision
        let expandedPaths = model.expandedPaths
        let selectedTreePath = model.selectedTreePath
        let revealRequest = model.sidebarRevealRequest

        let needsReloadData = treeRevision != lastSyncedTreeRevision
        let needsRestoreExpansion = needsReloadData || expandedPaths != lastSyncedExpandedPaths
        let needsSelection = needsRestoreExpansion || selectedTreePath != lastSyncedSelectedTreePath
        let needsReveal = revealRequest != lastHandledRevealRequest

        guard needsReloadData || needsRestoreExpansion || needsSelection || needsReveal else {
            return
        }

        beginProgrammaticUpdate()
        defer { endProgrammaticUpdate() }

        var targetRow: Int?

        if needsReloadData {
            reloadData()
            lastSyncedTreeRevision = treeRevision
        }

        if needsRestoreExpansion {
            restoreExpansion()
            lastSyncedExpandedPaths = expandedPaths
            targetRow = resolvedTargetRow(in: outlineView, selectedTreePath: selectedTreePath)
        }

        if needsSelection {
            if targetRow == nil {
                targetRow = resolvedTargetRow(in: outlineView, selectedTreePath: selectedTreePath)
            }
            selectCurrentPath(precomputedRow: targetRow)
            lastSyncedSelectedTreePath = selectedTreePath
        }

        if needsReveal {
            if targetRow == nil {
                targetRow = resolvedTargetRow(in: outlineView, selectedTreePath: selectedTreePath)
            }
            revealCurrentPathIfNeeded(precomputedRow: targetRow)
        }
    }

    func reloadData() {
        guard let outlineView else {
            return
        }

        outlineView.reloadData()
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
        validateDrop info: NSDraggingInfo,
        proposedItem item: Any?,
        proposedChildIndex childIndex: Int
    ) -> NSDragOperation {
        _ = childIndex

        let sourceURLs = DraggingFileURLReader.urls(from: info.draggingPasteboard)
        let destinationDirectoryURL = (item as? FolderNode)?.url ?? model.rootNode.url

        guard model.canAcceptDrop(sourceURLs: sourceURLs, destinationDirectoryURL: destinationDirectoryURL) else {
            return []
        }

        outlineView.setDropItem(item, dropChildIndex: NSOutlineViewDropOnItemIndex)
        return info.draggingSource != nil ? preferredDragOperation(for: info) : .copy
    }

    func outlineView(
        _ outlineView: NSOutlineView,
        acceptDrop info: NSDraggingInfo,
        item: Any?,
        childIndex: Int
    ) -> Bool {
        _ = outlineView
        _ = childIndex

        let sourceURLs = DraggingFileURLReader.urls(from: info.draggingPasteboard)
        let destinationDirectoryURL = (item as? FolderNode)?.url ?? model.rootNode.url
        guard model.canAcceptDrop(sourceURLs: sourceURLs, destinationDirectoryURL: destinationDirectoryURL) else {
            return false
        }

        return model.handleDrop(
            sourceURLs: sourceURLs,
            to: destinationDirectoryURL,
            preferredOperation: preferredTransferOperation(for: info),
            isInternal: info.draggingSource != nil
        )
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

        restoreExpandedChildren(of: model.rootNode, in: outlineView)
    }

    func selectCurrentPath() {
        selectCurrentPath(precomputedRow: nil)
    }

    func selectCurrentPath(precomputedRow: Int?) {
        guard let outlineView, let targetPath = model.selectedTreePath else {
            return
        }

        let targetRow = precomputedRow ?? resolvedRow(for: targetPath, in: outlineView)
        guard targetRow >= 0 else {
            return
        }

        if outlineView.selectedRow != targetRow {
            isApplyingSelection = true
            outlineView.selectRowIndexes(IndexSet(integer: targetRow), byExtendingSelection: false)
            isApplyingSelection = false
        }
    }

    func revealCurrentPathIfNeeded() {
        revealCurrentPathIfNeeded(precomputedRow: nil)
    }

    func revealCurrentPathIfNeeded(precomputedRow: Int?) {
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

        let targetRow = precomputedRow ?? resolvedRow(for: targetPath, in: outlineView)
        guard targetRow >= 0 else {
            return
        }

        guard !outlineView.rows(in: outlineView.visibleRect).contains(targetRow) else {
            return
        }
        centerRow(targetRow, in: outlineView)
    }

    private func restoreExpandedChildren(of node: FolderNode, in outlineView: NSOutlineView) {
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
            restoreExpandedChildren(of: child, in: outlineView)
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

    private func resolvedTargetRow(in outlineView: NSOutlineView, selectedTreePath: String?) -> Int? {
        guard let selectedTreePath else {
            return nil
        }

        return resolvedRow(for: selectedTreePath, in: outlineView)
    }

    private func resolvedRow(for path: String, in outlineView: NSOutlineView) -> Int {
        row(for: path, in: outlineView)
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

    private func preferredTransferOperation(for draggingInfo: NSDraggingInfo) -> FileTransferOperation {
        preferredDragOperation(for: draggingInfo) == .copy ? .copy : .move
    }

    private func preferredDragOperation(for draggingInfo: NSDraggingInfo) -> NSDragOperation {
        if NSApp.currentEvent?.modifierFlags.contains(.option) == true {
            return .copy
        }

        let mask = draggingInfo.draggingSourceOperationMask
        return mask.contains(.copy) && !mask.contains(.move) ? .copy : .move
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

@MainActor
final class FileTableFocusController {
    enum EmptySelectionBehavior {
        case preserve
        case selectFirstRow
    }

    static let shared = FileTableFocusController()

    weak var tableView: NSTableView?

    func register(_ tableView: NSTableView) {
        self.tableView = tableView
    }

    func unregister(_ tableView: NSTableView) {
        guard self.tableView === tableView else {
            return
        }

        self.tableView = nil
    }

    func contains(_ responder: NSResponder?) -> Bool {
        guard let tableView else {
            return false
        }

        return responder === tableView
    }

    @discardableResult
    func focusCurrentTable(
        emptySelectionBehavior: EmptySelectionBehavior = .preserve
    ) -> Bool {
        guard let tableView,
              let window = tableView.window else {
            return false
        }

        if tableView.selectedRow == -1,
           emptySelectionBehavior == .selectFirstRow,
           tableView.numberOfRows > 0 {
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }

        let selectedRow = tableView.selectedRow
        if selectedRow >= 0 {
            tableView.scrollRowToVisible(selectedRow)
        }

        window.makeFirstResponder(tableView)
        return true
    }
}

@MainActor
private final class FilterSearchField: NSSearchField {
    var onBeginFilterSession: ((NSResponder?) -> Void)?
    var onEndFilterSession: (() -> Void)?
    private var hasActiveSession = false

    override func becomeFirstResponder() -> Bool {
        let previousResponder = hasActiveSession ? nil : window?.firstResponder

        let didBecomeFirstResponder = super.becomeFirstResponder()
        if didBecomeFirstResponder, !hasActiveSession {
            onBeginFilterSession?(previousResponder)
            hasActiveSession = true
        }

        return didBecomeFirstResponder
    }

    override func resignFirstResponder() -> Bool {
        let didResignFirstResponder = super.resignFirstResponder()
        if didResignFirstResponder {
            hasActiveSession = false
            onEndFilterSession?()
        }

        return didResignFirstResponder
    }
}

struct ToolbarFilterField: NSViewRepresentable {
    @Binding var text: String
    let focusRequest: UUID
    let model: ExplorerModel

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, focusRequest: focusRequest, model: model)
    }

    func makeNSView(context: Context) -> NSSearchField {
        let searchField = FilterSearchField(frame: NSRect(x: 0, y: 0, width: 260, height: 0))
        searchField.delegate = context.coordinator
        searchField.placeholderString = "⌘F to filter"
        searchField.sendsSearchStringImmediately = true
        searchField.stringValue = text
        searchField.onBeginFilterSession = { previousResponder in
            context.coordinator.beginFilterSession(from: previousResponder)
        }
        searchField.onEndFilterSession = {
            context.coordinator.endFilterSession()
        }
        ToolbarFilterFocusController.shared.register(searchField)
        return searchField
    }

    func updateNSView(_ searchField: NSSearchField, context: Context) {
        context.coordinator.text = $text
        context.coordinator.model = model
        ToolbarFilterFocusController.shared.register(searchField)

        if searchField.stringValue != text {
            searchField.stringValue = text
        }

        context.coordinator.focusIfNeeded(searchField, for: focusRequest)
    }

    static func dismantleNSView(_ searchField: NSSearchField, coordinator: Coordinator) {
        ToolbarFilterFocusController.shared.unregister(searchField)
    }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>
        var model: ExplorerModel
        private var lastHandledFocusRequest: UUID

        init(text: Binding<String>, focusRequest: UUID, model: ExplorerModel) {
            self.text = text
            self.model = model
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

        func control(
            _ control: NSControl,
            textView: NSTextView,
            doCommandBy commandSelector: Selector
        ) -> Bool {
            _ = control
            _ = textView

            if commandSelector == #selector(NSResponder.insertTab(_:)) {
                model.endFilterSession()
                return FileTableFocusController.shared.focusCurrentTable(
                    emptySelectionBehavior: .selectFirstRow
                )
            }

            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                let restoration = model.restoreFilterSession()
                guard restoration.didRestore else {
                    return false
                }

                _ = restoreFocus(to: restoration.focusTarget)
                return true
            }

            return false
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

        func beginFilterSession(from previousResponder: NSResponder?) {
            model.beginFilterSession(returnFocusTo: focusTarget(for: previousResponder))
        }

        func endFilterSession() {
            model.endFilterSession()
        }

        private func focusTarget(for responder: NSResponder?) -> ExplorerFocusTarget? {
            if FileTableFocusController.shared.contains(responder) {
                return .fileList
            }

            if SidebarFocusController.shared.contains(responder) {
                return .sidebar
            }

            return nil
        }

        private func restoreFocus(to focusTarget: ExplorerFocusTarget?) -> Bool {
            switch focusTarget {
            case .fileList:
                return FileTableFocusController.shared.focusCurrentTable()
            case .sidebar:
                return SidebarFocusController.shared.focusCurrentOutline()
            case nil:
                return false
            }
        }
    }
}

@MainActor
private final class InteractiveFileTableView: NSTableView {
    var onActivateSelection: (() -> Bool)?
    var onBuildContextMenu: ((Int?) -> NSMenu?)?

    override func keyDown(with event: NSEvent) {
        if shouldActivateSelection(for: event),
           onActivateSelection?() == true {
            return
        }

        super.keyDown(with: event)
    }

    private func shouldActivateSelection(for event: NSEvent) -> Bool {
        let relevantFlags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard relevantFlags.subtracting([.numericPad]).isEmpty else {
            return false
        }

        return event.keyCode == 36 || event.keyCode == 76
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let row = row(at: point)
        return onBuildContextMenu?(row >= 0 ? row : nil)
    }
}

struct FileTableView: NSViewRepresentable {
    @ObservedObject var model: ExplorerModel

    func makeCoordinator() -> FileTableCoordinator {
        FileTableCoordinator(model: model)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let tableView = InteractiveFileTableView()
        tableView.usesAlternatingRowBackgroundColors = model.usesAlternatingRowBackgrounds
        tableView.allowsMultipleSelection = true
        tableView.focusRingType = .none
        tableView.rowSizeStyle = .default
        tableView.delegate = context.coordinator
        tableView.dataSource = context.coordinator
        tableView.target = context.coordinator
        tableView.doubleAction = #selector(FileTableCoordinator.handleDoubleClick(_:))
        tableView.onActivateSelection = { [weak coordinator = context.coordinator] in
            coordinator?.activateSelectedRow() ?? false
        }
        tableView.onBuildContextMenu = { [weak coordinator = context.coordinator] row in
            coordinator?.buildContextMenu(for: row)
        }
        tableView.registerForDraggedTypes([.fileURL])
        tableView.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        tableView.setDraggingSourceOperationMask([.copy], forLocal: false)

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
        FileTableFocusController.shared.register(tableView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.model = model
        if let tableView = context.coordinator.tableView {
            FileTableFocusController.shared.register(tableView)
            if tableView.usesAlternatingRowBackgroundColors != model.usesAlternatingRowBackgrounds {
                tableView.usesAlternatingRowBackgroundColors = model.usesAlternatingRowBackgrounds
                tableView.needsDisplay = true
            }
        }
        context.coordinator.reloadDataIfNeeded()
        context.coordinator.applySelection()
        context.coordinator.applySortDescriptor()
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: FileTableCoordinator) {
        if let tableView = coordinator.tableView {
            FileTableFocusController.shared.unregister(tableView)
        }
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

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard model.displayedItems.indices.contains(row) else {
            return nil
        }

        return model.displayedItems[row].url as NSURL
    }

    func tableView(
        _ tableView: NSTableView,
        validateDrop info: NSDraggingInfo,
        proposedRow row: Int,
        proposedDropOperation dropOperation: NSTableView.DropOperation
    ) -> NSDragOperation {
        _ = dropOperation

        let sourceURLs = DraggingFileURLReader.urls(from: info.draggingPasteboard)
        let destinationDirectoryURL = model.resolvedTableDropDestinationDirectory(
            for: row >= 0 ? row : nil
        )

        guard model.canAcceptDrop(sourceURLs: sourceURLs, destinationDirectoryURL: destinationDirectoryURL) else {
            return []
        }

        tableView.setDropRow(row >= 0 ? row : -1, dropOperation: .on)
        return info.draggingSource != nil ? preferredDragOperation(for: info) : .copy
    }

    func tableView(
        _ tableView: NSTableView,
        acceptDrop info: NSDraggingInfo,
        row: Int,
        dropOperation: NSTableView.DropOperation
    ) -> Bool {
        _ = tableView
        _ = dropOperation

        let sourceURLs = DraggingFileURLReader.urls(from: info.draggingPasteboard)
        let destinationDirectoryURL = model.resolvedTableDropDestinationDirectory(
            for: row >= 0 ? row : nil
        )

        guard model.canAcceptDrop(sourceURLs: sourceURLs, destinationDirectoryURL: destinationDirectoryURL) else {
            return false
        }

        return model.handleDrop(
            sourceURLs: sourceURLs,
            to: destinationDirectoryURL,
            preferredOperation: preferredTransferOperation(for: info),
            isInternal: info.draggingSource != nil
        )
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

        _ = activateRow(row)
    }

    @discardableResult
    func activateSelectedRow() -> Bool {
        guard let tableView else {
            return false
        }

        return activateRow(tableView.selectedRow)
    }

    @discardableResult
    private func activateRow(_ row: Int) -> Bool {
        model.openDisplayedItem(at: row)
    }

    func buildContextMenu(for row: Int?) -> NSMenu? {
        if let row {
            selectContextRowIfNeeded(row)
            return itemContextMenu()
        }

        return backgroundContextMenu()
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

    @objc
    private func handleOpenMenuAction(_ sender: Any?) {
        _ = sender
        _ = model.openSelectedItem()
    }

    @objc
    private func handleCopyMenuAction(_ sender: Any?) {
        _ = sender
        model.copySelection()
    }

    @objc
    private func handleCutMenuAction(_ sender: Any?) {
        _ = sender
        model.cutSelection()
    }

    @objc
    private func handleRenameMenuAction(_ sender: Any?) {
        _ = sender
        model.promptForRenameSelection()
    }

    @objc
    private func handleTrashMenuAction(_ sender: Any?) {
        _ = sender
        model.moveSelectionToTrash()
    }

    @objc
    private func handleDetailsMenuAction(_ sender: Any?) {
        _ = sender
        model.showDetailsForSelection()
    }

    @objc
    private func handlePasteMenuAction(_ sender: Any?) {
        _ = sender
        model.pasteIntoCurrentDirectory()
    }

    @objc
    private func handleNewFolderMenuAction(_ sender: Any?) {
        _ = sender
        model.promptForNewFolder()
    }

    @objc
    private func handleRefreshMenuAction(_ sender: Any?) {
        _ = sender
        model.refreshCurrentDirectory()
    }

    private func selectContextRowIfNeeded(_ row: Int) {
        guard let tableView,
              row >= 0,
              !tableView.selectedRowIndexes.contains(row) else {
            return
        }

        isApplyingSelection = true
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        isApplyingSelection = false
        model.selectItems(at: tableView.selectedRowIndexes)
    }

    private func itemContextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(makeMenuItem(
            title: "Open",
            action: #selector(handleOpenMenuAction(_:)),
            isEnabled: model.hasSelection
        ))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem(
            title: "Copy",
            action: #selector(handleCopyMenuAction(_:)),
            isEnabled: model.hasSelection
        ))
        menu.addItem(makeMenuItem(
            title: "Cut",
            action: #selector(handleCutMenuAction(_:)),
            isEnabled: model.hasSelection
        ))
        menu.addItem(makeMenuItem(
            title: "Rename",
            action: #selector(handleRenameMenuAction(_:)),
            isEnabled: model.canRenameSelection
        ))
        menu.addItem(makeMenuItem(
            title: "Move to Trash",
            action: #selector(handleTrashMenuAction(_:)),
            isEnabled: model.hasSelection
        ))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem(
            title: "Get Info",
            action: #selector(handleDetailsMenuAction(_:)),
            isEnabled: model.canShowSelectionDetails
        ))
        return menu
    }

    private func backgroundContextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(makeMenuItem(
            title: "Paste",
            action: #selector(handlePasteMenuAction(_:)),
            isEnabled: model.canPaste
        ))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem(
            title: "New Folder",
            action: #selector(handleNewFolderMenuAction(_:)),
            isEnabled: true
        ))
        menu.addItem(makeMenuItem(
            title: "Refresh",
            action: #selector(handleRefreshMenuAction(_:)),
            isEnabled: true
        ))
        return menu
    }

    private func makeMenuItem(
        title: String,
        action: Selector,
        isEnabled: Bool
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.isEnabled = isEnabled
        return item
    }

    private func preferredTransferOperation(for draggingInfo: NSDraggingInfo) -> FileTransferOperation {
        preferredDragOperation(for: draggingInfo) == .copy ? .copy : .move
    }

    private func preferredDragOperation(for draggingInfo: NSDraggingInfo) -> NSDragOperation {
        if NSApp.currentEvent?.modifierFlags.contains(.option) == true {
            return .copy
        }

        let mask = draggingInfo.draggingSourceOperationMask
        return mask.contains(.copy) && !mask.contains(.move) ? .copy : .move
    }
}
