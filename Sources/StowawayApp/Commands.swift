import StowawayCore
import SwiftUI

/// The selected item, for the Item menu (SW-36: every action has a key).
struct SelectedItemKey: FocusedValueKey {
    typealias Value = BackgroundItem
}

extension FocusedValues {
    var selectedItem: BackgroundItem? {
        get { self[SelectedItemKey.self] }
        set { self[SelectedItemKey.self] = newValue }
    }
}

struct ItemCommands: Commands {
    @FocusedValue(\.selectedItem) private var item
    @AppStorage("welcomeSeenVersion") private var welcomeSeenVersion = 0

    var body: some Commands {
        CommandMenu("Item") {
            let actions = item?.actions
            Button("Show in Finder") { actions?.revealPath.map(ItemActionsRunner.reveal) }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(actions?.revealPath == nil)
            Button("Copy Path") { (actions?.copyables.first?.value).map(ItemActionsRunner.copy) }
                .keyboardShortcut("c", modifiers: [.command, .option])
                .disabled(actions?.copyables.first == nil)
            Divider()
            Button("Open Login Items Settings") { ItemActionsRunner.openLoginItemsSettings() }
                .keyboardShortcut(",", modifiers: [.command, .option])
        }
        CommandGroup(before: .help) {
            Button("Welcome to Stowaway") { welcomeSeenVersion = 0 }
        }
    }
}
