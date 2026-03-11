import AppKit
import Foundation

enum AccessState: String {
    case accessible
    case restricted
    case unavailable
}

enum FileSortColumn: String {
    case name
    case modifiedAt
    case kind
    case size
}

enum ExplorerFocusTarget: Equatable {
    case sidebar
    case fileList
}

struct LaunchTarget {
    static func resolve(
        arguments: [String],
        workingDirectory: String,
        homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> URL {
        guard arguments.count > 1 else {
            return URL(fileURLWithPath: homeDirectory).standardizedFileURL
        }

        let rawPath = (arguments[1] as NSString).expandingTildeInPath

        if rawPath.hasPrefix("/") {
            return URL(fileURLWithPath: rawPath).standardizedFileURL
        }

        return URL(fileURLWithPath: workingDirectory)
            .appendingPathComponent(rawPath)
            .standardizedFileURL
    }
}

struct FileItem: Identifiable, Hashable {
    let url: URL
    let name: String
    let kind: String
    let isDirectory: Bool
    let size: Int64?
    let modifiedAt: Date?

    var id: String {
        url.path
    }

    var isHiddenByPeriodPrefix: Bool {
        name.hasPrefix(".")
    }
}

extension URL {
    var spruceDisplayName: String {
        let name = lastPathComponent
        return name.isEmpty ? path : name
    }
}

final class FolderNode: NSObject {
    let url: URL
    let displayName: String
    var accessState: AccessState
    var children: [FolderNode]
    var childrenLoaded: Bool

    init(
        url: URL,
        displayName: String? = nil,
        accessState: AccessState = .accessible,
        children: [FolderNode] = [],
        childrenLoaded: Bool = false
    ) {
        self.url = url.standardizedFileURL
        self.displayName = displayName ?? FolderNode.defaultDisplayName(for: url)
        self.accessState = accessState
        self.children = children
        self.childrenLoaded = childrenLoaded
    }

    private static func defaultDisplayName(for url: URL) -> String {
        url.spruceDisplayName
    }
}

enum FileAccessFailure: Error {
    case permissionDenied
    case notFound
    case other(String)

    static func classify(_ error: Error) -> FileAccessFailure {
        let nsError = error as NSError

        if nsError.domain == NSCocoaErrorDomain {
            switch nsError.code {
            case NSFileReadNoPermissionError, NSFileWriteNoPermissionError, NSFileWriteVolumeReadOnlyError:
                return .permissionDenied
            case NSFileNoSuchFileError, NSFileReadNoSuchFileError:
                return .notFound
            default:
                break
            }
        }

        if nsError.domain == NSPOSIXErrorDomain, nsError.code == EACCES || nsError.code == EPERM {
            return .permissionDenied
        }

        return .other(nsError.localizedDescription)
    }
}

struct FileItemSorter {
    static func sort(_ items: [FileItem], column: FileSortColumn, ascending: Bool) -> [FileItem] {
        items.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory
            }

            let comparison: ComparisonResult

            switch column {
            case .name:
                comparison = lhs.name.localizedStandardCompare(rhs.name)
            case .modifiedAt:
                comparison = compareOptional(lhs.modifiedAt, rhs.modifiedAt)
            case .kind:
                comparison = lhs.kind.localizedStandardCompare(rhs.kind)
            case .size:
                comparison = compareOptional(lhs.size, rhs.size)
            }

            if comparison == .orderedSame {
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }

            return ascending ? comparison == .orderedAscending : comparison == .orderedDescending
        }
    }

    private static func compareOptional<T: Comparable>(_ lhs: T?, _ rhs: T?) -> ComparisonResult {
        switch (lhs, rhs) {
        case let (left?, right?):
            if left < right {
                return .orderedAscending
            }
            if left > right {
                return .orderedDescending
            }
            return .orderedSame
        case (nil, nil):
            return .orderedSame
        case (nil, _):
            return .orderedDescending
        case (_, nil):
            return .orderedAscending
        }
    }
}

struct FileSystemService {
    private let listDirectoryItems: (URL) throws -> [FileItem]

    init(fileManager: FileManager = .default) {
        let keys: Set<URLResourceKey> = [
            .contentModificationDateKey,
            .fileSizeKey,
            .isDirectoryKey,
            .isSymbolicLinkKey,
            .nameKey,
        ]

        listDirectoryItems = { url in
            let itemURLs = try fileManager.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: Array(keys),
                options: [.skipsPackageDescendants]
            )

            return try itemURLs.map { itemURL in
                let values = try itemURL.resourceValues(forKeys: keys)
                let isDirectory = FileKindResolver.isNavigableDirectory(
                    at: itemURL,
                    isDirectory: values.isDirectory,
                    isSymbolicLink: values.isSymbolicLink
                )
                let localizedTypeDescription = FileKindResolver.bestEffortLocalizedTypeDescription(
                    at: itemURL
                )

                return FileItem(
                    url: itemURL.standardizedFileURL,
                    name: values.name ?? itemURL.lastPathComponent,
                    kind: FileKindResolver.displayKind(
                        at: itemURL,
                        localizedTypeDescription: localizedTypeDescription,
                        isDirectory: isDirectory
                    ),
                    isDirectory: isDirectory,
                    size: values.fileSize.map(Int64.init),
                    modifiedAt: values.contentModificationDate
                )
            }
        }
    }

    init(listDirectory: @escaping (URL) throws -> [FileItem]) {
        self.listDirectoryItems = listDirectory
    }

    func listDirectory(at url: URL) throws -> [FileItem] {
        try listDirectoryItems(url)
    }
}

@MainActor
final class ExplorerModel: ObservableObject {
    private static let fileSystemRootURL = URL(fileURLWithPath: "/")

    private struct FilterSessionSnapshot {
        let focusTarget: ExplorerFocusTarget?
        let filterText: String
        let selectedTreePath: String?
        let selectedItemPaths: Set<String>
    }

    @Published private(set) var rootNode: FolderNode
    @Published private(set) var currentDirectory: URL
    @Published private(set) var displayedItems: [FileItem] = []
    @Published var filterText = "" {
        didSet { applyCurrentDirectoryView() }
    }
    @Published var showsHiddenFiles = false {
        didSet { handleHiddenFileVisibilityChange() }
    }
    @Published var usesAlternatingRowBackgrounds = false
    @Published var selectedTreePath: String?
    @Published var selectedItemPaths: Set<String> = [] {
        didSet { updateStatusText() }
    }
    @Published var sortColumn: FileSortColumn = .name {
        didSet { applyCurrentDirectoryView() }
    }
    @Published var sortAscending = true {
        didSet { applyCurrentDirectoryView() }
    }
    @Published private(set) var locationState: AccessState = .accessible
    @Published private(set) var statusText = ""
    @Published private(set) var noticeText: String?
    @Published private(set) var expandedPaths: Set<String> = ["/"]
    @Published private(set) var sidebarRevealRequest = UUID()
    @Published private(set) var filterFocusRequest = UUID()
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var pendingTransfer: PendingTransfer?
    @Published private(set) var activeNamePrompt: NamePromptConfiguration?
    @Published private(set) var presentedDetails: FileDetails?

    private let fileSystem: FileSystemService
    private let fileOperations: FileOperationService
    private let homeDirectory: URL
    private let resolveConflict: (FileOperationConflict) -> FileConflictChoice
    private var allItems: [FileItem] = []
    private var filterSessionSnapshot: FilterSessionSnapshot?
    private var backHistory: [URL] = []
    private var forwardHistory: [URL] = []
    private var sidebarTreeRevision = 0

    var currentSidebarTreeRevision: Int {
        sidebarTreeRevision
    }

    init(
        launchURL: URL,
        fileSystem: FileSystemService = FileSystemService(),
        fileOperations: FileOperationService = FileOperationService(),
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        resolveConflict: ((FileOperationConflict) -> FileConflictChoice)? = nil
    ) {
        self.homeDirectory = homeDirectory.standardizedFileURL
        self.currentDirectory = launchURL.standardizedFileURL
        self.selectedTreePath = launchURL.standardizedFileURL.path
        self.rootNode = FolderNode(
            url: Self.fileSystemRootURL,
            displayName: "/",
            childrenLoaded: false
        )
        self.fileSystem = fileSystem
        self.fileOperations = fileOperations
        self.resolveConflict = resolveConflict ?? { DefaultFileConflictResolver.resolve($0) }

        loadChildren(of: rootNode)
        ensurePathVisibleInTree(currentDirectory)
        openDirectory(currentDirectory, revealInSidebar: true)
    }

    var currentDirectoryDisplayName: String {
        currentDirectory.spruceDisplayName
    }

    var canGoUp: Bool {
        currentDirectory.path != "/"
    }

    var isAtHomeDirectory: Bool {
        currentDirectory.path == homeDirectory.path
    }

    var canPaste: Bool {
        pendingTransfer != nil
    }

    var canRenameSelection: Bool {
        selectedFileItems.count == 1
    }

    var canShowSelectionDetails: Bool {
        selectedFileItems.count == 1
    }

    var hasSelection: Bool {
        !selectedFileItems.isEmpty
    }

    @discardableResult
    func loadChildren(of node: FolderNode) -> Bool {
        guard !node.childrenLoaded else {
            return false
        }

        switch loadItems(at: node.url) {
        case let .success(items):
            let loadedChildren = visibleItems(from: items)
                .filter(\.isDirectory)
                .map { FolderNode(url: $0.url) }

            let existingChildren = Dictionary(
                uniqueKeysWithValues: node.children.map { ($0.url.path, $0) }
            )
            var mergedChildren = Dictionary(
                uniqueKeysWithValues: loadedChildren.map { child in
                    (child.url.path, existingChildren[child.url.path] ?? child)
                }
            )

            for child in node.children
            where mergedChildren[child.url.path] == nil && shouldPreserveTreeNode(child) {
                mergedChildren[child.url.path] = child
            }

            node.children = mergedChildren.values.sorted {
                $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
            }
            node.accessState = .accessible
            node.childrenLoaded = true
            markSidebarTreeChanged()
        case let .failure(error):
            node.childrenLoaded = true
            node.accessState = state(for: error)
            markSidebarTreeChanged()
        }

        return true
    }

    func selectTreeNode(_ url: URL) {
        let path = url.standardizedFileURL.path

        if currentDirectory.path == path {
            return
        }

        openDirectory(url, revealInSidebar: false)
    }

    func selectItems(at indexes: IndexSet) {
        let newSelection = Set(
            indexes.compactMap { index in
                displayedItems.indices.contains(index) ? displayedItems[index].url.path : nil
            }
        )

        if selectedItemPaths != newSelection {
            selectedItemPaths = newSelection
        }
    }

    @discardableResult
    func openSelectedItem() -> Bool {
        guard let item = displayedItems.first(where: { selectedItemPaths.contains($0.url.path) }) else {
            return false
        }

        open(item: item)
        return true
    }

    @discardableResult
    func openDisplayedItem(at index: Int) -> Bool {
        guard displayedItems.indices.contains(index) else {
            return false
        }

        open(item: displayedItems[index])
        return true
    }

    func open(item: FileItem) {
        if item.isDirectory {
            openDirectory(item.url, revealInSidebar: true)
            return
        }

        NSWorkspace.shared.open(item.url)
    }

    func goHome() {
        openDirectory(homeDirectory, revealInSidebar: true)
    }

    func goBack() {
        guard let previousDirectory = backHistory.popLast() else {
            return
        }

        forwardHistory.append(currentDirectory)
        openDirectory(previousDirectory, revealInSidebar: true, recordHistory: false)
    }

    func goForward() {
        guard let nextDirectory = forwardHistory.popLast() else {
            return
        }

        backHistory.append(currentDirectory)
        openDirectory(nextDirectory, revealInSidebar: true, recordHistory: false)
    }

    func goUp() {
        guard currentDirectory.path != "/" else {
            return
        }

        openDirectory(currentDirectory.deletingLastPathComponent(), revealInSidebar: true)
    }

    func refreshCurrentDirectory() {
        invalidateNode(at: currentDirectory)
        openDirectory(currentDirectory)
    }

    func updateSort(column: FileSortColumn, ascending: Bool) {
        sortColumn = column
        sortAscending = ascending
    }

    func setExpanded(_ isExpanded: Bool, for url: URL) {
        let path = url.standardizedFileURL.path

        if isExpanded {
            expandedPaths.insert(path)
        } else if path != "/" {
            expandedPaths.remove(path)
        }
    }

    func requestFilterFocus() {
        if ToolbarFilterFocusController.shared.focusCurrentField() {
            return
        }

        filterFocusRequest = UUID()
    }

    func beginFilterSession(returnFocusTo focusTarget: ExplorerFocusTarget?) {
        guard filterSessionSnapshot == nil else {
            return
        }

        filterSessionSnapshot = FilterSessionSnapshot(
            focusTarget: focusTarget,
            filterText: filterText,
            selectedTreePath: selectedTreePath,
            selectedItemPaths: selectedItemPaths
        )
    }

    func endFilterSession() {
        filterSessionSnapshot = nil
    }

    func restoreFilterSession() -> (didRestore: Bool, focusTarget: ExplorerFocusTarget?) {
        guard let snapshot = filterSessionSnapshot else {
            return (false, nil)
        }

        filterSessionSnapshot = nil

        if filterText != snapshot.filterText {
            filterText = snapshot.filterText
        }

        if selectedTreePath != snapshot.selectedTreePath {
            selectedTreePath = snapshot.selectedTreePath
        }

        let visiblePaths = Set(displayedItems.map(\.url.path))
        let restoredSelection = snapshot.selectedItemPaths.intersection(visiblePaths)

        if selectedItemPaths != restoredSelection {
            selectedItemPaths = restoredSelection
        }

        return (true, snapshot.focusTarget)
    }

    func copySelection() {
        let items = selectedFileItems
        guard !items.isEmpty else {
            return
        }

        pendingTransfer = PendingTransfer(operation: .copy, sourceURLs: items.map(\.url))
        noticeText = "\(items.count) item\(items.count == 1 ? "" : "s") ready to copy"
    }

    func cutSelection() {
        let items = selectedFileItems
        guard !items.isEmpty else {
            return
        }

        pendingTransfer = PendingTransfer(operation: .move, sourceURLs: items.map(\.url))
        noticeText = "\(items.count) item\(items.count == 1 ? "" : "s") ready to move"
    }

    func pasteIntoCurrentDirectory() {
        guard let pendingTransfer else {
            return
        }

        _ = transferItems(
            pendingTransfer.sourceURLs,
            operation: pendingTransfer.operation,
            to: currentDirectory,
            clearPendingTransferOnSuccess: pendingTransfer.operation == .move,
            noticeText: pendingTransfer.operation == .copy ? "Copied" : "Moved"
        )
    }

    func moveSelectionToTrash() {
        let items = selectedFileItems
        guard !items.isEmpty else {
            return
        }

        let affectedDirectories = Set(items.map { $0.url.deletingLastPathComponent().standardizedFileURL })
        var trashedCount = 0

        for item in items {
            do {
                try fileOperations.trashItem(at: item.url)
                trashedCount += 1
            } catch {
                presentOperationFailure(error)
                break
            }
        }

        guard trashedCount > 0 else {
            return
        }

        refreshAfterMutation(
            affectedDirectories: affectedDirectories,
            preferredSelectionPaths: [],
            notice: "Moved \(trashedCount) item\(trashedCount == 1 ? "" : "s") to Trash"
        )
    }

    func promptForRenameSelection() {
        guard let item = primarySelectedItem else {
            return
        }

        activeNamePrompt = NamePromptConfiguration(
            title: "Rename",
            message: "Enter a new name for \(item.name).",
            submitTitle: "Rename",
            initialValue: item.name,
            mode: .rename(sourceURL: item.url)
        )
    }

    func promptForNewFolder() {
        activeNamePrompt = NamePromptConfiguration(
            title: "New Folder",
            message: "Create a new folder in \(currentDirectoryDisplayName).",
            submitTitle: "Create",
            initialValue: "Untitled Folder",
            mode: .createFolder(parentDirectoryURL: currentDirectory)
        )
    }

    func dismissNamePrompt() {
        activeNamePrompt = nil
    }

    func submitNamePrompt(_ proposedName: String) {
        guard let activeNamePrompt else {
            return
        }

        self.activeNamePrompt = nil

        switch activeNamePrompt.mode {
        case let .rename(sourceURL):
            performRename(sourceURL: sourceURL, proposedName: proposedName)
        case let .createFolder(parentDirectoryURL):
            performCreateFolder(in: parentDirectoryURL, proposedName: proposedName)
        }
    }

    func showDetailsForSelection() {
        guard let item = primarySelectedItem else {
            return
        }

        do {
            presentedDetails = try fileOperations.loadDetails(for: item.url)
            noticeText = nil
        } catch {
            presentOperationFailure(error)
        }
    }

    func dismissDetails() {
        presentedDetails = nil
    }

    func resolvedTableDropDestinationDirectory(for row: Int?) -> URL {
        guard let row,
              displayedItems.indices.contains(row),
              displayedItems[row].isDirectory else {
            return currentDirectory
        }

        return displayedItems[row].url
    }

    func canAcceptDrop(
        sourceURLs: [URL],
        destinationDirectoryURL: URL
    ) -> Bool {
        guard !sourceURLs.isEmpty else {
            return false
        }

        return sourceURLs.allSatisfy {
            fileOperations.canTransferItem(at: $0, toDirectory: destinationDirectoryURL)
        }
    }

    @discardableResult
    func handleDrop(
        sourceURLs: [URL],
        to destinationDirectoryURL: URL,
        preferredOperation: FileTransferOperation,
        isInternal: Bool
    ) -> Bool {
        let resolvedOperation = isInternal
            ? fileOperations.resolvedOperationForDrag(
                preferredOperation: preferredOperation,
                sourceURLs: sourceURLs,
                destinationDirectoryURL: destinationDirectoryURL
            )
            : .copy

        return transferItems(
            sourceURLs,
            operation: resolvedOperation,
            to: destinationDirectoryURL,
            clearPendingTransferOnSuccess: false,
            noticeText: resolvedOperation == .copy ? "Copied" : "Moved"
        )
    }

    private func openDirectory(
        _ url: URL,
        revealInSidebar: Bool = false,
        recordHistory: Bool = true
    ) {
        let nextDirectory = url.standardizedFileURL
        let didChangeDirectory = currentDirectory.path != nextDirectory.path

        if didChangeDirectory, recordHistory {
            backHistory.append(currentDirectory)
            forwardHistory.removeAll()
        }

        if didChangeDirectory {
            endFilterSession()
            if !filterText.isEmpty {
                filterText = ""
            }
        }

        currentDirectory = nextDirectory
        selectedTreePath = currentDirectory.path
        if !selectedItemPaths.isEmpty {
            selectedItemPaths = []
        }
        ensurePathVisibleInTree(currentDirectory)
        if revealInSidebar {
            sidebarRevealRequest = UUID()
        }
        reloadCurrentDirectoryContents()
        updateNavigationAvailability()
    }

    private func reloadCurrentDirectoryContents() {
        switch loadItems(at: currentDirectory) {
        case let .success(items):
            allItems = items
            locationState = .accessible
            noticeText = nil
        case let .failure(error):
            allItems = []
            locationState = state(for: error)

            if case let .other(message) = error {
                noticeText = message
            } else {
                noticeText = nil
            }
        }

        applyCurrentDirectoryView()
    }

    private func loadItems(at url: URL) -> Result<[FileItem], FileAccessFailure> {
        do {
            return .success(try fileSystem.listDirectory(at: url))
        } catch {
            return .failure(FileAccessFailure.classify(error))
        }
    }

    private func applyCurrentDirectoryView() {
        let candidateItems = visibleItems(from: allItems)
        let filteredItems: [FileItem]

        if filterText.isEmpty {
            filteredItems = candidateItems
        } else {
            filteredItems = candidateItems.filter {
                $0.name.localizedCaseInsensitiveContains(filterText)
            }
        }

        let sortedItems = FileItemSorter.sort(
            filteredItems,
            column: sortColumn,
            ascending: sortAscending
        )
        displayedItems = sortedItems

        let visiblePaths = Set(sortedItems.map(\.url.path))
        let nextSelection = selectedItemPaths.intersection(visiblePaths)

        if selectedItemPaths != nextSelection {
            selectedItemPaths = nextSelection
        }

        updateStatusText()
    }

    private func visibleItems(from items: [FileItem]) -> [FileItem] {
        guard !showsHiddenFiles else {
            return items
        }

        return items.filter { !$0.isHiddenByPeriodPrefix }
    }

    private var selectedFileItems: [FileItem] {
        displayedItems.filter { selectedItemPaths.contains($0.url.path) }
    }

    private var primarySelectedItem: FileItem? {
        guard let path = selectedItemPaths.first else {
            return nil
        }

        return displayedItems.first { $0.url.path == path }
    }

    private func updateStatusText() {
        let totalCount = displayedItems.count

        guard !selectedItemPaths.isEmpty else {
            statusText = "\(totalCount) items"
            return
        }

        let selectedItems = displayedItems.filter { selectedItemPaths.contains($0.url.path) }
        let totalSize = selectedItems.compactMap(\.size).reduce(0, +)
        if totalSize > 0 {
            let sizeDescription = ByteCountFormatter.string(
                fromByteCount: totalSize,
                countStyle: .file
            )
            statusText = "\(selectedItems.count) selected, \(sizeDescription)"
        } else {
            statusText = "\(selectedItems.count) selected"
        }
    }

    private func updateNavigationAvailability() {
        canGoBack = !backHistory.isEmpty
        canGoForward = !forwardHistory.isEmpty
    }

    @discardableResult
    private func transferItems(
        _ sourceURLs: [URL],
        operation: FileTransferOperation,
        to destinationDirectoryURL: URL,
        clearPendingTransferOnSuccess: Bool,
        noticeText: String
    ) -> Bool {
        let destinationDirectoryURL = destinationDirectoryURL.standardizedFileURL
        let standardizedSourceURLs = sourceURLs.map(\.standardizedFileURL)
        let affectedDirectories = Set(
            standardizedSourceURLs.map { $0.deletingLastPathComponent().standardizedFileURL } +
                [destinationDirectoryURL]
        )
        var resultingSelectionPaths: Set<String> = []
        var completedCount = 0

        outerLoop: for sourceURL in standardizedSourceURLs {
            var expectedConflict: FileOperationConflict?
            var conflictChoice: FileConflictChoice?

            while true {
                do {
                    let resultURL: URL
                    switch operation {
                    case .copy:
                        resultURL = try fileOperations.copyItem(
                            at: sourceURL,
                            toDirectory: destinationDirectoryURL,
                            conflictChoice: conflictChoice,
                            expectedConflict: expectedConflict
                        )
                    case .move:
                        resultURL = try fileOperations.moveItem(
                            at: sourceURL,
                            toDirectory: destinationDirectoryURL,
                            conflictChoice: conflictChoice,
                            expectedConflict: expectedConflict
                        )
                    }

                    if destinationDirectoryURL.path == currentDirectory.path {
                        resultingSelectionPaths.insert(resultURL.path)
                    }

                    completedCount += 1
                    break
                } catch let FileOperationServiceError.conflict(conflict) {
                    let nextChoice = resolveConflict(conflict)
                    if nextChoice == .cancel {
                        break outerLoop
                    }
                    expectedConflict = conflict
                    conflictChoice = nextChoice
                    continue
                } catch let FileOperationServiceError.other(message) where message == "The operation was cancelled." {
                    break outerLoop
                } catch {
                    presentOperationFailure(error)
                    break outerLoop
                }
            }
        }

        guard completedCount > 0 else {
            return false
        }

        if clearPendingTransferOnSuccess, operation == .move {
            pendingTransfer = nil
        }

        refreshAfterMutation(
            affectedDirectories: affectedDirectories,
            preferredSelectionPaths: resultingSelectionPaths,
            notice: "\(noticeText) \(completedCount) item\(completedCount == 1 ? "" : "s")"
        )
        return true
    }

    private func performRename(sourceURL: URL, proposedName: String) {
        var expectedConflict: FileOperationConflict?
        var conflictChoice: FileConflictChoice?

        while true {
            do {
                let renamedURL = try fileOperations.renameItem(
                    at: sourceURL,
                    to: proposedName,
                    conflictChoice: conflictChoice,
                    expectedConflict: expectedConflict
                )
                refreshAfterMutation(
                    affectedDirectories: [renamedURL.deletingLastPathComponent().standardizedFileURL],
                    preferredSelectionPaths: [renamedURL.path],
                    notice: "Renamed \(renamedURL.lastPathComponent)"
                )
                return
            } catch let FileOperationServiceError.conflict(conflict) {
                let nextChoice = resolveConflict(conflict)
                if nextChoice == .cancel {
                    return
                }
                expectedConflict = conflict
                conflictChoice = nextChoice
            } catch {
                presentOperationFailure(error)
                return
            }
        }
    }

    private func performCreateFolder(in directoryURL: URL, proposedName: String) {
        var expectedConflict: FileOperationConflict?
        var conflictChoice: FileConflictChoice?

        while true {
            do {
                let folderURL = try fileOperations.createFolder(
                    named: proposedName,
                    in: directoryURL,
                    conflictChoice: conflictChoice,
                    expectedConflict: expectedConflict
                )
                refreshAfterMutation(
                    affectedDirectories: [directoryURL.standardizedFileURL],
                    preferredSelectionPaths: [folderURL.path],
                    notice: "Created \(folderURL.lastPathComponent)"
                )
                return
            } catch let FileOperationServiceError.conflict(conflict) {
                let nextChoice = resolveConflict(conflict)
                if nextChoice == .cancel {
                    return
                }
                expectedConflict = conflict
                conflictChoice = nextChoice
            } catch {
                presentOperationFailure(error)
                return
            }
        }
    }

    private func refreshAfterMutation(
        affectedDirectories: Set<URL>,
        preferredSelectionPaths: Set<String>,
        notice: String?
    ) {
        let normalizedDirectories = Set(affectedDirectories.map(\.standardizedFileURL))

        for directoryURL in normalizedDirectories {
            invalidateNode(at: directoryURL)
        }

        if normalizedDirectories.contains(where: { $0.path == currentDirectory.path }) {
            reloadCurrentDirectoryContents()
            let visiblePaths = Set(displayedItems.map(\.url.path))
            let nextSelection = preferredSelectionPaths.intersection(visiblePaths)
            if selectedItemPaths != nextSelection {
                selectedItemPaths = nextSelection
            }
        }

        noticeText = notice
    }

    private func presentOperationFailure(_ error: Error) {
        if let fileOperationError = error as? FileOperationServiceError,
           let description = fileOperationError.errorDescription {
            noticeText = description
            return
        }

        if let localizedError = error as? LocalizedError,
           let description = localizedError.errorDescription {
            noticeText = description
            return
        }

        noticeText = (error as NSError).localizedDescription
    }

    private func ensurePathVisibleInTree(_ url: URL) {
        var didChangeTree = false

        guard url.path != "/" else {
            expandedPaths.insert("/")
            return
        }

        expandedPaths.insert("/")
        var cursor = rootNode

        for component in url.pathComponents.dropFirst() {
            let childURL = cursor.url
                .appendingPathComponent(component, isDirectory: true)
                .standardizedFileURL

            let next: FolderNode

            if let existing = cursor.children.first(where: { $0.url.path == childURL.path }) {
                next = existing
            } else {
                let injectedNode = FolderNode(url: childURL, displayName: component)
                cursor.children.append(injectedNode)
                cursor.children.sort {
                    $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
                }
                didChangeTree = true
                next = injectedNode
            }

            expandedPaths.insert(cursor.url.path)
            cursor = next
        }

        if didChangeTree {
            markSidebarTreeChanged()
        }
    }

    private func handleHiddenFileVisibilityChange() {
        rootNode = FolderNode(
            url: Self.fileSystemRootURL,
            displayName: "/",
            childrenLoaded: false
        )
        markSidebarTreeChanged()
        loadChildren(of: rootNode)
        selectedTreePath = currentDirectory.path
        ensurePathVisibleInTree(currentDirectory)
        reloadCurrentDirectoryContents()
    }

    private func shouldPreserveTreeNode(_ node: FolderNode) -> Bool {
        let currentPath = currentDirectory.path
        return node.url.path == currentPath || currentPath.hasPrefix(node.url.path + "/")
    }

    private func invalidateNode(at url: URL) {
        resetLoadState(node: rootNode, targetPath: url.standardizedFileURL.path)
        markSidebarTreeChanged()
    }

    private func markSidebarTreeChanged() {
        sidebarTreeRevision &+= 1
    }

    private func resetLoadState(node: FolderNode, targetPath: String) {
        if targetPath == "/" || node.url.path == targetPath || targetPath.hasPrefix(node.url.path + "/") {
            let existingChildren = node.children
            node.childrenLoaded = false
            node.children = []

            if node.url.path == targetPath {
                return
            }

            for child in existingChildren {
                resetLoadState(node: child, targetPath: targetPath)
            }
        }
    }

    private func state(for failure: FileAccessFailure) -> AccessState {
        switch failure {
        case .permissionDenied:
            return .restricted
        case .notFound:
            return .unavailable
        case .other:
            return .unavailable
        }
    }
}
