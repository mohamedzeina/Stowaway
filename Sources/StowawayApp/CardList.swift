import AppKit
import StowawayCore
import SwiftUI

/// The list as System Settings-style cards (SW-37): one rounded card per
/// owner, with its items as short rows inside. The arrow keys move the
/// selection, as in a list.
struct CardList: View {
    let inventory: Inventory
    let itemIDs: [BackgroundItem.ID]
    let total: Int
    let isFiltering: Bool
    let removed: [RemovedItem]
    @Binding var selection: BackgroundItem.ID?
    let showEverything: () -> Void
    let requestChange: (BackgroundItem, ChangeKind) -> Void
    let restore: (RemovedItem) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    SummaryHeader(count: inventory.items.count, total: total, isFiltering: isFiltering,
                                  includesDump: inventory.includesDump, problem: inventory.dumpProblem.map { "\($0)" },
                                  showEverything: showEverything)
                    ForEach(inventory.groups) { group in
                        GroupCard(group: group, selection: $selection, requestChange: requestChange)
                    }
                    if !removed.isEmpty && !isFiltering {
                        RemovedCard(removed: removed, restore: restore)
                    }
                    if !inventory.launchdProblems.isEmpty {
                        IgnoredFilesCard(problems: inventory.launchdProblems)
                    }
                }
                .padding(20)
            }
            .background(Color(nsColor: .windowBackgroundColor))
            .focusable()
            .focusEffectDisabled()
            .onMoveCommand { direction in
                moveSelection(direction)
                if let selection { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(selection) } }
            }
            .overlay {
                if inventory.items.isEmpty && inventory.launchdProblems.isEmpty {
                    if isFiltering {
                        ContentUnavailableView.search
                    } else {
                        ContentUnavailableView("No background items", systemImage: "checkmark.circle",
                                               description: Text("Nothing on this Mac starts or runs in the background."))
                    }
                }
            }
        }
    }

    private func moveSelection(_ direction: MoveCommandDirection) {
        guard !itemIDs.isEmpty else { return }
        let index = selection.flatMap { itemIDs.firstIndex(of: $0) }
        switch direction {
        case .up: selection = itemIDs[max((index ?? 0) - 1, 0)]
        case .down: selection = itemIDs[min((index ?? -1) + 1, itemIDs.count - 1)]
        default: break
        }
    }
}

/// "19 items", and what's missing from the list.
struct SummaryHeader: View {
    let count: Int
    let total: Int
    let isFiltering: Bool
    let includesDump: Bool
    let problem: String?
    let showEverything: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(isFiltering ? "\(count) of \(total) items" : "\(count) background items")
                    .font(.title2.weight(.semibold))
                Text(note)
                    .foregroundStyle(problem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                    .help(problem.map { "The full list couldn't be read: \($0)." } ?? note)
            }
            Spacer(minLength: 8)
            if !includesDump {
                Button("Show All…", action: showEverything)
                    .help("Read the full list, as System Settings shows it. macOS asks for an administrator password.")
            }
        }
        .padding(.horizontal, 4)
    }

    private var note: String {
        if problem != nil { return "The full list couldn't be read, so this is what the launchd folders hold." }
        return includesDump ? "As System Settings lists them." : "Items inside apps are listed once you enter your password."
    }
}

/// A rounded card, as System Settings draws its groups.
struct CardBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Color(nsColor: .quaternarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

extension View {
    func card() -> some View { modifier(CardBackground()) }
}

/// One owner: its icon and name, then its items.
struct GroupCard: View {
    let group: ItemGroup
    @Binding var selection: BackgroundItem.ID?
    let requestChange: (BackgroundItem, ChangeKind) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: group.title, subtitle: group.subtitle, appPath: group.owner?.appPath,
                       ownerKind: group.owner?.kind)
            ForEach(group.items) { item in
                Divider().padding(.leading, 14)
                ItemCardRow(title: item.title, tag: item.tag, status: item.status,
                            warnings: item.badges.filter(\.isWarning), isSelected: selection == item.id,
                            spoken: item.spokenDescription) {
                    selection = item.id
                }
                .id(item.id)
                .contextMenu { ItemActionMenu(item: item, requestChange: requestChange) }
            }
        }
        .card()
    }
}

struct CardHeader: View {
    let title: String
    let subtitle: String?
    let appPath: String?
    let ownerKind: ItemOwner.Kind?

    var body: some View {
        HStack(spacing: 10) {
            OwnerIcon(appPath: appPath, kind: ownerKind, size: 26)
            Text(title)
                .font(.headline)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .help(subtitle ?? "")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isHeader)
    }
}

/// One item: its name, when it runs, and whether it's running or off.
struct ItemCardRow: View {
    let title: String
    let tag: String
    let status: BackgroundItem.Status
    let warnings: [ItemBadge]
    let isSelected: Bool
    let spoken: String
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack(spacing: 8) {
                Text(title)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let warning = warnings.first {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(isSelected ? .white : .orange)
                        .help(warnings.map(\.label).joined(separator: ", ") + ": " + warning.explanation)
                }
                Spacer(minLength: 12)
                Text(tag)
                    .foregroundStyle(isSelected ? .white.opacity(0.85) : .secondary)
                StatusIndicator(status: status, onAccent: isSelected)
                    .frame(width: 34, alignment: .trailing)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .foregroundStyle(isSelected ? .white : .primary)
            .background(isSelected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint("Shows its details. Right-click for more.")
    }
}

/// A green dot while running, "Off" when switched off, nothing otherwise.
struct StatusIndicator: View {
    let status: BackgroundItem.Status
    let onAccent: Bool

    var body: some View {
        switch status {
        case .running:
            Circle()
                .fill(.green)
                .frame(width: 8, height: 8)
                .help("Running")
        case .off:
            Text("Off")
                .font(.caption.weight(.semibold))
                .foregroundStyle(onAccent ? .white : .orange)
        case .notRunning, .notLoaded, .unknown:
            Color.clear.frame(width: 8, height: 8)
        }
    }
}

/// The owner app's own icon, or a symbol for developers and unknown owners.
struct OwnerIcon: View {
    let appPath: String?
    let kind: ItemOwner.Kind?
    var size: CGFloat = 22

    var body: some View {
        Image(nsImage: icon)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    private var icon: NSImage {
        if let appPath, FileManager.default.fileExists(atPath: appPath) {
            return NSWorkspace.shared.icon(forFile: appPath)
        }
        let symbol = switch kind {
        case .app?: "questionmark.app.dashed"   // its app is gone
        case .developer?, .unidentifiedDeveloper?: "person.crop.square"
        case nil: "questionmark.square.dashed"
        }
        return NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage()
    }
}

/// What Stowaway removed, each with Restore (SW-47).
struct RemovedCard: View {
    let removed: [RemovedItem]
    let restore: (RemovedItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.uturn.backward.circle")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: 26)
                    .accessibilityHidden(true)
                Text("Removed by Stowaway")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            ForEach(removed) { entry in
                Divider().padding(.leading, 14)
                RemovedRow(title: entry.title, removedAt: entry.removedAt, originalPath: entry.originalPath) {
                    restore(entry)
                }
            }
        }
        .card()
    }
}

struct RemovedRow: View {
    let title: String
    let removedAt: Date
    let originalPath: String
    let restore: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .lineLimit(1)
            Spacer(minLength: 12)
            Text(removedAt, format: .relative(presentation: .named))
                .foregroundStyle(.secondary)
            Button("Restore", action: restore)
                .help("Move its plist back to \(originalPath) and load it again")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }
}

/// Files in the launchd folders that launchd ignores.
struct IgnoredFilesCard: View {
    let problems: [LaunchdProblem]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Files launchd ignores")
                .font(.headline)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .accessibilityAddTraits(.isHeader)
            ForEach(problems, id: \.path) { problem in
                Divider().padding(.leading, 14)
                HStack(spacing: 8) {
                    Text((problem.path as NSString).lastPathComponent)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 12)
                    Text(problem.reason.prefix(1).uppercased() + problem.reason.dropFirst())
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .help(problem.path)
            }
        }
        .card()
    }
}
