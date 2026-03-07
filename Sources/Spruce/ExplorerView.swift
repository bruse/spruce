import SwiftUI

struct ExplorerView: View {
    @ObservedObject var model: ExplorerModel

    var body: some View {
        VStack(spacing: 0) {
            NavigationSplitView {
                SidebarOutlineView(model: model)
                    .frame(minWidth: 220)
            } detail: {
                ZStack {
                    FileTableView(model: model)
                    overlayView
                }
            }
            .navigationSplitViewStyle(.balanced)

            Divider()
            statusBar
        }
        .background(WindowTitleObserver(title: model.currentDirectoryDisplayName))
        .toolbar {
            ToolbarItemGroup {
                Button {
                    model.goUp()
                } label: {
                    Label("Up", systemImage: "arrow.up")
                }
                .disabled(model.currentDirectory.path == "/")

                Button {
                    model.refreshCurrentDirectory()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }

            ToolbarItem(placement: .principal) {
                filterField
            }
        }
    }

    private var filterField: some View {
        ToolbarFilterField(
            text: $model.filterText,
            focusRequest: model.filterFocusRequest,
            model: model
        )
            .frame(minWidth: 240)
    }

    @ViewBuilder
    private var overlayView: some View {
        if model.locationState == .restricted {
            overlayCard(
                title: "Permission denied",
                message: "Spruce could not open this folder. Check Unix permissions or macOS privacy settings."
            )
        } else if model.locationState == .unavailable {
            overlayCard(
                title: "Folder unavailable",
                message: "The selected path could not be read. It may have moved or no longer exist."
            )
        } else if model.displayedItems.isEmpty {
            overlayCard(
                title: "No items to show",
                message: model.filterText.isEmpty ? "This folder is empty." : "No items match the current filter."
            )
        }
    }

    private func overlayCard(title: String, message: String) -> some View {
        VStack(spacing: 10) {
            Text(title)
                .font(.headline)
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 440)
            if model.locationState != .accessible {
                Button("Refresh") {
                    model.refreshCurrentDirectory()
                }
            }
        }
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    private var statusBar: some View {
        HStack {
            Text(model.statusText)
                .foregroundStyle(.secondary)
            Spacer()
            if let noticeText = model.noticeText {
                Text(noticeText)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }
}
