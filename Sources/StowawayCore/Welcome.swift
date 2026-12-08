/// What the first-run screen says (SW-35): what Stowaway reads, that it
/// changes nothing without asking, and how removal can be undone.
public enum Welcome {
    /// Raise this when the promises change, so the screen shows once more.
    public static let version = 2

    public struct Point: Sendable, Equatable {
        public var symbol: String
        public var title: String
        public var text: String
    }

    public static let title = "Welcome to Stowaway"
    public static let subtitle = "See what runs in the background on your Mac, and who it belongs to."

    public static let points: [Point] = [
        Point(symbol: "eye",
              title: "It reads, with no password",
              text: """
                  The launchd folders, each program's signature, and whether it's running. Reading the full \
                  list that System Settings shows takes your administrator password, and Stowaway only asks \
                  when you choose Show Everything.
                  """),
        Point(symbol: "hand.raised",
              title: "It changes nothing on its own",
              text: """
                  Switching an item off or removing it always waits for you to confirm it first, and changes \
                  that affect the whole Mac ask for your administrator password. macOS's own items are left alone.
                  """),
        Point(symbol: "arrow.uturn.backward",
              title: "Removal can be undone",
              text: """
                  Stowaway doesn't delete files: a removed item's plist is moved to Stowaway's own Removed \
                  folder, and Restore puts it back.
                  """),
    ]

    /// Whether to show the screen, given the version last seen (0 if never).
    public static func shouldShow(seenVersion: Int) -> Bool { seenVersion < version }
}
