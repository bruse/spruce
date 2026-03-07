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
}
