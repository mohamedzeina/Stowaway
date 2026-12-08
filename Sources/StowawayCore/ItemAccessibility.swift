extension BackgroundItem {
    /// One sentence VoiceOver reads for a row (SW-36): name, kind, whether
    /// it's running and switched on, what it does, and its badges.
    public var spokenDescription: String {
        var parts = [title, kind.displayName]
        switch runState {
        case .running?: parts.append("running")
        case .notRunning?: parts.append("not running")
        case .notLoaded?: parts.append("not loaded")
        case nil: break
        }
        switch switchState {
        case .on: parts.append("switched on")
        case .off: parts.append("switched off")
        case .disabled: parts.append("disabled")
        case .unknown: break
        }
        var sentences = [parts.joined(separator: ", ") + "."]
        sentences.append(summary)
        if let known { sentences.append("\(known.item.name): \(known.item.does)") }
        if !badges.isEmpty { sentences.append(badges.map(\.label).joined(separator: ", ") + ".") }
        return sentences.map { $0.hasSuffix(".") ? $0 : $0 + "." }.joined(separator: " ")
    }
}
