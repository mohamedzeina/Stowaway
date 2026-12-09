import Foundation

extension BackgroundItem {
    /// What the item does, in plain words (SW-23): when it runs and for
    /// whom, from its type and its plist's keys. "Starts when the Mac starts
    /// up and keeps running, as root for the whole Mac."
    public var summary: String {
        var sentences: [String] = []
        switch kind {
        case .app: sentences.append("Opens when you log in.")
        case .loginItem: sentences.append("Starts when you log in.")
        case .spotlight: sentences.append("A Spotlight plug-in: lets Spotlight search inside this app's files.")
        case .quickLook: sentences.append("A Quick Look plug-in: shows previews of this app's files.")
        case .backgroundAppRefresh: sentences.append("Lets the app refresh its content in the background.")
        case .agent, .daemon: sentences.append(launchdSentence)
        case .developer, .unknown: sentences.append("A background item of a kind Stowaway doesn't know.")
        }
        if let job, job.disabledInPlist { sentences.append("Its plist switches it off.") }
        if looksLikeUpdater { sentences.append("Its name suggests it checks for updates.") }
        return sentences.joined(separator: " ")
    }

    private var forWhom: String {
        switch scope {
        case .user: "for you"
        case .allUsers: "for every user who logs in"
        case .system: "as root for the whole Mac"
        }
    }

    private var launchdSentence: String {
        guard job != nil else {
            // A modern agent inside its app, or a plist Stowaway couldn't read.
            return isLegacy ? "Runs in the background, \(forWhom)." : "Runs in the background when its app asks, \(forWhom)."
        }
        return capitalized(list(whenParts)) + ", \(forWhom)."
    }

    /// When a launchd job runs, as phrases: "starts when you log in",
    /// "keeps running". Empty without a plist.
    var whenParts: [String] {
        guard let job else { return [] }
        var when: [String] = []
        if job.runAtLoad { when.append(kind == .daemon || scope == .system ? "starts when the Mac starts up" : "starts when you log in") }
        switch job.keepAlive {
        case .always: when.append("keeps running")
        case .when: when.append("is restarted when needed")
        case .no: break
        }
        if let interval = job.startInterval, interval > 0 { when.append("runs every \(duration(interval))") }
        if job.hasCalendarSchedule { when.append("runs on a schedule") }
        if !job.watchedPaths.isEmpty { when.append("runs when certain files change") }
        if when.isEmpty {
            when.append(job.otherKeys.contains { ["MachServices", "Sockets", "LaunchEvents"].contains($0) }
                ? "starts when another program asks for it"
                : "doesn't start by itself")
        }
        return when
    }

    /// When it runs, as a short sentence without "for whom" (SW-37's detail
    /// pane): "Starts when you log in and keeps running."
    public var schedule: String {
        switch kind {
        case .agent, .daemon:
            let parts = whenParts
            return parts.isEmpty ? (isLegacy ? "In the background." : "When its app asks.") : capitalized(list(parts)) + "."
        default:
            return summary
        }
    }

    var looksLikeUpdater: Bool {
        [name, job?.label ?? "", job?.executable ?? ""].contains { $0.range(of: "updat", options: .caseInsensitive) != nil }
    }
}

/// 3600 → "hour", 7200 → "2 hours", 600 → "10 minutes".
func duration(_ seconds: Int) -> String {
    let units: [(Int, String)] = [(86400, "day"), (3600, "hour"), (60, "minute"), (1, "second")]
    for (size, unit) in units where seconds % size == 0 {
        let count = seconds / size
        return count == 1 ? unit : "\(count) \(unit)s"
    }
    return "\(seconds) seconds"
}

/// ["a", "b", "c"] → "a, b and c".
func list(_ parts: [String]) -> String {
    guard parts.count > 1 else { return parts.first ?? "" }
    return parts.dropLast().joined(separator: ", ") + " and " + parts.last!
}

func capitalized(_ text: String) -> String {
    text.prefix(1).uppercased() + text.dropFirst()
}
