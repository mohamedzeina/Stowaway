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

/// Menu items for a row's context menu.
struct ItemActionMenu: View {
    let item: BackgroundItem

    var body: some View {
        let actions = item.actions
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

    var body: some View {
        let actions = item.actions
        HStack(spacing: 8) {
            Button("Finder", systemImage: "folder") { actions.revealPath.map(ItemActionsRunner.reveal) }
                .disabled(actions.revealPath == nil)
                .help(actions.revealPath == nil ? "Its files are gone" : "Show \(actions.revealPath!) in Finder")
            if !actions.copyables.isEmpty {
                Menu("Copy", systemImage: "doc.on.doc") {
                    ForEach(actions.copyables, id: \.title) { copyable in
                        Button(copyable.title) { ItemActionsRunner.copy(copyable.value) }
                    }
                }
                .fixedSize()
            }
            Button("Settings", systemImage: "gear") { ItemActionsRunner.openLoginItemsSettings() }
                .help("Open System Settings → General → Login Items & Extensions")
        }
        .fixedSize()
        .controlSize(.small)
    }
}
