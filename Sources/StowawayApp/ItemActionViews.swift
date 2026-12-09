import AppKit
import StowawayCore
import SwiftUI

/// The actions that change nothing (SW-33), shared by a row's context menu
/// and the detail pane.
enum ItemActionsRunner {
    static func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    static func copy(_ value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }

    static func openLoginItemsSettings() {
        NSWorkspace.shared.open(ItemActions.loginItemsSettingsURL)
    }
}

/// Switch Off… or Switch On…, depending on how it is now (SW-41).
extension BackgroundItem {
    var switchDirection: SwitchPlan.Direction { switchState == .off ? .on : .off }
    var switchTitle: String { switchDirection == .off ? "Switch Off…" : "Switch On…" }
    func switchPlan() -> Result<SwitchPlan, SwitchRefusal> { switchPlan(switchDirection, userID: Int(getuid())) }
}

/// The changes the window can ask for (M4).
enum ChangeKind {
    case toggle, remove
}

/// A change waiting for the user to confirm it.
struct PendingChange {
    enum Plan {
        case toggle(SwitchPlan)
        case remove(RemovalPlan)
    }

    let item: BackgroundItem
    let plan: Plan
    /// What stops working, and whether its app will put it back (SW-44).
    let notes: [String]
    /// Whose it is, for History and the Removed list (SW-48).
    let ownerName: String?

    init?(_ item: BackgroundItem, _ kind: ChangeKind, owner: ItemOwner?) {
        self.item = item
        ownerName = owner?.name
        let installed = owner?.appPath.map { FileManager.default.fileExists(atPath: $0) } ?? false
        switch kind {
        case .toggle:
            guard case let .success(plan) = item.switchPlan() else { return nil }
            self.plan = .toggle(plan)
            // Switching back on needs no warning.
            notes = plan.direction == .off ? item.notesBeforeChange(.switchOff, owner: owner, ownerAppInstalled: installed) : []
        case .remove:
            guard case var .success(plan) = item.removalPlan(userID: Int(getuid())) else { return nil }
            plan.ownerName = owner?.name
            self.plan = .remove(plan)
            notes = item.notesBeforeChange(.remove, owner: owner, ownerAppInstalled: installed)
        }
    }

    var title: String {
        switch plan {
        case let .toggle(plan): "\(plan.direction == .off ? "Switch off" : "Switch on") “\(item.title)”?"
        case .remove: "Remove “\(item.title)”?"
        }
    }

    var confirmTitle: String {
        switch plan {
        case let .toggle(plan): plan.direction == .off ? "Switch Off" : "Switch On"
        case .remove: "Remove"
        }
    }

    var explanation: String {
        let base = switch plan {
        case let .toggle(plan): plan.explanation
        case let .remove(plan): plan.explanation
        }
        return ([base] + notes).joined(separator: "\n\n")
    }

    var isDestructive: Bool {
        if case .remove = plan { return true }
        return false
    }
}

/// Menu items for a row's context menu.
struct ItemActionMenu: View {
    let item: BackgroundItem
    let requestChange: (BackgroundItem, ChangeKind) -> Void

    var body: some View {
        let actions = item.actions
        Button(item.switchTitle) { requestChange(item, .toggle) }
            .disabled((try? item.switchPlan().get()) == nil)
        Button("Remove…") { requestChange(item, .remove) }
            .disabled((try? item.removalPlan(userID: Int(getuid())).get()) == nil)
        Divider()
        Button("Show in Finder") { actions.revealPath.map(ItemActionsRunner.reveal) }
            .disabled(actions.revealPath == nil)
        if !actions.copyables.isEmpty {
            Divider()
            ForEach(actions.copyables, id: \.title) { copyable in
                Button(copyable.title) { ItemActionsRunner.copy(copyable.value) }
            }
        }
        Divider()
        Button("Open Login Items Settings") { ItemActionsRunner.openLoginItemsSettings() }
    }
}

/// Buttons under the detail pane's title.
struct ItemActionBar: View {
    let item: BackgroundItem
    let requestChange: (BackgroundItem, ChangeKind) -> Void

    var body: some View {
        let actions = item.actions
        let plan = item.switchPlan()
        HStack(spacing: 8) {
            Button(item.switchDirection == .off ? "Switch Off…" : "Switch On…",
                   systemImage: item.switchDirection == .off ? "pause.circle" : "play.circle") { requestChange(item, .toggle) }
                .disabled((try? plan.get()) == nil)
                .help({ if case let .failure(refusal) = plan { return refusal.description }
                        return item.switchDirection == .off ? "Stop it and keep it from starting again" : "Let it start again" }())
            Button("Finder", systemImage: "folder") { actions.revealPath.map(ItemActionsRunner.reveal) }
                .disabled(actions.revealPath == nil)
                .help(actions.revealPath == nil ? "Its files are gone" : "Show \(actions.revealPath!) in Finder")
            Menu {
                ForEach(actions.copyables, id: \.title) { copyable in
                    Button(copyable.title) { ItemActionsRunner.copy(copyable.value) }
                }
                if !actions.copyables.isEmpty { Divider() }
                Button("Open Login Items Settings") { ItemActionsRunner.openLoginItemsSettings() }
                Divider()
                Button("Remove…", role: .destructive) { requestChange(item, .remove) }
                    .disabled((try? item.removalPlan(userID: Int(getuid())).get()) == nil)
            } label: {
                Label("More", systemImage: "ellipsis.circle")
                    .labelStyle(.iconOnly)
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Copy its paths, open Login Items & Extensions, or remove it")
        }
        .fixedSize()
        .controlSize(.small)
    }
}
