import StowawayCore
import SwiftUI

/// Everything known about the selected item (SW-31), in sections from
/// `BackgroundItem.details`.
struct DetailPane: View {
    let inventory: Inventory
    let selection: BackgroundItem.ID?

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
                            CodeText(text: item.name, font: .systemFont(ofSize: NSFont.systemFontSize + 3, weight: .semibold))
                        }
                        Text(item.summary)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        ItemActionBar(item: item)
                            .padding(.top, 4)
                    }
                    ForEach(item.details(owner: owner), id: \.title) { section in
                        DetailSectionView(section: section)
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
