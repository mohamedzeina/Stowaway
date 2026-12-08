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

/// Menu items for a row's context menu.
struct ItemActionMenu: View {
    let item: BackgroundItem
    let requestSwitch: (BackgroundItem) -> Void

    var body: some View {
        let actions = item.actions
        Button(item.switchTitle) { requestSwitch(item) }
            .disabled((try? item.switchPlan().get()) == nil)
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
    let requestSwitch: (BackgroundItem) -> Void

    var body: some View {
        let actions = item.actions
        let plan = item.switchPlan()
        HStack(spacing: 8) {
            Button(item.switchDirection == .off ? "Switch Off…" : "Switch On…",
                   systemImage: item.switchDirection == .off ? "pause.circle" : "play.circle") { requestSwitch(item) }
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
            } label: {
                Label("More", systemImage: "ellipsis.circle")
                    .labelStyle(.iconOnly)
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Copy its paths, or open Login Items & Extensions in System Settings")
        }
        .fixedSize()
        .controlSize(.small)
    }
}
