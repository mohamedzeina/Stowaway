import AppKit
import StowawayCore
import SwiftUI

/// The main window (SW-30): every background item, grouped by owner as in
/// System Settings, with what each does and badges for what stands out.
struct ContentView: View {
    @State private var model = AppModel()
    @State private var confirmingEverything = false
    @State private var selection: BackgroundItem.ID?
    @State private var showingDetails = true
    @State private var filter = InventoryFilter()
    @AppStorage("welcomeSeenVersion") private var welcomeSeenVersion = 0
    /// The switch waiting for confirmation, and how the last one went (SW-41).
    @State private var pendingChange: PendingChange?
    @State private var changeProblem: String?

    private func requestChange(_ item: BackgroundItem, _ kind: ChangeKind) {
        pendingChange = PendingChange(item, kind)
    }

    private func restore(_ entry: RemovedItem) {
        Task {
            switch await model.restore(entry) {
            case .done: break
            case let .backButNotLoaded(message), let .failed(message): changeProblem = message
            }
        }
    }

    private func perform(_ change: PendingChange) async {
        switch change.plan {
        case let .toggle(plan):
            if case let .failed(message) = await model.perform(plan) { changeProblem = "Nothing was changed. \(message)" }
        case let .remove(plan):
            if case let .failed(message) = await model.perform(plan) { changeProblem = message }
        }
    }

    private var selectedItem: BackgroundItem? {
        model.inventory?.items.first { $0.id == selection }
    }

    var body: some View {
        Group {
            if let inventory = model.inventory {
                let shown = inventory.filtered(by: filter)
                ItemList(inventory: shown, total: inventory.items.count, isFiltering: filter.isActive,
                         selection: $selection, showEverything: { confirmingEverything = true },
                         requestChange: requestChange, removed: model.removed, restore: restore)
                    .inspector(isPresented: $showingDetails) {
                        DetailPane(inventory: shown, selection: selection, requestChange: requestChange)
                            .inspectorColumnWidth(min: 280, ideal: 340, max: 520)
                    }
            } else {
                ProgressView("Reading background items…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 560, minHeight: 420)
        .searchable(text: $filter.text, placement: .toolbar, prompt: "Name, label, path or developer")
        .toolbar {
            ToolbarItemGroup {
                FilterMenu(filter: $filter)
                if model.isReading { ProgressView().controlSize(.small) }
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

struct ItemList: View {
    let inventory: Inventory
    /// Items before filtering, for "Showing 3 of 37".
    let total: Int
    let isFiltering: Bool
    @Binding var selection: BackgroundItem.ID?
    let showEverything: () -> Void
    let requestChange: (BackgroundItem, ChangeKind) -> Void
    let removed: [RemovedItem]
    let restore: (RemovedItem) -> Void

    var body: some View {
        List(selection: $selection) {
            Section {
                StatusBanner(inventory: inventory, showEverything: showEverything)
                if isFiltering {
                    Text("Showing \(inventory.items.count) of \(total) items.")
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(Array(inventory.groups.enumerated()), id: \.offset) { _, group in
                Section {
                    ForEach(group.items) { item in
                        ItemRow(item: item)
                            .tag(item.id)
                            .contextMenu { ItemActionMenu(item: item, requestChange: requestChange) }
                    }
                } header: {
                    GroupHeader(group: group)
                }
            }
            if !removed.isEmpty && !isFiltering {
                Section("Removed by Stowaway") {
                    ForEach(removed) { entry in
                        RemovedRow(entry: entry, restore: { restore(entry) })
                    }
                }
            }
            if !inventory.launchdProblems.isEmpty {
                Section("Files launchd ignores") {
                    ForEach(inventory.launchdProblems, id: \.path) { problem in
                        VStack(alignment: .leading, spacing: 2) {
                            Text((problem.path as NSString).lastPathComponent)
                            Text("\(problem.reason). \(problem.path)")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .overlay {
            if isFiltering && inventory.items.isEmpty && inventory.launchdProblems.isEmpty {
                ContentUnavailableView.search
            } else if inventory.items.isEmpty && inventory.launchdProblems.isEmpty {
                ContentUnavailableView("No background items", systemImage: "checkmark.circle",
                                       description: Text("Nothing on this Mac starts or runs in the background."))
            }
        }
    }
}

/// The four filters (SW-32), in a toolbar menu.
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

struct StatusBanner: View {
    let inventory: Inventory
    let showEverything: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: inventory.dumpProblem != nil ? "exclamationmark.triangle" : "info.circle")
                .foregroundStyle(inventory.dumpProblem != nil ? .orange : .secondary)
            Text(inventory.statusLine)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if !inventory.includesDump {
                Button("Show Everything…", action: showEverything)
                    .help("Read the full list, as System Settings shows it. macOS asks for an administrator password.")
            }
        }
        .padding(.vertical, 4)
    }
}

struct GroupHeader: View {
    let group: ItemGroup

    var body: some View {
        HStack(spacing: 8) {
            OwnerIcon(owner: group.owner)
            Text(group.title)
                .font(.headline)
                .foregroundStyle(.primary)
            Spacer()
            Text("\(group.items.count)")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .help(group.subtitle ?? "")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(group.title), \(group.items.count) item\(group.items.count == 1 ? "" : "s")")
        .accessibilityAddTraits(.isHeader)
    }
}

/// The owner app's own icon, or a symbol for developers and unknown owners.
struct OwnerIcon: View {
    let owner: ItemOwner?

    var body: some View {
        Group {
            if let path = owner?.appPath, FileManager.default.fileExists(atPath: path) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                    .resizable()
            } else {
                Image(systemName: symbol)
                    .resizable()
                    .scaledToFit()
                    .padding(3)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 22, height: 22)
        .accessibilityHidden(true)
    }

    private var symbol: String {
        switch owner?.kind {
        case .app?: "questionmark.app.dashed"   // its app is gone
        case .developer?, .unidentifiedDeveloper?: "person.crop.square"
        case nil: "questionmark.square.dashed"
        }
    }
}

/// One item, in two lines: its name and whether it's running, then what
/// it does. Only warnings get a badge; the rest is in the detail pane.
struct ItemRow: View {
    let item: BackgroundItem

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(item.title)
                        .fontWeight(.medium)
                    RunningLabel(state: item.runState)
                }
                Text(item.summary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                let warnings = item.badges.filter(\.isWarning)
                if !warnings.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(warnings, id: \.self) { BadgeView(badge: $0) }
                    }
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 8)
            SwitchLabel(state: item.switchState)
        }
        .padding(.vertical, 3)
        .help(item.summary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.spokenDescription)
        .accessibilityHint("Right-click or use the Item menu to show it in Finder or copy its path.")
    }
}

struct RunningLabel: View {
    let state: RunState?

    var body: some View {
        switch state {
        case .running?:
            Label("Running", systemImage: "circle.fill")
                .labelStyle(DotLabelStyle(color: .green))
        case .notRunning?, .notLoaded?, nil:
            EmptyView()
        }
    }
}

/// A small coloured dot before the text, like System Settings' "Running in background".
struct DotLabelStyle: LabelStyle {
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            configuration.title.font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct SwitchLabel: View {
    let state: SwitchState

    var body: some View {
        switch state {
        case .on, .unknown:
            EmptyView()
        case .off:
            Text("Off").foregroundStyle(.orange)
                .help("Switched off: it won't start until it's switched on")
        case .disabled:
            Text("Disabled").foregroundStyle(.secondary)
        }
    }
}

struct BadgeView: View {
    let badge: ItemBadge

    var body: some View {
        Text(badge.label)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(badge.isWarning ? Color.orange : Color.secondary)
            .background(Capsule().fill((badge.isWarning ? Color.orange : Color.secondary).opacity(0.15)))
            .help(badge.explanation)
            .accessibilityLabel("\(badge.label): \(badge.explanation)")
    }
}

/// Something Stowaway removed, with the button that puts it back (SW-47).
struct RemovedRow: View {
    let entry: RemovedItem
    let restore: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.title)
                    .fontWeight(.medium)
                Text("Removed \(entry.removedAt.formatted(date: .abbreviated, time: .shortened)) from \(entry.originalPath)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Button("Restore", action: restore)
                .help("Move its plist back to \(entry.originalPath) and load it again")
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}
