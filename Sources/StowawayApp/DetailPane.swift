import AppKit
import StowawayCore
import SwiftUI

/// The selected item (SW-31, SW-37): a header with its status, what it
/// does in plain words, a few key facts and the actions. Everything else is
/// folded under Technical details.
struct DetailPane: View {
    let item: BackgroundItem?
    let owner: ItemOwner?
    let requestChange: (BackgroundItem, ChangeKind) -> Void

    var body: some View {
        if let item {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    DetailHeader(title: item.title, label: item.title == item.name ? nil : item.name,
                                 ownerName: owner?.name, appPath: owner?.appPath, ownerKind: owner?.kind,
                                 status: item.status)
                    ItemActionBar(item: item, requestChange: requestChange)
                    if item.plainDescription != nil || item.known != nil {
                        DetailDescription(text: item.plainDescription, ifRemoved: item.known?.item.ifRemoved)
                    }
                    WarningList(warnings: item.badges.filter(\.isWarning))
                    if let note = item.appNote(owner: owner) {
                        AppNoteView(note: note, appName: owner?.name)
                    }
                    KeyFacts(facts: item.keyFacts())
                    TechnicalDetails(sections: item.details(owner: owner))
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            ContentUnavailableView("No item selected", systemImage: "sidebar.trailing",
                                   description: Text("Select an item to see what it does."))
        }
    }
}

/// Big icon, the item's name, its owner and a status pill.
struct DetailHeader: View {
    let title: String
    let label: String?
    let ownerName: String?
    let appPath: String?
    let ownerKind: ItemOwner.Kind?
    let status: BackgroundItem.Status

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            OwnerIcon(appPath: appPath, kind: ownerKind, size: 56)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.title2.weight(.semibold))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if let ownerName {
                    Text(ownerName)
                        .foregroundStyle(.secondary)
                }
                StatusPill(status: status)
                    .padding(.top, 2)
            }
        }
        .help(label ?? "")
    }
}

/// "● Running", "● Off", "Not running".
struct StatusPill: View {
    let status: BackgroundItem.Status

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(status.label)
                .font(.caption.weight(.medium))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.14), in: Capsule())
        .accessibilityElement(children: .combine)
    }

    private var color: Color {
        switch status {
        case .running: .green
        case .off: .orange
        case .notRunning, .notLoaded, .unknown: .secondary
        }
    }
}

/// What it does, and what happens without it when that's known.
struct DetailDescription: View {
    let text: String?
    let ifRemoved: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let text {
                Text(text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let ifRemoved {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Without it")
                        .font(.subheadline.weight(.semibold))
                    Text(ifRemoved)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
            }
        }
    }
}

/// Left behind, unsigned and the like, each with why it matters.
struct WarningList: View {
    let warnings: [ItemBadge]

    var body: some View {
        if !warnings.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(warnings, id: \.self) { warning in
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(warning.label).fontWeight(.semibold)
                            Text(warning.explanation)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

/// Why an item that belongs to its app can only be switched off, or where
/// an app that opens at login is set (SW-45).
struct AppNoteView: View {
    let note: AppNote
    let appName: String?

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 8) {
                Text(note.text)
                    .fixedSize(horizontal: false, vertical: true)
                switch note.action {
                case let .revealApp(path)?:
                    Button("Show \(appName ?? "App") in Finder") { ItemActionsRunner.reveal(path) }
                        .controlSize(.small)
                case .openLoginItemsSettings?:
                    Button("Open Login Items Settings") { ItemActionsRunner.openLoginItemsSettings() }
                        .controlSize(.small)
                case nil:
                    EmptyView()
                }
            }
        } icon: {
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

/// When, Runs for, Signed by, Last ran.
struct KeyFacts: View {
    let facts: [(label: String, value: String)]

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 8) {
            ForEach(facts, id: \.label) { fact in
                GridRow {
                    Text(fact.label)
                        .foregroundStyle(.secondary)
                        .gridColumnAlignment(.leading)
                    Text(fact.value)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// Every detail Stowaway has, folded away by default.
struct TechnicalDetails: View {
    let sections: [DetailSection]
    @AppStorage("showingTechnicalDetails") private var isExpanded = false

    var body: some View {
        DisclosureGroup("Technical details", isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(sections) { DetailSectionView(section: $0) }
            }
            .padding(.top, 10)
        }
    }
}

struct DetailSectionView: View {
    let section: DetailSection

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(section.title)
                .font(.subheadline.weight(.semibold))
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 5) {
                ForEach(section.rows) { row in
                    GridRow {
                        Text(row.label)
                            .foregroundStyle(.secondary)
                            .gridColumnAlignment(.leading)
                        DetailValue(value: row.value, isCode: row.isCode, isMissing: row.isMissing)
                    }
                }
            }
            .font(.callout)
        }
    }
}

struct DetailValue: View {
    let value: String
    let isCode: Bool
    let isMissing: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if isCode {
                CodeText(text: value)
            } else {
                Text(value)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if isMissing {
                Text("gone")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
            }
        }
    }
}
