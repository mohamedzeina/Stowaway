import Foundation
import Observation
import StowawayCore

/// What the window shows, and reading it. Reading runs off the main
/// thread: the full list waits for the password dialog (SW-17).
@MainActor @Observable
final class AppModel {
    private(set) var inventory: Inventory? {
        didSet { recomputeVisible() }
    }
    /// The search and toggles (SW-32). The filtered list is worked out here,
    /// once per change, not in a view's body.
    var filter = InventoryFilter() {
        didSet { if filter != oldValue { recomputeVisible() } }
    }
    /// `inventory` as `filter` lets it through.
    private(set) var visible: Inventory?
    /// Every item shown, in order, for moving the selection with the arrow keys.
    private(set) var visibleItemIDs: [BackgroundItem.ID] = []

    private func recomputeVisible() {
        visible = inventory?.filtered(by: filter)
        visibleItemIDs = visible?.items.map(\.id) ?? []
    }

    /// The owner of the item with this ID.
    func owner(of id: BackgroundItem.ID?) -> ItemOwner? {
        guard let id else { return nil }
        return inventory?.groups.first { $0.items.contains { $0.id == id } }?.owner
    }

    /// The item with this ID, among everything read.
    func item(_ id: BackgroundItem.ID?) -> BackgroundItem? {
        guard let id else { return nil }
        return inventory?.items.first { $0.id == id }
    }
    private(set) var isReading = false
    /// What Stowaway removed and can put back (SW-47), newest first.
    private(set) var removed: [RemovedItem] = []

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
        removed = await Task.detached { RemovedItem.list(on: LiveSystem()) }.value
        // A cancelled or failed dump falls back to the folders (SW-16):
        // don't ask again on the next reload.
        if result.dumpProblem != nil { wantsEverything = false }
    }

    /// Switch an item off or on (SW-41), then read the list again so it
    /// shows what launchd now says. Runs off the main thread: a daemon waits
    /// for the administrator password prompt.
    func perform(_ plan: SwitchPlan) async -> SwitchOutcome {
        isReading = true
        let outcome = await Task.detached(priority: .userInitiated) { plan.perform(on: LiveSystem()) }.value
        isReading = false
        await read()
        return outcome
    }

    /// Put a removed item back (SW-47), then read again.
    func restore(_ entry: RemovedItem) async -> RestoreOutcome {
        isReading = true
        let outcome = await Task.detached(priority: .userInitiated) { entry.restore(on: LiveSystem()) }.value
        isReading = false
        await read()
        return outcome
    }

    /// Remove a user's item into the Removed folder (SW-42), then read again.
    func perform(_ plan: RemovalPlan) async -> RemovalOutcome {
        isReading = true
        let outcome = await Task.detached(priority: .userInitiated) { plan.perform(on: LiveSystem()) }.value
        isReading = false
        await read()
        return outcome
    }
}
