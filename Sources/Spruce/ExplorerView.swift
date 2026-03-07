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
        .sheet(isPresented: isNamePromptPresented) {
            if let prompt = model.activeNamePrompt {
                NamePromptSheet(
                    prompt: prompt,
                    onCancel: { model.dismissNamePrompt() },
                    onSubmit: { model.submitNamePrompt($0) }
                )
            }
        }
        .sheet(isPresented: isDetailsPresented) {
            if let details = model.presentedDetails {
                FileDetailsSheet(
                    details: details,
                    onClose: { model.dismissDetails() }
                )
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                homeButton
                backButton
                forwardButton
                upButton
                refreshButton
            }

            ToolbarItem(placement: .primaryAction) {
                filterField
            }
        }
    }

    private var homeButton: some View {
        Button {
            model.goHome()
        } label: {
            Label("Home", systemImage: "house")
        }
        .disabled(model.isAtHomeDirectory)
    }

    private var backButton: some View {
        Button {
            model.goBack()
        } label: {
            Label("Back", systemImage: "chevron.left")
        }
        .disabled(!model.canGoBack)
    }

    private var forwardButton: some View {
        Button {
            model.goForward()
        } label: {
            Label("Forward", systemImage: "chevron.right")
        }
        .disabled(!model.canGoForward)
    }

    private var upButton: some View {
        Button {
            model.goUp()
        } label: {
            Label("Up", systemImage: "arrow.up")
        }
        .disabled(!model.canGoUp)
    }

    private var refreshButton: some View {
        Button {
            model.refreshCurrentDirectory()
        } label: {
            Label("Refresh", systemImage: "arrow.clockwise")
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
        .padding(.leading, 16)
        .padding(.trailing, 12)
            .padding(.vertical, 6)
        .background(.bar)
    }

    private var isNamePromptPresented: Binding<Bool> {
        Binding(
            get: { model.activeNamePrompt != nil },
            set: { isPresented in
                if !isPresented {
                    model.dismissNamePrompt()
                }
            }
        )
    }

    private var isDetailsPresented: Binding<Bool> {
        Binding(
            get: { model.presentedDetails != nil },
            set: { isPresented in
                if !isPresented {
                    model.dismissDetails()
                }
            }
        )
    }
}

private struct NamePromptSheet: View {
    let prompt: NamePromptConfiguration
    let onCancel: () -> Void
    let onSubmit: (String) -> Void

    @State private var proposedName: String
    @FocusState private var isNameFieldFocused: Bool

    init(
        prompt: NamePromptConfiguration,
        onCancel: @escaping () -> Void,
        onSubmit: @escaping (String) -> Void
    ) {
        self.prompt = prompt
        self.onCancel = onCancel
        self.onSubmit = onSubmit
        _proposedName = State(initialValue: prompt.initialValue)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(prompt.title)
                .font(.headline)
            Text(prompt.message)
                .foregroundStyle(.secondary)

            TextField("Name", text: $proposedName)
                .textFieldStyle(.roundedBorder)
                .focused($isNameFieldFocused)
                .onSubmit(submit)

            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(prompt.submitTitle, action: submit)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 360)
        .onAppear {
            isNameFieldFocused = true
        }
    }

    private func submit() {
        onSubmit(proposedName)
    }
}

private struct FileDetailsSheet: View {
    let details: FileDetails
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(details.name)
                        .font(.title3)
                    Text(details.fullPath)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                Spacer()
                Button("Done", action: onClose)
                    .keyboardShortcut(.defaultAction)
            }

            Form {
                LabeledContent("Kind", value: details.kind)
                LabeledContent("Size", value: details.sizeDescription)
                LabeledContent("Modified", value: details.modifiedDescription)
                LabeledContent("Owner", value: details.ownerName ?? "—")
                LabeledContent("Group", value: details.groupName ?? "—")
                LabeledContent("Permissions") {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(details.permissionsSymbolic)
                            .font(.system(.body, design: .monospaced))
                        Text(details.permissionsOctal)
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)
        }
        .padding(20)
        .frame(minWidth: 480, minHeight: 320)
    }
}
