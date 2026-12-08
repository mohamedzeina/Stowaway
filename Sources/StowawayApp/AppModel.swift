import Foundation
import Observation
import StowawayCore

/// What the window shows, and reading it. Reading runs off the main
/// thread: the full list waits for the password dialog (SW-17).
@MainActor @Observable
final class AppModel {
    private(set) var inventory: Inventory?
    private(set) var isReading = false

    /// Whether the user asked for the full list; reloading keeps the choice.
    private var wantsEverything = false

    func read(everything: Bool? = nil) async {
        if let everything { wantsEverything = everything }
        let includingDump = wantsEverything
        isReading = true
        defer { isReading = false }
        let result = await Task.detached(priority: .userInitiated) {
            Inventory.read(from: LiveSystem(), includingDump: includingDump)
        }.value
        inventory = result
        // A cancelled or failed dump falls back to the folders (SW-16):
        // don't ask again on the next reload.
        if result.dumpProblem != nil { wantsEverything = false }
    }
}
