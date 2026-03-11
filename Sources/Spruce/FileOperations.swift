import AppKit
import Foundation

protocol FileSystemAccess {
    func copyItem(at sourceURL: URL, to destinationURL: URL) throws
    func moveItem(at sourceURL: URL, to destinationURL: URL) throws
    func createDirectory(
        at url: URL,
        withIntermediateDirectories createIntermediates: Bool,
        attributes: [FileAttributeKey: Any]?
    ) throws
    func removeItem(at url: URL) throws
    func replaceItem(
        at originalItemURL: URL,
        withItemAt newItemURL: URL,
        backupItemName: String?,
        options: FileManager.ItemReplacementOptions
    ) throws -> URL?
    func trashItem(at url: URL, resultingItemURL: AutoreleasingUnsafeMutablePointer<NSURL?>?) throws
    func attributesOfItem(atPath path: String) throws -> [FileAttributeKey: Any]
    func fileExists(atPath path: String) -> Bool
}

private struct DefaultFileSystemAccess: FileSystemAccess {
    private let fileManager: FileManager

    init(fileManager: FileManager) {
        self.fileManager = fileManager
    }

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
        try fileManager.replaceItemAt(
            originalItemURL,
            withItemAt: newItemURL,
            backupItemName: backupItemName,
            options: options
        )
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

enum FileTransferOperation: String, Equatable {
    case copy
    case move
}

enum FileConflictChoice: Equatable {
    case replace
    case keepBoth
    case cancel
}

enum FileMutationKind: String, Equatable {
    case copy
    case move
    case rename
    case createFolder
}

fileprivate struct FileSystemItemSnapshot: Equatable {
    let fileResourceIdentifier: Data?
    let generationIdentifier: Data?
    let contentModificationDate: Date?
    let fileSize: Int?
    let isDirectory: Bool
    let documentIdentifier: Int?
}

fileprivate struct FileOperationConflictSnapshot: Equatable {
    let sourceItemSnapshot: FileSystemItemSnapshot?
    let existingItemSnapshot: FileSystemItemSnapshot
}

struct FileOperationConflict: Equatable {
    let kind: FileMutationKind
    let sourceURL: URL?
    let destinationDirectoryURL: URL
    let existingItemURL: URL
    let proposedName: String
    fileprivate let snapshot: FileOperationConflictSnapshot
}

enum FileOperationServiceError: Error, LocalizedError, Equatable {
    case conflict(FileOperationConflict)
    case invalidName
    case invalidDestination(String)
    case other(String)

    var errorDescription: String? {
        switch self {
        case .conflict:
            return "A file with the same name already exists."
        case .invalidName:
            return "The provided name is invalid."
        case let .invalidDestination(message):
            return message
        case let .other(message):
            return message
        }
    }
}

struct PendingTransfer: Equatable {
    let operation: FileTransferOperation
    let sourceURLs: [URL]
}

struct FileDetails: Equatable {
    let url: URL
    let name: String
    let fullPath: String
    let kind: String
    let sizeDescription: String
    let modifiedDescription: String
    let ownerName: String?
    let groupName: String?
    let permissionsSymbolic: String
    let permissionsOctal: String
}

struct NamePromptConfiguration: Equatable {
    enum Mode: Equatable {
        case rename(sourceURL: URL)
        case createFolder(parentDirectoryURL: URL)
    }

    let title: String
    let message: String
    let submitTitle: String
    let initialValue: String
    let mode: Mode
}

struct FileOperationService {
    private let fileSystem: any FileSystemAccess

    init(fileManager: FileManager = .default) {
        self.init(fileSystem: DefaultFileSystemAccess(fileManager: fileManager))
    }

    init(fileSystem: any FileSystemAccess) {
        self.fileSystem = fileSystem
    }

    func copyItem(
        at sourceURL: URL,
        toDirectory destinationDirectoryURL: URL,
        conflictChoice: FileConflictChoice? = nil,
        expectedConflict: FileOperationConflict? = nil
    ) throws -> URL {
        try transferItem(
            at: sourceURL,
            toDirectory: destinationDirectoryURL,
            operation: .copy,
            conflictChoice: conflictChoice,
            expectedConflict: expectedConflict
        )
    }

    func moveItem(
        at sourceURL: URL,
        toDirectory destinationDirectoryURL: URL,
        conflictChoice: FileConflictChoice? = nil,
        expectedConflict: FileOperationConflict? = nil
    ) throws -> URL {
        try transferItem(
            at: sourceURL,
            toDirectory: destinationDirectoryURL,
            operation: .move,
            conflictChoice: conflictChoice,
            expectedConflict: expectedConflict
        )
    }

    func duplicateItem(at sourceURL: URL, in directoryURL: URL) throws -> URL {
        try copyItem(at: sourceURL, toDirectory: directoryURL, conflictChoice: .keepBoth)
    }

    func renameItem(
        at sourceURL: URL,
        to proposedName: String,
        conflictChoice: FileConflictChoice? = nil,
        expectedConflict: FileOperationConflict? = nil
    ) throws -> URL {
        let normalizedName = try normalizedName(from: proposedName)
        let sourceURL = sourceURL.standardizedFileURL
        guard fileSystem.fileExists(atPath: sourceURL.path) else {
            throw FileOperationServiceError.other("The source item no longer exists.")
        }

        let destinationDirectoryURL = sourceURL.deletingLastPathComponent()
        let destinationURL = try childURL(
            named: normalizedName,
            in: destinationDirectoryURL,
            isDirectory: sourceURL.hasDirectoryPath
        )

        if destinationURL.path == sourceURL.path {
            return sourceURL
        }

        if let existingItemSnapshot = try snapshotIfExists(at: destinationURL) {
            let sourceItemSnapshot = try snapshot(for: sourceURL)

            if refersToSameItem(sourceItemSnapshot, existingItemSnapshot) {
                try fileSystem.moveItem(at: sourceURL, to: destinationURL)
                return destinationURL
            }

            let conflict = makeConflict(
                kind: .rename,
                sourceURL: sourceURL,
                destinationDirectoryURL: destinationDirectoryURL,
                existingItemURL: destinationURL,
                proposedName: normalizedName,
                sourceItemSnapshot: sourceItemSnapshot,
                existingItemSnapshot: existingItemSnapshot
            )

            switch try resolveConflict(
                conflict,
                destinationDirectoryURL: destinationDirectoryURL,
                conflictChoice: conflictChoice,
                expectedConflict: expectedConflict
            ) {
            case let .use(resolvedURL):
                try fileSystem.moveItem(at: sourceURL, to: resolvedURL)
                return resolvedURL
            case .replace:
                return try replaceMovedItem(
                    at: sourceURL,
                    replacing: conflict.existingItemURL,
                    expectedConflict: conflict
                )
            }
        }

        try fileSystem.moveItem(at: sourceURL, to: destinationURL)
        return destinationURL
    }

    func createFolder(
        named proposedName: String,
        in directoryURL: URL,
        conflictChoice: FileConflictChoice? = nil,
        expectedConflict: FileOperationConflict? = nil
    ) throws -> URL {
        let normalizedName = try normalizedName(from: proposedName)
        let destinationDirectoryURL = directoryURL.standardizedFileURL
        let destinationURL = try childURL(
            named: normalizedName,
            in: destinationDirectoryURL,
            isDirectory: true
        )

        if let existingItemSnapshot = try snapshotIfExists(at: destinationURL) {
            let conflict = makeConflict(
                kind: .createFolder,
                sourceURL: nil,
                destinationDirectoryURL: destinationDirectoryURL,
                existingItemURL: destinationURL,
                proposedName: normalizedName,
                sourceItemSnapshot: nil,
                existingItemSnapshot: existingItemSnapshot
            )

            switch try resolveConflict(
                conflict,
                destinationDirectoryURL: destinationDirectoryURL,
                conflictChoice: conflictChoice,
                expectedConflict: expectedConflict
            ) {
            case let .use(resolvedURL):
                try fileSystem.createDirectory(
                    at: resolvedURL,
                    withIntermediateDirectories: false,
                    attributes: nil
                )
                return resolvedURL
            case .replace:
                return try replaceCreatedFolder(
                    at: conflict.existingItemURL,
                    expectedConflict: conflict
                )
            }
        }

        try fileSystem.createDirectory(
            at: destinationURL,
            withIntermediateDirectories: false,
            attributes: nil
        )
        return destinationURL
    }

    func trashItem(at url: URL) throws {
        var resultingItemURL: NSURL?
        try fileSystem.trashItem(
            at: url.standardizedFileURL,
            resultingItemURL: &resultingItemURL
        )
    }

    func loadDetails(for url: URL) throws -> FileDetails {
        let url = url.standardizedFileURL
        let resourceKeys: Set<URLResourceKey> = [
            .contentModificationDateKey,
            .fileSizeKey,
            .isDirectoryKey,
            .isSymbolicLinkKey,
            .nameKey,
        ]
        let values = try url.resourceValues(forKeys: resourceKeys)
        let attributes = try fileSystem.attributesOfItem(atPath: url.path)
        let permissions = (attributes[.posixPermissions] as? NSNumber)?.uint16Value ?? 0
        let isDirectory = FileKindResolver.isNavigableDirectory(
            at: url,
            isDirectory: values.isDirectory,
            isSymbolicLink: values.isSymbolicLink
        )
        let localizedTypeDescription = FileKindResolver.bestEffortLocalizedTypeDescription(at: url)
        let sizeDescription: String

        if isDirectory {
            sizeDescription = "—"
        } else if let fileSize = values.fileSize {
            sizeDescription = ByteCountFormatter.string(
                fromByteCount: Int64(fileSize),
                countStyle: .file
            )
        } else {
            sizeDescription = "—"
        }

        let modifiedDescription: String
        if let modifiedAt = values.contentModificationDate {
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .medium
            modifiedDescription = formatter.string(from: modifiedAt)
        } else {
            modifiedDescription = "—"
        }

        return FileDetails(
            url: url,
            name: values.name ?? url.lastPathComponent,
            fullPath: url.path,
            kind: FileKindResolver.displayKind(
                at: url,
                localizedTypeDescription: localizedTypeDescription,
                isDirectory: isDirectory
            ),
            sizeDescription: sizeDescription,
            modifiedDescription: modifiedDescription,
            ownerName: attributes[.ownerAccountName] as? String,
            groupName: attributes[.groupOwnerAccountName] as? String,
            permissionsSymbolic: symbolicPermissions(from: permissions),
            permissionsOctal: String(format: "%03o", permissions & 0o777)
        )
    }

    func resolvedOperationForDrag(
        preferredOperation: FileTransferOperation,
        sourceURLs: [URL],
        destinationDirectoryURL: URL
    ) -> FileTransferOperation {
        guard preferredOperation == .move else {
            return .copy
        }

        let destinationDirectoryURL = destinationDirectoryURL.standardizedFileURL
        for sourceURL in sourceURLs {
            let sourceDirectoryURL = sourceURL.standardizedFileURL.deletingLastPathComponent()
            guard isSameVolume(sourceDirectoryURL, destinationDirectoryURL) else {
                return .copy
            }
        }

        return .move
    }

    func canTransferItem(
        at sourceURL: URL,
        toDirectory destinationDirectoryURL: URL
    ) -> Bool {
        let standardizedSourceURL = sourceURL.standardizedFileURL
        let destinationDirectoryURL = destinationDirectoryURL.standardizedFileURL

        if standardizedSourceURL.path == destinationDirectoryURL.path {
            return false
        }

        guard standardizedSourceURL.hasDirectoryPath else {
            return true
        }

        return !destinationDirectoryURL.path.hasPrefix(standardizedSourceURL.path + "/")
    }

    private func transferItem(
        at sourceURL: URL,
        toDirectory destinationDirectoryURL: URL,
        operation: FileTransferOperation,
        conflictChoice: FileConflictChoice? = nil,
        expectedConflict: FileOperationConflict? = nil
    ) throws -> URL {
        let sourceURL = sourceURL.standardizedFileURL
        let destinationDirectoryURL = destinationDirectoryURL.standardizedFileURL

        guard canTransferItem(at: sourceURL, toDirectory: destinationDirectoryURL) else {
            throw FileOperationServiceError.invalidDestination(
                "The selected destination cannot contain this item."
            )
        }

        guard fileSystem.fileExists(atPath: sourceURL.path) else {
            throw FileOperationServiceError.other("The source item no longer exists.")
        }

        let destinationURL = destinationDirectoryURL
            .appendingPathComponent(sourceURL.lastPathComponent, isDirectory: sourceURL.hasDirectoryPath)
            .standardizedFileURL

        if destinationURL.path == sourceURL.path {
            switch operation {
            case .copy:
                let duplicateURL = destinationDirectoryURL
                    .appendingPathComponent(uniqueName(for: sourceURL.lastPathComponent, in: destinationDirectoryURL))
                    .standardizedFileURL
                try fileSystem.copyItem(at: sourceURL, to: duplicateURL)
                return duplicateURL
            case .move:
                return sourceURL
            }
        }

        if let existingItemSnapshot = try snapshotIfExists(at: destinationURL) {
            let conflict = makeConflict(
                kind: operation == .copy ? .copy : .move,
                sourceURL: sourceURL,
                destinationDirectoryURL: destinationDirectoryURL,
                existingItemURL: destinationURL,
                proposedName: sourceURL.lastPathComponent,
                sourceItemSnapshot: try snapshot(for: sourceURL),
                existingItemSnapshot: existingItemSnapshot
            )

            switch try resolveConflict(
                conflict,
                destinationDirectoryURL: destinationDirectoryURL,
                conflictChoice: conflictChoice,
                expectedConflict: expectedConflict
            ) {
            case let .use(resolvedURL):
                return try performTransfer(
                    from: sourceURL,
                    to: resolvedURL,
                    operation: operation
                )
            case .replace:
                return try replaceTransferredItem(
                    at: sourceURL,
                    replacing: conflict.existingItemURL,
                    in: destinationDirectoryURL,
                    operation: operation,
                    expectedConflict: conflict
                )
            }
        }

        return try performTransfer(from: sourceURL, to: destinationURL, operation: operation)
    }

    private func performTransfer(
        from sourceURL: URL,
        to destinationURL: URL,
        operation: FileTransferOperation
    ) throws -> URL {
        switch operation {
        case .copy:
            try fileSystem.copyItem(at: sourceURL, to: destinationURL)
        case .move:
            try fileSystem.moveItem(at: sourceURL, to: destinationURL)
        }

        return destinationURL.standardizedFileURL
    }

    private func replaceTransferredItem(
        at sourceURL: URL,
        replacing destinationURL: URL,
        in destinationDirectoryURL: URL,
        operation: FileTransferOperation,
        expectedConflict: FileOperationConflict
    ) throws -> URL {
        switch operation {
        case .copy:
            return try stageReplacement(
                for: destinationURL,
                in: destinationDirectoryURL,
                expectedConflict: expectedConflict
            ) { stagingURL in
                try fileSystem.copyItem(at: sourceURL, to: stagingURL)
            }
        case .move:
            if isSameVolume(sourceURL.deletingLastPathComponent(), destinationDirectoryURL) {
                return try replaceMovedItem(
                    at: sourceURL,
                    replacing: destinationURL,
                    expectedConflict: expectedConflict
                )
            }

            let replacedURL = try stageReplacement(
                for: destinationURL,
                in: destinationDirectoryURL,
                expectedConflict: expectedConflict
            ) { stagingURL in
                try fileSystem.copyItem(at: sourceURL, to: stagingURL)
            }

            do {
                try fileSystem.removeItem(at: sourceURL)
            } catch {
                throw FileOperationServiceError.other(
                    "The destination was replaced, but the source item could not be removed."
                )
            }

            return replacedURL
        }
    }

    private func replaceMovedItem(
        at sourceURL: URL,
        replacing destinationURL: URL,
        expectedConflict: FileOperationConflict
    ) throws -> URL {
        if let currentDestinationSnapshot = try snapshotIfExists(at: destinationURL) {
            guard currentDestinationSnapshot == expectedConflict.snapshot.existingItemSnapshot else {
                throw FileOperationServiceError.conflict(
                    try refreshedConflict(
                        from: expectedConflict,
                        existingItemSnapshot: currentDestinationSnapshot
                    )
                )
            }

            _ = try fileSystem.replaceItem(
                at: destinationURL,
                withItemAt: sourceURL,
                backupItemName: nil,
                options: []
            )
        } else {
            try fileSystem.moveItem(at: sourceURL, to: destinationURL)
        }

        return destinationURL.standardizedFileURL
    }

    private func replaceCreatedFolder(
        at destinationURL: URL,
        expectedConflict: FileOperationConflict
    ) throws -> URL {
        let destinationDirectoryURL = destinationURL.deletingLastPathComponent().standardizedFileURL
        return try stageReplacement(
            for: destinationURL,
            in: destinationDirectoryURL,
            expectedConflict: expectedConflict
        ) { stagingURL in
            try fileSystem.createDirectory(
                at: stagingURL,
                withIntermediateDirectories: false,
                attributes: nil
            )
        }
    }

    private func stageReplacement(
        for destinationURL: URL,
        in destinationDirectoryURL: URL,
        expectedConflict: FileOperationConflict,
        buildReplacementItem: (URL) throws -> Void
    ) throws -> URL {
        let stagingURL = replacementStagingURL(
            for: destinationURL.lastPathComponent,
            in: destinationDirectoryURL
        )

        do {
            try buildReplacementItem(stagingURL)

            if let currentDestinationSnapshot = try snapshotIfExists(at: destinationURL) {
                guard currentDestinationSnapshot == expectedConflict.snapshot.existingItemSnapshot else {
                    throw FileOperationServiceError.conflict(
                        try refreshedConflict(
                            from: expectedConflict,
                            existingItemSnapshot: currentDestinationSnapshot
                        )
                    )
                }

                _ = try fileSystem.replaceItem(
                    at: destinationURL,
                    withItemAt: stagingURL,
                    backupItemName: nil,
                    options: []
                )
            } else {
                try fileSystem.moveItem(at: stagingURL, to: destinationURL)
            }
        } catch {
            if fileSystem.fileExists(atPath: stagingURL.path) {
                try? fileSystem.removeItem(at: stagingURL)
            }
            throw error
        }

        return destinationURL.standardizedFileURL
    }

    private enum ConflictResolution {
        case use(URL)
        case replace(FileOperationConflict)
    }

    private func resolveConflict(
        _ conflict: FileOperationConflict,
        destinationDirectoryURL: URL,
        conflictChoice: FileConflictChoice?,
        expectedConflict: FileOperationConflict?
    ) throws -> ConflictResolution {
        guard let conflictChoice else {
            throw FileOperationServiceError.conflict(conflict)
        }

        switch conflictChoice {
        case .cancel:
            throw FileOperationServiceError.other("The operation was cancelled.")
        case .keepBoth:
            let uniqueURL = destinationDirectoryURL
                .appendingPathComponent(uniqueName(for: conflict.proposedName, in: destinationDirectoryURL))
                .standardizedFileURL
            return .use(uniqueURL)
        case .replace:
            if let expectedConflict, expectedConflict != conflict {
                throw FileOperationServiceError.conflict(conflict)
            }
            return .replace(conflict)
        }
    }

    private func normalizedName(from rawName: String) throws -> String {
        let normalizedName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedName.isEmpty,
              normalizedName != ".",
              normalizedName != "..",
              !normalizedName.contains("/")
        else {
            throw FileOperationServiceError.invalidName
        }

        return normalizedName
    }

    private func childURL(
        named name: String,
        in directoryURL: URL,
        isDirectory: Bool
    ) throws -> URL {
        let directoryURL = directoryURL.standardizedFileURL
        let childURL = directoryURL
            .appendingPathComponent(name, isDirectory: isDirectory)
            .standardizedFileURL

        guard childURL.deletingLastPathComponent().standardizedFileURL.path == directoryURL.path else {
            throw FileOperationServiceError.invalidName
        }

        return childURL
    }

    private func makeConflict(
        kind: FileMutationKind,
        sourceURL: URL?,
        destinationDirectoryURL: URL,
        existingItemURL: URL,
        proposedName: String,
        sourceItemSnapshot: FileSystemItemSnapshot?,
        existingItemSnapshot: FileSystemItemSnapshot
    ) -> FileOperationConflict {
        FileOperationConflict(
            kind: kind,
            sourceURL: sourceURL,
            destinationDirectoryURL: destinationDirectoryURL,
            existingItemURL: existingItemURL,
            proposedName: proposedName,
            snapshot: FileOperationConflictSnapshot(
                sourceItemSnapshot: sourceItemSnapshot,
                existingItemSnapshot: existingItemSnapshot
            )
        )
    }

    private func refreshedConflict(
        from conflict: FileOperationConflict,
        existingItemSnapshot: FileSystemItemSnapshot
    ) throws -> FileOperationConflict {
        let sourceItemSnapshot = try conflict.sourceURL.flatMap { try snapshotIfExists(at: $0) }
        return makeConflict(
            kind: conflict.kind,
            sourceURL: conflict.sourceURL,
            destinationDirectoryURL: conflict.destinationDirectoryURL,
            existingItemURL: conflict.existingItemURL,
            proposedName: conflict.proposedName,
            sourceItemSnapshot: sourceItemSnapshot,
            existingItemSnapshot: existingItemSnapshot
        )
    }

    private func snapshotIfExists(at url: URL) throws -> FileSystemItemSnapshot? {
        guard fileSystem.fileExists(atPath: url.path) else {
            return nil
        }

        do {
            return try snapshot(for: url)
        } catch {
            guard fileSystem.fileExists(atPath: url.path) else {
                return nil
            }
            throw error
        }
    }

    private func snapshot(for url: URL) throws -> FileSystemItemSnapshot {
        let values = try url.resourceValues(
            forKeys: [
                .contentModificationDateKey,
                .documentIdentifierKey,
                .fileResourceIdentifierKey,
                .fileSizeKey,
                .generationIdentifierKey,
                .isDirectoryKey,
            ]
        )

        let documentIdentifier = values.documentIdentifier.flatMap { $0 >= 0 ? $0 : nil }

        return FileSystemItemSnapshot(
            fileResourceIdentifier: values.fileResourceIdentifier as? Data,
            generationIdentifier: values.generationIdentifier as? Data,
            contentModificationDate: values.contentModificationDate,
            fileSize: values.fileSize,
            isDirectory: values.isDirectory ?? url.hasDirectoryPath,
            documentIdentifier: documentIdentifier
        )
    }

    private func refersToSameItem(
        _ lhs: FileSystemItemSnapshot,
        _ rhs: FileSystemItemSnapshot
    ) -> Bool {
        if let lhsIdentifier = lhs.fileResourceIdentifier,
           let rhsIdentifier = rhs.fileResourceIdentifier {
            return lhsIdentifier == rhsIdentifier
        }

        if let lhsDocumentIdentifier = lhs.documentIdentifier,
           let rhsDocumentIdentifier = rhs.documentIdentifier {
            return lhsDocumentIdentifier == rhsDocumentIdentifier
        }

        return false
    }

    private func replacementStagingURL(
        for destinationName: String,
        in directoryURL: URL
    ) -> URL {
        while true {
            let candidateURL = directoryURL
                .appendingPathComponent(".spruce-replacement-\(UUID().uuidString)-\(destinationName)")
                .standardizedFileURL
            if !fileSystem.fileExists(atPath: candidateURL.path) {
                return candidateURL
            }
        }
    }

    private func uniqueName(for proposedName: String, in directoryURL: URL) -> String {
        let nameParts = splitFilename(proposedName)
        var index = 1

        while true {
            let candidateName: String
            if index == 1 {
                candidateName = nameParts.base + " copy" + nameParts.extensionSuffix
            } else {
                candidateName = nameParts.base + " copy \(index)" + nameParts.extensionSuffix
            }

            let candidateURL = directoryURL.appendingPathComponent(candidateName)
            if !fileSystem.fileExists(atPath: candidateURL.path) {
                return candidateName
            }

            index += 1
        }
    }

    private func splitFilename(_ name: String) -> (base: String, extensionSuffix: String) {
        let nsName = name as NSString
        let pathExtension = nsName.pathExtension
        let deletingPathExtension = nsName.deletingPathExtension

        if pathExtension.isEmpty || deletingPathExtension.isEmpty {
            return (name, "")
        }

        return (deletingPathExtension, ".\(pathExtension)")
    }

    private func symbolicPermissions(from permissions: UInt16) -> String {
        let triples: [(UInt16, UInt16, UInt16)] = [
            (0o400, 0o200, 0o100),
            (0o040, 0o020, 0o010),
            (0o004, 0o002, 0o001),
        ]

        return triples.map { readBit, writeBit, executeBit in
            String([
                permissions & readBit != 0 ? "r" : "-",
                permissions & writeBit != 0 ? "w" : "-",
                permissions & executeBit != 0 ? "x" : "-",
            ])
        }
        .joined()
    }

    private func isSameVolume(_ lhs: URL, _ rhs: URL) -> Bool {
        let keys: Set<URLResourceKey> = [.volumeIdentifierKey]
        let lhsIdentifier = try? lhs.resourceValues(forKeys: keys).volumeIdentifier as AnyObject?
        let rhsIdentifier = try? rhs.resourceValues(forKeys: keys).volumeIdentifier as AnyObject?

        guard let lhsIdentifier, let rhsIdentifier else {
            return true
        }

        return lhsIdentifier.isEqual(rhsIdentifier)
    }
}

enum DefaultFileConflictResolver {
    @MainActor
    static func resolve(_ conflict: FileOperationConflict) -> FileConflictChoice {
        let alert = NSAlert()
        alert.messageText = "\(conflict.proposedName) already exists"
        alert.informativeText = "Choose how Spruce should handle this \(conflict.kind.rawValue) conflict."
        alert.addButton(withTitle: "Replace")
        alert.addButton(withTitle: "Keep Both")
        alert.addButton(withTitle: "Cancel")
        alert.alertStyle = .warning

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return .replace
        case .alertSecondButtonReturn:
            return .keepBoth
        default:
            return .cancel
        }
    }
}
