import Foundation
import XCTest
@testable import Spruce

@MainActor
final class ExplorerModelTests: XCTestCase {
    func testHiddenItemsAreHiddenByDefaultAndShownWhenEnabled() throws {
        let directoryURL = try makeTemporaryDirectory()
        try makeFile(named: "visible.txt", in: directoryURL)
        try makeFile(named: ".hidden.txt", in: directoryURL)
        try makeDirectory(named: "visible-folder", in: directoryURL)
        try makeDirectory(named: ".hidden-folder", in: directoryURL)

        let model = ExplorerModel(launchURL: directoryURL)

        XCTAssertFalse(model.showsHiddenFiles)
        XCTAssertEqual(Set(model.displayedItems.map(\.name)), ["visible-folder", "visible.txt"])

        model.showsHiddenFiles = true

        XCTAssertEqual(
            Set(model.displayedItems.map(\.name)),
            [".hidden-folder", ".hidden.txt", "visible-folder", "visible.txt"]
        )
    }

    func testSidebarFolderLoadingRespectsHiddenFilesToggle() throws {
        let directoryURL = try makeTemporaryDirectory()
        try makeDirectory(named: "visible-folder", in: directoryURL)
        try makeDirectory(named: ".hidden-folder", in: directoryURL)

        let model = ExplorerModel(launchURL: directoryURL)
        let hiddenOffNode = FolderNode(url: directoryURL)

        XCTAssertTrue(model.loadChildren(of: hiddenOffNode))
        XCTAssertEqual(hiddenOffNode.children.map(\.displayName), ["visible-folder"])

        model.showsHiddenFiles = true

        let hiddenOnNode = FolderNode(url: directoryURL)
        XCTAssertTrue(model.loadChildren(of: hiddenOnNode))
        XCTAssertEqual(
            Set(hiddenOnNode.children.map(\.displayName)),
            [".hidden-folder", "visible-folder"]
        )
    }

    func testZeroByteSelectionOmitsSizeDescription() throws {
        let directoryURL = try makeTemporaryDirectory()
        try makeFile(named: "empty.txt", in: directoryURL, contents: Data())

        let model = ExplorerModel(launchURL: directoryURL)
        let index = try XCTUnwrap(
            model.displayedItems.firstIndex { $0.name == "empty.txt" }
        )

        model.selectItems(at: IndexSet(integer: index))

        XCTAssertEqual(model.statusText, "1 selected")
    }

    func testRestoreFilterSessionRestoresFilterAndSelection() throws {
        let directoryURL = try makeTemporaryDirectory()
        try makeFile(named: "alpha.txt", in: directoryURL)
        try makeFile(named: "beta.txt", in: directoryURL)

        let model = ExplorerModel(launchURL: directoryURL)
        let alphaIndex = try XCTUnwrap(
            model.displayedItems.firstIndex { $0.name == "alpha.txt" }
        )

        model.selectItems(at: IndexSet(integer: alphaIndex))
        model.filterText = "alpha"
        model.beginFilterSession(returnFocusTo: .fileList)

        model.filterText = "beta"

        let restoration = model.restoreFilterSession()

        XCTAssertTrue(restoration.didRestore)
        XCTAssertEqual(restoration.focusTarget, .fileList)
        XCTAssertEqual(model.filterText, "alpha")
        XCTAssertEqual(
            model.selectedItemPaths,
            Set(model.displayedItems.map(\.url.path))
        )
    }

    func testNavigatingToNewFolderClearsFilter() throws {
        let directoryURL = try makeTemporaryDirectory()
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

        XCTAssertEqual(model.currentDirectory, childURL.standardizedFileURL)
        XCTAssertEqual(model.currentDirectoryDisplayName, "child")
        XCTAssertEqual(model.filterText, "")
        XCTAssertEqual(model.displayedItems.map(\.name), ["inside.txt"])
    }

    func testDisplayNameUsesFolderNameAndRootSlash() {
        XCTAssertEqual(URL(fileURLWithPath: "/").spruceDisplayName, "/")
        XCTAssertEqual(URL(fileURLWithPath: "/Users/tester/Documents").spruceDisplayName, "Documents")
    }

    func testRefreshingCurrentFolderKeepsFilter() throws {
        let directoryURL = try makeTemporaryDirectory()
        try makeFile(named: "alpha.txt", in: directoryURL)
        try makeFile(named: "beta.txt", in: directoryURL)

        let model = ExplorerModel(launchURL: directoryURL)

        model.filterText = "alpha"

        model.refreshCurrentDirectory()

        XCTAssertEqual(model.filterText, "alpha")
        XCTAssertEqual(model.displayedItems.map(\.name), ["alpha.txt"])
    }

    func testOpenDisplayedItemNavigatesIntoSelectedFolder() throws {
        let directoryURL = try makeTemporaryDirectory()
        try makeDirectory(named: "child", in: directoryURL)
        try makeFile(
            named: "inside.txt",
            in: directoryURL.appendingPathComponent("child", isDirectory: true)
        )

        let model = ExplorerModel(launchURL: directoryURL)
        let childIndex = try XCTUnwrap(
            model.displayedItems.firstIndex { $0.name == "child" }
        )

        XCTAssertTrue(model.openDisplayedItem(at: childIndex))
        XCTAssertEqual(
            model.currentDirectory,
            directoryURL.appendingPathComponent("child", isDirectory: true).standardizedFileURL
        )
        XCTAssertEqual(model.displayedItems.map(\.name), ["inside.txt"])
    }

    private func makeTemporaryDirectory() throws -> URL {
        let directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true,
            attributes: nil
        )
        addTeardownBlock {
            try? FileManager.default.removeItem(at: directoryURL)
        }
        return directoryURL
    }

    private func makeFile(named name: String, in directoryURL: URL, contents: Data = Data("test".utf8)) throws {
        let fileURL = directoryURL.appendingPathComponent(name)
        XCTAssertTrue(FileManager.default.createFile(atPath: fileURL.path, contents: contents))
    }

    private func makeDirectory(named name: String, in directoryURL: URL) throws {
        try FileManager.default.createDirectory(
            at: directoryURL.appendingPathComponent(name, isDirectory: true),
            withIntermediateDirectories: true,
            attributes: nil
        )
    }
}
