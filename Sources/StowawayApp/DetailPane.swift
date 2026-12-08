import StowawayCore
import SwiftUI

/// Everything known about the selected item (SW-31), in sections from
/// `BackgroundItem.details`.
struct DetailPane: View {
    let inventory: Inventory
    let selection: BackgroundItem.ID?
    let requestChange: (BackgroundItem, ChangeKind) -> Void
    @AppStorage("showingTechnicalDetails") private var showingTechnical = false

    /// Sections for people who want to see how it's set up, folded away.
    private static let technical: Set<String> = ["Launch settings", "BTM record"]

    private var selected: (item: BackgroundItem, owner: ItemOwner?)? {
        for group in inventory.groups {
            if let item = group.items.first(where: { $0.id == selection }) { return (item, group.owner) }
        }
        return nil
    }

    var body: some View {
        if let (item, owner) = selected {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            OwnerIcon(owner: owner)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.title)
                                    .font(.title3.weight(.semibold))
                                    .textSelection(.enabled)
                                if item.title != item.name {
                                    CodeText(text: item.name, color: .secondaryLabelColor)
                                }
                            }
                        }
                        Text(item.summary)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        ItemActionBar(item: item, requestChange: requestChange)
                            .padding(.top, 4)
                    }
                    let sections = item.details(owner: owner)
                    ForEach(sections.filter { !Self.technical.contains($0.title) }, id: \.title) { section in
                        DetailSectionView(section: section)
                    }
                    let technical = sections.filter { Self.technical.contains($0.title) }
                    if !technical.isEmpty {
                        DisclosureGroup("Technical details", isExpanded: $showingTechnical) {
                            VStack(alignment: .leading, spacing: 16) {
                                ForEach(technical, id: \.title) { DetailSectionView(section: $0) }
                            }
                            .padding(.top, 8)
                        }
                        .font(.headline)
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            ContentUnavailableView("No item selected", systemImage: "sidebar.trailing",
                                   description: Text("Select an item to see everything Stowaway knows about it."))
        }
    }
}

struct DetailSectionView: View {
    let section: DetailSection

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(section.title)
                .font(.headline)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 5) {
                ForEach(Array(section.rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        Text(row.label)
                            .foregroundStyle(.secondary)
                            .gridColumnAlignment(.trailing)
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            if row.isCode {
                                CodeText(text: row.value)
                            } else {
                                Text(row.value)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if row.isMissing {
                                Text("gone")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                }
            }
            .font(.callout)
        }
    }
}
