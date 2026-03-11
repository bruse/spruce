import Foundation
import Testing
@testable import Spruce

@Suite
struct FileKindResolverTests {
    @Test
    func fallsBackToPosixKindForExecutableFiles() throws {
        try withTemporaryDirectory { directoryURL in
            let executableURL = directoryURL.appendingPathComponent("tool")
            #expect(FileManager.default.createFile(
                atPath: executableURL.path,
                contents: Data("#!/bin/sh\nexit 0\n".utf8)
            ))
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755],
                ofItemAtPath: executableURL.path
            )

            #expect(
                FileKindResolver.displayKind(
                    at: executableURL,
                    localizedTypeDescription: nil,
                    isDirectory: false
                ) == "Executable File"
            )
        }
    }

    @Test
    func fallsBackToPosixKindForDirectorySymlinks() throws {
        try withTemporaryDirectory { directoryURL in
            let folderURL = directoryURL.appendingPathComponent("folder", isDirectory: true)
            try FileManager.default.createDirectory(
                at: folderURL,
                withIntermediateDirectories: false,
                attributes: nil
            )

            let symlinkURL = directoryURL.appendingPathComponent("folder-link")
            try FileManager.default.createSymbolicLink(
                at: symlinkURL,
                withDestinationURL: folderURL
            )

            #expect(
                FileKindResolver.isNavigableDirectory(
                    at: symlinkURL,
                    isDirectory: false,
                    isSymbolicLink: true
                )
            )
            #expect(
                FileKindResolver.displayKind(
                    at: symlinkURL,
                    localizedTypeDescription: nil,
                    isDirectory: true
                ) == "Directory Link"
            )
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
}
