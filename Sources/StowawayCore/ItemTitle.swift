import Foundation

extension BackgroundItem {
    /// A name for people (SW-37): the known item's name, or the meaningful
    /// end of a reverse-DNS label ("com.windscribe.helper.macos" →
    /// "Windscribe Helper"). Names that aren't labels are kept as they are.
    /// The label itself stays in the detail pane.
    public var title: String {
        if let known { return known.item.name }
        return Self.humanized(label: name) ?? name
    }

    /// Words that say what kind of thing it is, not which one.
    private static let genericWords: Set<String> = [
        "daemon", "agent", "helper", "service", "services", "updater", "update", "launcher", "xpc", "server",
        "wake", "check", "login", "startup", "plist", "job",
    ]
    /// Parts of a label that name the platform or the label's own form.
    private static let platformParts: Set<String> = ["macos", "mac", "osx", "app", "plist"]
    private static let domainParts: Set<String> = [
        "com", "org", "net", "io", "pro", "us", "de", "co", "uk", "dev", "me", "eu", "fr", "jp", "ch",
    ]

    static func humanized(label: String) -> String? {
        guard label.contains("."), !label.contains(" "), !label.contains("/") else { return nil }
        let parts = label.split(separator: ".").map(String.init).filter {
            !platformParts.contains($0.lowercased()) && !$0.isEmpty
        }
        guard let lastIndex = parts.indices.last else { return nil }
        let lastWords = words(parts[lastIndex])
        var chosen = lastWords
        if lastWords.allSatisfy({ genericWords.contains($0.lowercased()) }), lastIndex > 0 {
            let previous = parts[lastIndex - 1]
            if !(lastIndex - 1 == 0 && domainParts.contains(previous.lowercased())) {
                chosen = words(previous) + lastWords
            }
        }
        guard !chosen.isEmpty else { return nil }
        return chosen.map(capitalized).joined(separator: " ")
    }

    /// "backgroundAgent" → ["background", "Agent"]; "privileged_startx" →
    /// ["privileged", "startx"]. Runs of capitals stay together ("XPCHelper"
    /// → ["XPC", "Helper"]).
    static func words(_ part: String) -> [String] {
        var words: [String] = []
        for chunk in part.split(whereSeparator: { $0 == "_" || $0 == "-" }) {
            var current = ""
            let chars = Array(chunk)
            for (i, c) in chars.enumerated() {
                let startsWord = c.isUppercase && !current.isEmpty
                    && (!(chars[i - 1].isUppercase) || (i + 1 < chars.count && chars[i + 1].isLowercase))
                if startsWord { words.append(current); current = "" }
                current.append(c)
            }
            if !current.isEmpty { words.append(current) }
        }
        return words
    }

    private static func capitalized(_ word: String) -> String {
        word.prefix(1).uppercased() + word.dropFirst()
    }
}
