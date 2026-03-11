import Foundation
import Testing
@testable import Spruce

@MainActor
@Suite
struct ExplorerModelTests {
    @Test
    func hiddenItemsAreHiddenByDefaultAndShownWhenEnabled() throws {
        try withTemporaryDirectory { directoryURL in
            try makeFile(named: "visible.txt", in: directoryURL)
            try makeFile(named: ".hidden.txt", in: directoryURL)
            try makeDirectory(named: "visible-folder", in: directoryURL)
            try makeDirectory(named: ".hidden-folder", in: directoryURL)

            let model = ExplorerModel(launchURL: directoryURL)

            #expect(model.showsHiddenFiles == false)
            #expect(Set(model.displayedItems.map(\.name)) == Set(["visible-folder", "visible.txt"]))

            model.showsHiddenFiles = true

            #expect(
                Set(model.displayedItems.map(\.name)) ==
                    Set([".hidden-folder", ".hidden.txt", "visible-folder", "visible.txt"])
            )
        }
    }

    @Test
    func sidebarFolderLoadingRespectsHiddenFilesToggle() throws {
        try withTemporaryDirectory { directoryURL in
            try makeDirectory(named: "visible-folder", in: directoryURL)
            try makeDirectory(named: ".hidden-folder", in: directoryURL)

            let model = ExplorerModel(launchURL: directoryURL)
            let hiddenOffNode = FolderNode(url: directoryURL)

            #expect(model.loadChildren(of: hiddenOffNode) == true)
            #expect(hiddenOffNode.children.map(\.displayName) == ["visible-folder"])

            model.showsHiddenFiles = true

            let hiddenOnNode = FolderNode(url: directoryURL)
            #expect(model.loadChildren(of: hiddenOnNode) == true)
            #expect(
                Set(hiddenOnNode.children.map(\.displayName)) ==
                    Set([".hidden-folder", "visible-folder"])
            )
        }
    }

    @Test
    func sidebarTreatsSymlinkedDirectoriesAsFolders() throws {
        try withTemporaryDirectory { directoryURL in
            try makeDirectory(named: "real-folder", in: directoryURL)

            let symlinkURL = directoryURL.appendingPathComponent("linked-folder")
            try FileManager.default.createSymbolicLink(
                at: symlinkURL,
                withDestinationURL: directoryURL.appendingPathComponent("real-folder", isDirectory: true)
            )

            let model = ExplorerModel(launchURL: directoryURL)
            let node = FolderNode(url: directoryURL)

            #expect(model.loadChildren(of: node) == true)
            #expect(Set(node.children.map(\.displayName)) == Set(["linked-folder", "real-folder"]))
        }
    }

    @Test
    func togglingHiddenFilesKeepsSidebarRootAnchoredAtFilesystemRoot() {
        let launchURL = URL(fileURLWithPath: "/Users/tester/Documents", isDirectory: true)
        let fileSystem = FileSystemService { url in
            switch url.standardizedFileURL.path {
            case "/":
                return [
                    makeDirectoryItem(at: "/Applications"),
                    makeDirectoryItem(at: "/Users"),
                    makeDirectoryItem(at: "/Volumes"),
                ]
            case "/Users":
                return [makeDirectoryItem(at: "/Users/tester")]
            case "/Users/tester":
                return [makeDirectoryItem(at: "/Users/tester/Documents")]
            case "/Users/tester/Documents":
                return []
            default:
                Issue.record("Unexpected directory lookup for \(url.path)")
                return []
            }
        }

        let model = ExplorerModel(
            launchURL: launchURL,
            fileSystem: fileSystem,
            homeDirectory: URL(fileURLWithPath: "/Users/tester", isDirectory: true)
        )

        #expect(Set(model.rootNode.children.map(\.url.path)) == Set(["/Applications", "/Users", "/Volumes"]))

        model.showsHiddenFiles = true

        #expect(Set(model.rootNode.children.map(\.url.path)) == Set(["/Applications", "/Users", "/Volumes"]))
        #expect(model.rootNode.children.first?.displayName != "tester")
    }

    @Test
    func zeroByteSelectionOmitsSizeDescription() throws {
        try withTemporaryDirectory { directoryURL in
            try makeFile(named: "empty.txt", in: directoryURL, contents: Data())

            let model = ExplorerModel(launchURL: directoryURL)
            let index = try #require(
                model.displayedItems.firstIndex { $0.name == "empty.txt" }
            )

            model.selectItems(at: IndexSet(integer: index))

            #expect(model.statusText == "1 selected")
        }
    }

    @Test
    func restoreFilterSessionRestoresFilterAndSelection() throws {
        try withTemporaryDirectory { directoryURL in
            try makeFile(named: "alpha.txt", in: directoryURL)
            try makeFile(named: "beta.txt", in: directoryURL)

            let model = ExplorerModel(launchURL: directoryURL)
            let alphaIndex = try #require(
                model.displayedItems.firstIndex { $0.name == "alpha.txt" }
            )

            model.selectItems(at: IndexSet(integer: alphaIndex))
            model.filterText = "alpha"
            model.beginFilterSession(returnFocusTo: .fileList)

            model.filterText = "beta"

            let restoration = model.restoreFilterSession()

            #expect(restoration.didRestore == true)
            #expect(restoration.focusTarget == .fileList)
            #expect(model.filterText == "alpha")
            #expect(
                model.selectedItemPaths ==
                    Set(model.displayedItems.map(\.url.path))
            )
        }
    }

    @Test
    func navigatingToNewFolderClearsFilter() throws {
        try withTemporaryDirectory { directoryURL in
            try makeFile(named: "root-only.txt", in: directoryURL)
            try makeDirectory(named: "child", in: directoryURL)
            try makeFile(
                named: "inside.txt",
                in: directoryURL.appendingPathComponent("child", isDirectory: true)
            )

            let model = ExplorerModel(launchURL: directoryURL)
            let childURL = directoryURL.appendingPathComponent("child", isDirectory: true)

            model.filterText = "root-only"
            model.selectTreeNode(childURL)

            #expect(model.currentDirectory == childURL.standardizedFileURL)
            #expect(model.currentDirectoryDisplayName == "child")
            #expect(model.filterText == "")
            #expect(model.displayedItems.map(\.name) == ["inside.txt"])
        }
    }

    @Test
    func displayNameUsesFolderNameAndRootSlash() {
        #expect(URL(fileURLWithPath: "/").spruceDisplayName == "/")
        #expect(URL(fileURLWithPath: "/Users/tester/Documents").spruceDisplayName == "Documents")
    }

    @Test
    func revisitingMaterializedSidebarPathKeepsTreeRevisionStable() throws {
        try withTemporaryDirectory { directoryURL in
            try makeDirectory(named: "child", in: directoryURL)
            let childURL = directoryURL.appendingPathComponent("child", isDirectory: true)

            let model = ExplorerModel(launchURL: directoryURL)
            let initialRevision = model.currentSidebarTreeRevision

            model.selectTreeNode(childURL)
            let revisionAfterFirstVisit = model.currentSidebarTreeRevision

            model.selectTreeNode(directoryURL)
            let revisionAfterReturning = model.currentSidebarTreeRevision

            model.selectTreeNode(childURL)

            #expect(revisionAfterFirstVisit > initialRevision)
            #expect(revisionAfterReturning == revisionAfterFirstVisit)
            #expect(model.currentSidebarTreeRevision == revisionAfterFirstVisit)
        }
    }

    @Test
    func refreshingCurrentFolderKeepsFilter() throws {
        try withTemporaryDirectory { directoryURL in
            try makeFile(named: "alpha.txt", in: directoryURL)
            try makeFile(named: "beta.txt", in: directoryURL)

            let model = ExplorerModel(launchURL: directoryURL)

            model.filterText = "alpha"
            model.refreshCurrentDirectory()

            #expect(model.filterText == "alpha")
            #expect(model.displayedItems.map(\.name) == ["alpha.txt"])
        }
    }

    @Test
    func copyPasteKeepsPendingTransferAndCopiesIntoDestinationFolder() throws {
        try withTemporaryDirectory { directoryURL in
            let sourceURL = directoryURL.appendingPathComponent("source", isDirectory: true)
            let destinationURL = directoryURL.appendingPathComponent("destination", isDirectory: true)
            try FileManager.default.createDirectory(
                at: sourceURL,
                withIntermediateDirectories: true,
                attributes: nil
            )
            try FileManager.default.createDirectory(
                at: destinationURL,
                withIntermediateDirectories: true,
                attributes: nil
            )
            try makeFile(named: "alpha.txt", in: sourceURL)

            let model = ExplorerModel(launchURL: sourceURL)
            let alphaIndex = try #require(
                model.displayedItems.firstIndex { $0.name == "alpha.txt" }
            )

            model.selectItems(at: IndexSet(integer: alphaIndex))
            model.copySelection()
            model.selectTreeNode(destinationURL)
            model.pasteIntoCurrentDirectory()

            #expect(model.currentDirectory == destinationURL.standardizedFileURL)
            #expect(model.canPaste == true)
            #expect(model.displayedItems.map(\.name) == ["alpha.txt"])
            #expect(
                FileManager.default.fileExists(
                    atPath: destinationURL.appendingPathComponent("alpha.txt").path
                )
            )
            #expect(
                FileManager.default.fileExists(
                    atPath: sourceURL.appendingPathComponent("alpha.txt").path
                )
            )
        }
    }

    @Test
    func cutPasteClearsPendingTransferAndMovesIntoDestinationFolder() throws {
        try withTemporaryDirectory { directoryURL in
            let sourceURL = directoryURL.appendingPathComponent("source", isDirectory: true)
            let destinationURL = directoryURL.appendingPathComponent("destination", isDirectory: true)
            try FileManager.default.createDirectory(
                at: sourceURL,
                withIntermediateDirectories: true,
                attributes: nil
            )
            try FileManager.default.createDirectory(
                at: destinationURL,
                withIntermediateDirectories: true,
                attributes: nil
            )
            try makeFile(named: "alpha.txt", in: sourceURL)

            let model = ExplorerModel(launchURL: sourceURL)
            let alphaIndex = try #require(
                model.displayedItems.firstIndex { $0.name == "alpha.txt" }
            )

            model.selectItems(at: IndexSet(integer: alphaIndex))
            model.cutSelection()
            model.selectTreeNode(destinationURL)
            model.pasteIntoCurrentDirectory()

            #expect(model.canPaste == false)
            #expect(model.displayedItems.map(\.name) == ["alpha.txt"])
            #expect(
                FileManager.default.fileExists(
                    atPath: destinationURL.appendingPathComponent("alpha.txt").path
                )
            )
            #expect(
                FileManager.default.fileExists(
                    atPath: sourceURL.appendingPathComponent("alpha.txt").path
                ) == false
            )
        }
    }

    @Test
    func nonFolderDropTargetsResolveToCurrentDirectory() throws {
        try withTemporaryDirectory { directoryURL in
            try makeDirectory(named: "child", in: directoryURL)
            try makeFile(named: "alpha.txt", in: directoryURL)

            let model = ExplorerModel(launchURL: directoryURL)
            let folderIndex = try #require(
                model.displayedItems.firstIndex { $0.name == "child" }
            )
            let fileIndex = try #require(
                model.displayedItems.firstIndex { $0.name == "alpha.txt" }
            )

            #expect(
                model.resolvedTableDropDestinationDirectory(for: folderIndex) ==
                    directoryURL.appendingPathComponent("child", isDirectory: true).standardizedFileURL
            )
            #expect(model.resolvedTableDropDestinationDirectory(for: fileIndex) == directoryURL.standardizedFileURL)
            #expect(model.resolvedTableDropDestinationDirectory(for: nil) == directoryURL.standardizedFileURL)
        }
    }

    @Test
    func homeNavigationUsesConfiguredHomeDirectory() throws {
        try withTemporaryDirectory { directoryURL in
            let homeURL = directoryURL.appendingPathComponent("home", isDirectory: true)
            try FileManager.default.createDirectory(
                at: homeURL,
                withIntermediateDirectories: true,
                attributes: nil
            )

            let model = ExplorerModel(
                launchURL: directoryURL,
                homeDirectory: homeURL
            )

            model.goHome()

            #expect(model.currentDirectory == homeURL.standardizedFileURL)
            #expect(model.canGoBack == true)
            #expect(model.canGoForward == false)
            #expect(model.isAtHomeDirectory == true)
        }
    }

    @Test
    func backAndForwardNavigationTraverseHistory() throws {
        try withTemporaryDirectory { directoryURL in
            try makeDirectory(named: "alpha", in: directoryURL)
            try makeDirectory(named: "beta", in: directoryURL)

            let alphaURL = directoryURL.appendingPathComponent("alpha", isDirectory: true)
            let betaURL = directoryURL.appendingPathComponent("beta", isDirectory: true)
            let model = ExplorerModel(launchURL: directoryURL)

            model.selectTreeNode(alphaURL)
            model.selectTreeNode(betaURL)

            #expect(model.currentDirectory == betaURL.standardizedFileURL)
            #expect(model.canGoBack == true)
            #expect(model.canGoForward == false)

            model.goBack()

            #expect(model.currentDirectory == alphaURL.standardizedFileURL)
            #expect(model.canGoBack == true)
            #expect(model.canGoForward == true)

            model.goBack()

            #expect(model.currentDirectory == directoryURL.standardizedFileURL)
            #expect(model.canGoBack == false)
            #expect(model.canGoForward == true)

            model.goForward()

            #expect(model.currentDirectory == alphaURL.standardizedFileURL)
            #expect(model.canGoBack == true)
            #expect(model.canGoForward == true)
        }
    }

    @Test
    func openDisplayedItemNavigatesIntoSelectedFolder() throws {
        try withTemporaryDirectory { directoryURL in
            try makeDirectory(named: "child", in: directoryURL)
            try makeFile(
                named: "inside.txt",
                in: directoryURL.appendingPathComponent("child", isDirectory: true)
            )

            let model = ExplorerModel(launchURL: directoryURL)
            let childIndex = try #require(
                model.displayedItems.firstIndex { $0.name == "child" }
            )

            #expect(model.openDisplayedItem(at: childIndex) == true)
            #expect(
                model.currentDirectory ==
                    directoryURL.appendingPathComponent("child", isDirectory: true).standardizedFileURL
            )
            #expect(model.displayedItems.map(\.name) == ["inside.txt"])
        }
    }

    private func withTemporaryDirectory(
        _ body: (URL) throws -> Void
    ) throws {
        let directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true,
            attributes: nil
        )
        defer {
            try? FileManager.default.removeItem(at: directoryURL)
        }

        try body(directoryURL)
    }

    private func makeFile(
        named name: String,
        in directoryURL: URL,
        contents: Data = Data("test".utf8)
    ) throws {
        let fileURL = directoryURL.appendingPathComponent(name)
        #expect(FileManager.default.createFile(atPath: fileURL.path, contents: contents))
    }

    private func makeDirectory(named name: String, in directoryURL: URL) throws {
        try FileManager.default.createDirectory(
            at: directoryURL.appendingPathComponent(name, isDirectory: true),
            withIntermediateDirectories: true,
            attributes: nil
        )
    }

    private func makeDirectoryItem(at path: String) -> FileItem {
        let url = URL(fileURLWithPath: path, isDirectory: true)
        return FileItem(
            url: url,
            name: url.lastPathComponent,
            kind: "Folder",
            isDirectory: true,
            size: nil,
            modifiedAt: nil
        )
    }
}
