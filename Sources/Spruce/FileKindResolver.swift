import Foundation
import Darwin

enum FileKindResolver {
    static func bestEffortLocalizedTypeDescription(at url: URL) -> String? {
        try? url.resourceValues(forKeys: [.localizedTypeDescriptionKey]).localizedTypeDescription
    }

    static func isNavigableDirectory(
        at url: URL,
        isDirectory: Bool?,
        isSymbolicLink: Bool?
    ) -> Bool {
        if isDirectory == true {
            return true
        }

        guard isSymbolicLink == true else {
            return false
        }

        guard case .symbolicLink(targetIsDirectory: true) = posixFileType(at: url) else {
            return false
        }

        return true
    }

    static func displayKind(
        at url: URL,
        localizedTypeDescription: String?,
        isDirectory: Bool
    ) -> String {
        if let localizedTypeDescription, !localizedTypeDescription.isEmpty {
            return localizedTypeDescription
        }

        switch posixFileType(at: url) {
        case .directory:
            return "Folder"
        case .regularFile(isExecutable: true):
            return "Executable File"
        case .regularFile(isExecutable: false):
            return "Regular File"
        case .symbolicLink(targetIsDirectory: true):
            return "Directory Link"
        case .symbolicLink(targetIsDirectory: false):
            return "Symbolic Link"
        case .characterDevice:
            return "Character Device"
        case .blockDevice:
            return "Block Device"
        case .namedPipe:
            return "Named Pipe"
        case .socket:
            return "Socket"
        case .unknown:
            return isDirectory ? "Folder" : "Item"
        }
    }

    private static func posixFileType(at url: URL) -> POSIXFileType {
        var linkInfo = stat()
        guard lstat(url.path, &linkInfo) == 0 else {
            return .unknown
        }

        switch linkInfo.st_mode & S_IFMT {
        case S_IFDIR:
            return .directory
        case S_IFREG:
            return .regularFile(isExecutable: isExecutable(mode: linkInfo.st_mode))
        case S_IFLNK:
            var targetInfo = stat()
            guard stat(url.path, &targetInfo) == 0 else {
                return .symbolicLink(targetIsDirectory: false)
            }

            return .symbolicLink(targetIsDirectory: (targetInfo.st_mode & S_IFMT) == S_IFDIR)
        case S_IFCHR:
            return .characterDevice
        case S_IFBLK:
            return .blockDevice
        case S_IFIFO:
            return .namedPipe
        case S_IFSOCK:
            return .socket
        default:
            return .unknown
        }
    }

    private static func isExecutable(mode: mode_t) -> Bool {
        mode & (S_IXUSR | S_IXGRP | S_IXOTH) != 0
    }
}

private enum POSIXFileType {
    case directory
    case regularFile(isExecutable: Bool)
    case symbolicLink(targetIsDirectory: Bool)
    case characterDevice
    case blockDevice
    case namedPipe
    case socket
    case unknown
}
