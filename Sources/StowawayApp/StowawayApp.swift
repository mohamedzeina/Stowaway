import StowawayCore
import SwiftUI

/// The window app: one main window listing the Mac's background items.
@main
struct StowawayApp: App {
    var body: some Scene {
        Window("Stowaway", id: "main") {
            ContentView()
        }
        .defaultSize(width: 780, height: 680)
        .commands { ItemCommands() }
    }
}
