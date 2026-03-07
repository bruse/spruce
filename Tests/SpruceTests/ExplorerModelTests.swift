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

    private func makeFile(named name: String, in directoryURL: URL) throws {
        let fileURL = directoryURL.appendingPathComponent(name)
        let data = Data("test".utf8)
        XCTAssertTrue(FileManager.default.createFile(atPath: fileURL.path, contents: data))
    }

    private func makeDirectory(named name: String, in directoryURL: URL) throws {
        try FileManager.default.createDirectory(
            at: directoryURL.appendingPathComponent(name, isDirectory: true),
            withIntermediateDirectories: true,
            attributes: nil
        )
    }
}
