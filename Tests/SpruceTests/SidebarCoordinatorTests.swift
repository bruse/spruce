import AppKit
import Testing
@testable import Spruce

@MainActor
@Suite
struct SidebarCoordinatorTests {
    @Test
    func syncFromModelRestoresExpandedBranchesOutsideSelectedPathAfterTreeReload() throws {
        let fileSystem = FileSystemService { url in
            switch url.standardizedFileURL.path {
            case "/":
                return [
                    makeDirectoryItem(at: "/Applications"),
                    makeDirectoryItem(at: "/Users"),
                ]
            case "/Applications":
                return [makeDirectoryItem(at: "/Applications/Utilities")]
            case "/Applications/Utilities":
                return []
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
            launchURL: URL(fileURLWithPath: "/Users/tester/Documents", isDirectory: true),
            fileSystem: fileSystem,
            homeDirectory: URL(fileURLWithPath: "/Users/tester", isDirectory: true)
        )

        let coordinator = SidebarCoordinator(model: model)
        let outlineView = makeOutlineView(with: coordinator)
        coordinator.outlineView = outlineView

        coordinator.syncFromModel()

        let applicationsURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        model.setExpanded(true, for: applicationsURL)
        model.showsHiddenFiles = true

        coordinator.syncFromModel()

        let applicationsNode = try #require(
            model.rootNode.children.first { $0.url.path == applicationsURL.path }
        )
        #expect(outlineView.isItemExpanded(applicationsNode))
    }

    private func makeOutlineView(with coordinator: SidebarCoordinator) -> NSOutlineView {
        let outlineView = NSOutlineView()
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        outlineView.delegate = coordinator
        outlineView.dataSource = coordinator
        return outlineView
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
