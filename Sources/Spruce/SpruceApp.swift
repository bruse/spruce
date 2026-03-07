import SwiftUI

@main
struct SpruceApp: App {
    @StateObject private var model: ExplorerModel

    init() {
        let launchURL = LaunchTarget.resolve(
            arguments: CommandLine.arguments,
            workingDirectory: FileManager.default.currentDirectoryPath
        )
        _model = StateObject(wrappedValue: ExplorerModel(launchURL: launchURL))
    }

    var body: some Scene {
        WindowGroup(model.currentDirectoryDisplayName) {
            ExplorerView(model: model)
                .frame(minWidth: 960, minHeight: 640)
        }
        .commands {
            SpruceCommands(model: model)
        }
    }
}

struct SpruceCommands: Commands {
    @ObservedObject var model: ExplorerModel

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Button("Focus Filter") {
                model.requestFilterFocus()
            }
            .keyboardShortcut("f", modifiers: [.command])

            Divider()
            Toggle("Show hidden files", isOn: $model.showsHiddenFiles)
        }

        CommandMenu("Go") {
            Button("Up") {
                model.goUp()
            }
            .keyboardShortcut(.upArrow, modifiers: [.command])
            .disabled(model.currentDirectory.path == "/")

            Button("Refresh") {
                model.refreshCurrentDirectory()
            }
            .keyboardShortcut("r", modifiers: [.command])
        }
    }
}
