import Foundation
import Testing
@testable import Spruce

@Suite
struct FileItemSorterTests {
    @Test
    func directoriesSortAheadOfFiles() {
        let items = [
            FileItem(
                url: URL(fileURLWithPath: "/tmp/file.txt"),
                name: "file.txt",
                kind: "Text Document",
                isDirectory: false,
                size: 64,
                modifiedAt: nil
            ),
            FileItem(
                url: URL(fileURLWithPath: "/tmp/folder"),
                name: "folder",
                kind: "Folder",
                isDirectory: true,
                size: nil,
                modifiedAt: nil
            ),
        ]

        let sorted = FileItemSorter.sort(items, column: .name, ascending: true)

        #expect(sorted.map(\.name) == ["folder", "file.txt"])
    }

    @Test
    func nameSortingUsesLocalizedStandardCompare() {
        let items = [
            FileItem(
                url: URL(fileURLWithPath: "/tmp/File 10"),
                name: "File 10",
                kind: "Folder",
                isDirectory: true,
                size: nil,
                modifiedAt: nil
            ),
            FileItem(
                url: URL(fileURLWithPath: "/tmp/File 2"),
                name: "File 2",
                kind: "Folder",
                isDirectory: true,
                size: nil,
                modifiedAt: nil
            ),
        ]

        let sorted = FileItemSorter.sort(items, column: .name, ascending: true)

        #expect(sorted.map(\.name) == ["File 2", "File 10"])
    }
}
