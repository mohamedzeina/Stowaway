import AppKit
import StowawayCore
import SwiftUI

/// The main window (SW-30, SW-37): every background item in System
/// Settings-style cards, one per owner, and the selected item's details.
struct ContentView: View {
    @State private var model = AppModel()
    @State private var confirmingEverything = false
    @State private var selection: BackgroundItem.ID?
    @State private var showingDetails = true
    @AppStorage("welcomeSeenVersion") private var welcomeSeenVersion = 0
    /// The switch waiting for confirmation, and how the last one went (SW-41).
    @State private var pendingChange: PendingChange?
    @State private var changeProblem: String?
    /// Edit → Undo Remove puts back what was just removed (SW-47).
    @Environment(\.undoManager) private var undoManager

    private func requestChange(_ item: BackgroundItem, _ kind: ChangeKind) {
        pendingChange = PendingChange(item, kind, owner: model.owner(of: item.id))
    }

    private func restore(_ entry: RemovedItem) {
        // Restored by hand: there's nothing left for Undo to put back.
        undoManager?.removeAllActions(withTarget: model)
        Task {
            switch await model.restore(entry) {
            case .done, .backAndStillOff, .cancelled: break
            case let .backButNotLoaded(message), let .failed(message): changeProblem = message
            }
        }
    }

    private func perform(_ change: PendingChange) async {
        switch change.plan {
        case let .toggle(plan):
            if case let .failed(message) = await model.perform(plan, title: change.item.title, ownerName: change.ownerName) { changeProblem = "Nothing was changed. \(message)" }
        case let .remove(plan):
            switch await model.perform(plan) {
            case let .done(entry): registerUndo(of: entry)
            case .cancelled: break
            case let .failed(message): changeProblem = message
            }
        }
    }

    /// Undo restores the entry as the Removed list has it now: if it was
    /// already put back, there's nothing to do.
    private func registerUndo(of entry: RemovedItem) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: model) { model in
            MainActor.assumeIsolated {
                guard let current = model.removed.first(where: { $0.id == entry.id }) else { return }
                Task {
                    switch await model.restore(current) {
                    case .done, .backAndStillOff, .cancelled: break
                    case let .backButNotLoaded(message), let .failed(message): changeProblem = message
                    }
                }
            }
        }
        undoManager.setActionName("Remove “\(entry.title)”")
    }

    private var selectedItem: BackgroundItem? { model.item(selection) }

    var body: some View {
        Group {
            if let inventory = model.inventory, let visible = model.visible {
                CardList(inventory: visible, itemIDs: model.visibleItemIDs, total: inventory.items.count,
                         isFiltering: model.filter.isActive, selection: $selection,
                         showEverything: { confirmingEverything = true }, requestChange: requestChange)
                    .inspector(isPresented: $showingDetails) {
                        DetailPane(item: selectedItem, owner: model.owner(of: selection), requestChange: requestChange)
                            .inspectorColumnWidth(min: 300, ideal: 360, max: 520)
                    }
            } else {
                ProgressView("Reading background items…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 560, minHeight: 420)
        .searchable(text: $model.filter.text, placement: .toolbar, prompt: "Name, label, path or developer")
        .toolbar {
            ToolbarItemGroup {
                FilterMenu(filter: $model.filter)
                if model.isReading { ProgressView().controlSize(.small) }
                if !model.removed.isEmpty {
                    RemovedButton(removed: model.removed, restore: restore)
                }
                if !model.activity.isEmpty {
                    HistoryButton(activity: model.activity)
                }
                Button {
                    showingDetails.toggle()
                } label: {
                    Label("Details", systemImage: "sidebar.trailing")
                }
                .help(showingDetails ? "Hide details" : "Show details")
                .keyboardShortcut("i", modifiers: [.command, .option])
                Button {
                    Task { await model.read() }
                } label: {
                    Label("Reload", systemImage: "arrow.clockwise")
                }
                .help("Read the list again")
                .keyboardShortcut("r")
                .disabled(model.isReading)
            }
        }
        .alert("Show everything?", isPresented: $confirmingEverything) {
            Button("Continue") { Task { await model.read(everything: true) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("""
                To read the full list, macOS asks for an administrator password. Its dialog says \
                “sfltool” wants to make changes: that's the system tool Stowaway asks for the list. \
                Stowaway only reads; it doesn't change anything.
                """)
        }
        .confirmationDialog(pendingChange?.title ?? "",
                            isPresented: Binding(get: { pendingChange != nil }, set: { if !$0 { pendingChange = nil } }),
                            presenting: pendingChange) { change in
            Button(change.confirmTitle, role: change.isDestructive ? .destructive : nil) {
                Task { await perform(change) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { change in
            Text(change.explanation)
        }
        .alert("That didn't work", isPresented: Binding(get: { changeProblem != nil }, set: { if !$0 { changeProblem = nil } })) {
            Button("OK") {}
        } message: {
            Text(changeProblem ?? "")
        }
        .focusedSceneValue(\.selectedItem, selectedItem)
        .sheet(isPresented: Binding(get: { Welcome.shouldShow(seenVersion: welcomeSeenVersion) },
                                    set: { if !$0 { welcomeSeenVersion = Welcome.version } })) {
            WelcomeView { welcomeSeenVersion = Welcome.version }
        }
        .task { await model.read() }
        .onChange(of: model.inventory) { _, inventory in
            // Keep the selection if the item is still there; otherwise the first item.
            if let inventory, !inventory.items.contains(where: { $0.id == selection }) {
                selection = inventory.items.first?.id
            }
        }
    }
}

struct FilterMenu: View {
    @Binding var filter: InventoryFilter

    var body: some View {
        Menu {
            Toggle("Left Behind", isOn: $filter.leftBehindOnly)
            Toggle("Unsigned or Ad Hoc", isOn: $filter.unsignedOnly)
            Toggle("Switched On", isOn: $filter.switchedOnOnly)
            Toggle("System-Wide", isOn: $filter.systemWideOnly)
            Divider()
            Button("Show All") {
                filter = InventoryFilter(text: filter.text)
            }
            .disabled(filter.toggleCount == 0)
        } label: {
            Label("Filter", systemImage: filter.toggleCount > 0
                  ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
        .help(filter.toggleCount > 0 ? "\(filter.toggleCount) filter\(filter.toggleCount == 1 ? "" : "s") on" : "Filter the list")
    }
}

