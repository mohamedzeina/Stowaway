import StowawayCore
import SwiftUI

/// What Stowaway changed and when (SW-48): a toolbar button, shown once
/// anything was changed, opening the list in a popover.
struct HistoryButton: View {
    let activity: [Activity]
    @State private var isShowing = false

    var body: some View {
        Button {
            isShowing.toggle()
        } label: {
            Label("History", systemImage: "clock.arrow.circlepath")
        }
        .help("What Stowaway changed, and when")
        .popover(isPresented: $isShowing, arrowEdge: .bottom) {
            HistoryList(activity: activity)
        }
    }
}

struct HistoryList: View {
    let activity: [Activity]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("What Stowaway Changed")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .padding(14)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(activity) { entry in
                        HistoryRow(action: entry.action, actionName: entry.actionName, title: entry.title,
                                   ownerName: entry.ownerName, date: entry.date, note: entry.note)
                        if entry.id != activity.last?.id { Divider().padding(.leading, 42) }
                    }
                }
            }
            .frame(maxHeight: 360)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 360)
    }
}

struct HistoryRow: View {
    let action: Activity.Action
    let actionName: String
    let title: String
    let ownerName: String?
    let date: Date
    let note: String?

    private var symbol: String {
        switch action {
        case .switchedOff: "pause.circle"
        case .switchedOn: "play.circle"
        case .removed: "trash.circle"
        case .restored: "arrow.uturn.backward.circle"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(titleWithOwner(title, ownerName))
                    .lineLimit(1)
                Text("\(actionName) \(date, format: .relative(presentation: .named))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let note {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}
