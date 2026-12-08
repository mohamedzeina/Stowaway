import AppKit
import SwiftUI

/// Selectable text for paths and identifiers. SwiftUI's `Text` hyphenates
/// long words ("1dot1dot1.ma-cos"), which garbles a path; an AppKit label
/// never does, wraps where it has to, and copies exactly what it shows.
struct CodeText: NSViewRepresentable {
    let text: String
    var font: NSFont = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize + 1, weight: .regular)
    var color: NSColor = .labelColor

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.isSelectable = true
        field.lineBreakMode = .byCharWrapping
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        field.stringValue = text
        field.font = font
        field.textColor = color
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView field: NSTextField, context: Context) -> CGSize? {
        let width = proposal.width ?? 320
        field.preferredMaxLayoutWidth = width
        let fitted = field.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)) ?? field.fittingSize
        return CGSize(width: width, height: ceil(fitted.height))
    }
}
