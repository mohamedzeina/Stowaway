import StowawayCore
import SwiftUI

/// What Stowaway removed (SW-47), kept out of the list of what runs: a
/// toolbar button with the count, shown only when something was removed,
/// opens it in a popover with Restore for each.
struct RemovedButton: View {
    let removed: [RemovedItem]
    let restore: (RemovedItem) -> Void
    @State private var isShowing = false

    var body: some View {
        Button {
            isShowing.toggle()
        } label: {
            Label("\(removed.count) Removed", systemImage: "arrow.uturn.backward.circle")
                .labelStyle(.titleAndIcon)
        }
        .help("Items Stowaway removed, which it can put back")
        .popover(isPresented: $isShowing, arrowEdge: .bottom) {
            RemovedList(removed: removed) { entry in
                isShowing = false
                restore(entry)
            }
        }
    }
}

struct RemovedList: View {
    let removed: [RemovedItem]
    let restore: (RemovedItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Removed by Stowaway")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text("Restore puts an item's file back where it was and starts it again.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(removed) { entry in
                        RemovedRow(title: titleWithOwner(entry.title, entry.ownerName), removedAt: entry.removedAt,
                                   originalPath: entry.originalPath, needsAdmin: entry.needsAdmin == true) {
                            restore(entry)
                        }
                        if entry.id != removed.last?.id { Divider().padding(.leading, 14) }
                    }
                }
            }
            .frame(maxHeight: 320)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 380)
    }
}

struct RemovedRow: View {
    let title: String
    let removedAt: Date
    let originalPath: String
    let needsAdmin: Bool
    let restore: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .lineLimit(1)
                Text("Removed \(removedAt, format: .relative(presentation: .named))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Button(needsAdmin ? "Restore…" : "Restore", action: restore)
                .help("Move it back to \(originalPath) and load it again"
                      + (needsAdmin ? ". macOS asks for an administrator password." : ""))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }
}
