import Foundation
import Testing
@testable import Spruce

@Suite
struct FileOperationServiceTests {
    private let service = FileOperationService()

    @Test
    func copyKeepBothCreatesDuplicateStyleName() throws {
        try withTemporaryDirectory { directoryURL in
            let sourceDirectoryURL = directoryURL.appendingPathComponent("source", isDirectory: true)
            let destinationDirectoryURL = directoryURL.appendingPathComponent("destination", isDirectory: true)
            try FileManager.default.createDirectory(
                at: sourceDirectoryURL,
                withIntermediateDirectories: true,
                attributes: nil
            )
            try FileManager.default.createDirectory(
                at: destinationDirectoryURL,
                withIntermediateDirectories: true,
                attributes: nil
            )

            let sourceURL = try makeFile(
                named: "alpha.txt",
                in: sourceDirectoryURL,
                contents: Data("alpha".utf8)
            )
            _ = try makeFile(
                named: "alpha.txt",
                in: destinationDirectoryURL,
                contents: Data("existing".utf8)
            )

            let copiedURL = try service.copyItem(
                at: sourceURL,
                toDirectory: destinationDirectoryURL,
                conflictChoice: .keepBoth
            )

            #expect(copiedURL.lastPathComponent == "alpha copy.txt")
            #expect(FileManager.default.fileExists(atPath: copiedURL.path))
        }
    }

    @Test
    func copyReplacePreservesExistingDestinationWhenReplacementFails() throws {
        let service = FileOperationService(fileSystem: ReplaceFailureFileSystem())

        try withTemporaryDirectory { directoryURL in
            let sourceDirectoryURL = directoryURL.appendingPathComponent("source", isDirectory: true)
            let destinationDirectoryURL = directoryURL.appendingPathComponent("destination", isDirectory: true)
            try FileManager.default.createDirectory(
                at: sourceDirectoryURL,
                withIntermediateDirectories: true,
                attributes: nil
            )
            try FileManager.default.createDirectory(
                at: destinationDirectoryURL,
                withIntermediateDirectories: true,
                attributes: nil
            )

            let sourceURL = try makeFile(
                named: "alpha.txt",
                in: sourceDirectoryURL,
                contents: Data("new".utf8)
            )
            let existingURL = try makeFile(
                named: "alpha.txt",
                in: destinationDirectoryURL,
                contents: Data("old".utf8)
            )

            do {
                _ = try service.copyItem(
                    at: sourceURL,
                    toDirectory: destinationDirectoryURL,
                    conflictChoice: .replace
                )
                Issue.record("Expected the replacement commit to fail.")
            } catch {}

            #expect(try readString(from: sourceURL) == "new")
            #expect(try readString(from: existingURL) == "old")
            let destinationContents = try FileManager.default.contentsOfDirectory(atPath: destinationDirectoryURL.path)
            #expect(destinationContents.sorted() == ["alpha.txt"])
        }
    }

    @Test
    func renameCaseOnlyNameChangeKeepsTheOriginalItem() throws {
        try withTemporaryDirectory { directoryURL in
            let sourceURL = try makeFile(
                named: "alpha.txt",
                in: directoryURL,
                contents: Data("new".utf8)
            )

            let renamedURL = try service.renameItem(
                at: sourceURL,
                to: "ALPHA.txt"
            )

            #expect(renamedURL.lastPathComponent == "ALPHA.txt")
            #expect(FileManager.default.fileExists(atPath: renamedURL.path))
            #expect(try readString(from: renamedURL) == "new")
            let directoryContents = try FileManager.default.contentsOfDirectory(atPath: directoryURL.path)
            #expect(directoryContents.sorted() == ["ALPHA.txt"])
        }
    }

    @Test
    func createFolderKeepBothCreatesCopyName() throws {
        try withTemporaryDirectory { directoryURL in
            try FileManager.default.createDirectory(
                at: directoryURL.appendingPathComponent("Folder", isDirectory: true),
                withIntermediateDirectories: false,
                attributes: nil
            )

            let createdURL = try service.createFolder(
                named: "Folder",
                in: directoryURL,
                conflictChoice: .keepBoth
            )

            #expect(createdURL.lastPathComponent == "Folder copy")
            #expect(FileManager.default.fileExists(atPath: createdURL.path))
        }
    }

    @Test
    func renameReplaceRevalidatesTheConflictingItemBeforeReplacing() throws {
        try withTemporaryDirectory { directoryURL in
            let sourceURL = try makeFile(
                named: "alpha.txt",
                in: directoryURL,
                contents: Data("new".utf8)
            )
            let existingURL = try makeFile(
                named: "beta.txt",
                in: directoryURL,
                contents: Data("old".utf8)
            )

            let capturedConflict: FileOperationConflict
            do {
                _ = try service.renameItem(at: sourceURL, to: "beta.txt")
                Issue.record("Expected a rename conflict.")
                return
            } catch let FileOperationServiceError.conflict(conflict) {
                capturedConflict = conflict
            }

            try Data("updated".utf8).write(to: existingURL, options: .atomic)

            do {
                _ = try service.renameItem(
                    at: sourceURL,
                    to: "beta.txt",
                    conflictChoice: .replace,
                    expectedConflict: capturedConflict
                )
                Issue.record("Expected the stale conflict to be rejected.")
            } catch let FileOperationServiceError.conflict(conflict) {
                #expect(conflict.existingItemURL.lastPathComponent == "beta.txt")
            }

            #expect(try readString(from: sourceURL) == "new")
            #expect(try readString(from: existingURL) == "updated")
        }
    }

    @Test
    func renameRejectsDotAndDotDotNames() throws {
        try withTemporaryDirectory { directoryURL in
            let sourceURL = try makeFile(named: "alpha.txt", in: directoryURL)

            for invalidName in [".", ".."] {
                do {
                    _ = try service.renameItem(at: sourceURL, to: invalidName)
                    Issue.record("Expected \(invalidName) to be rejected.")
                } catch FileOperationServiceError.invalidName {
                } catch {
                    Issue.record("Unexpected error for \(invalidName): \(error)")
                }
            }
        }
    }

    @Test
    func createFolderRejectsDotAndDotDotNames() throws {
        try withTemporaryDirectory { directoryURL in
            for invalidName in [".", ".."] {
                do {
                    _ = try service.createFolder(named: invalidName, in: directoryURL)
                    Issue.record("Expected \(invalidName) to be rejected.")
                } catch FileOperationServiceError.invalidName {
                } catch {
                    Issue.record("Unexpected error for \(invalidName): \(error)")
                }
            }
        }
    }

    @Test
    func loadDetailsIncludesUnixPermissionFormatting() throws {
        try withTemporaryDirectory { directoryURL in
            let fileURL = try makeFile(named: "secure.txt", in: directoryURL)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o640],
                ofItemAtPath: fileURL.path
            )

            let details = try service.loadDetails(for: fileURL)

            #expect(details.name == "secure.txt")
            #expect(details.permissionsOctal == "640")
            #expect(details.permissionsSymbolic == "rw-r-----")
        }
    }

    @Test
    func foldersCannotBeMovedIntoThemselves() throws {
        try withTemporaryDirectory { directoryURL in
            let folderURL = directoryURL.appendingPathComponent("folder", isDirectory: true)
            let childURL = folderURL.appendingPathComponent("child", isDirectory: true)
            try FileManager.default.createDirectory(
                at: childURL,
                withIntermediateDirectories: true,
                attributes: nil
            )

            #expect(service.canTransferItem(at: folderURL, toDirectory: folderURL) == false)
            #expect(service.canTransferItem(at: folderURL, toDirectory: childURL) == false)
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

    @discardableResult
    private func makeFile(
        named name: String,
        in directoryURL: URL,
        contents: Data = Data("test".utf8)
    ) throws -> URL {
        let fileURL = directoryURL.appendingPathComponent(name)
        #expect(FileManager.default.createFile(atPath: fileURL.path, contents: contents))
        return fileURL
    }

    private func readString(from url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        return String(decoding: data, as: UTF8.self)
    }
}

private struct ReplaceFailureFileSystem: FileSystemAccess {
    private let fileManager = FileManager.default

    func copyItem(at sourceURL: URL, to destinationURL: URL) throws {
        try fileManager.copyItem(at: sourceURL, to: destinationURL)
    }

    func moveItem(at sourceURL: URL, to destinationURL: URL) throws {
        try fileManager.moveItem(at: sourceURL, to: destinationURL)
    }

    func createDirectory(
        at url: URL,
        withIntermediateDirectories createIntermediates: Bool,
        attributes: [FileAttributeKey: Any]?
    ) throws {
        try fileManager.createDirectory(
            at: url,
            withIntermediateDirectories: createIntermediates,
            attributes: attributes
        )
    }

    func removeItem(at url: URL) throws {
        try fileManager.removeItem(at: url)
    }

    func replaceItem(
        at originalItemURL: URL,
        withItemAt newItemURL: URL,
        backupItemName: String?,
        options: FileManager.ItemReplacementOptions
    ) throws -> URL? {
        throw CocoaError(.fileWriteUnknown)
    }

    func trashItem(at url: URL, resultingItemURL: AutoreleasingUnsafeMutablePointer<NSURL?>?) throws {
        try fileManager.trashItem(at: url, resultingItemURL: resultingItemURL)
    }

    func attributesOfItem(atPath path: String) throws -> [FileAttributeKey: Any] {
        try fileManager.attributesOfItem(atPath: path)
    }

    func fileExists(atPath path: String) -> Bool {
        fileManager.fileExists(atPath: path)
    }
}
