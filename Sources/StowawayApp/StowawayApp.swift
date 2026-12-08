import StowawayCore
import SwiftUI

/// The window app: one main window listing the Mac's background items.
@main
struct StowawayApp: App {
    var body: some Scene {
        Window("Stowaway", id: "main") {
            ContentView()
        }
    }
}

/// A placeholder until the item list (SW-30) exists.
struct ContentView: View {
    var body: some View {
        VStack(spacing: 8) {
            Text("Stowaway")
                .font(.largeTitle.weight(.semibold))
            Text("Version \(Stowaway.version)")
                .foregroundStyle(.secondary)
        }
        .frame(minWidth: 480, minHeight: 320)
    }
}
