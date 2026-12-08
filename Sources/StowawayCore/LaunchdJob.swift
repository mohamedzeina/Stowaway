import Foundation

/// A folder that launchd loads jobs from.
public struct LaunchdFolder: Sendable, Equatable {
    public enum Domain: Sendable, Equatable {
        /// `~/Library/LaunchAgents`: runs as the user, only for them.
        case userAgent
        /// `/Library/LaunchAgents`: runs as each user who logs in.
        case globalAgent
        /// `/Library/LaunchDaemons`: runs as root, for the whole Mac.
        case daemon
    }

    public var path: String
    public var domain: Domain

    public init(path: String, domain: Domain) {
        self.path = path
        self.domain = domain
    }

    /// The three folders third-party software installs into. Apple's own
    /// jobs live in `/System/Library`, which Stowaway leaves alone (scope).
    public static func standard(home: String = NSHomeDirectory()) -> [LaunchdFolder] {
        [
            LaunchdFolder(path: (home as NSString).appendingPathComponent("Library/LaunchAgents"), domain: .userAgent),
            LaunchdFolder(path: "/Library/LaunchAgents", domain: .globalAgent),
            LaunchdFolder(path: "/Library/LaunchDaemons", domain: .daemon),
        ]
    }
}

/// One launchd job, read from its plist file (SW-11). Only the keys that
/// explain what the job is and when it runs; the rest are listed by name.
public struct LaunchdJob: Sendable, Equatable {
    public enum KeepAlive: Sendable, Equatable {
        /// `KeepAlive` is missing or `false`.
        case no
        /// `KeepAlive` is `true`: restarted whenever it stops.
        case always
        /// `KeepAlive` is a dictionary: restarted under these conditions.
        case when([String])
    }

    /// The plist file.
    public var path: String
    public var domain: LaunchdFolder.Domain
    /// Where the file points, if it's a symbolic link (Homebrew uses these).
    public var linkDestination: String?
    public var label: String?
    /// `Program`, or else the first of `ProgramArguments`.
    public var executable: String?
    public var arguments: [String]
    public var runAtLoad: Bool
    public var keepAlive: KeepAlive
    /// `StartInterval`, in seconds.
    public var startInterval: Int?
    public var hasCalendarSchedule: Bool
    /// `WatchPaths` and `QueueDirectories`: started when these change.
    public var watchedPaths: [String]
    /// `Disabled` in the plist itself (launchd's own override database is separate).
    public var disabledInPlist: Bool
    /// Every other key in the plist, sorted, so the detail view can show them.
    public var otherKeys: [String]

    public init(path: String, domain: LaunchdFolder.Domain, linkDestination: String? = nil,
                label: String? = nil, executable: String? = nil, arguments: [String] = [],
                runAtLoad: Bool = false, keepAlive: KeepAlive = .no, startInterval: Int? = nil,
                hasCalendarSchedule: Bool = false, watchedPaths: [String] = [],
                disabledInPlist: Bool = false, otherKeys: [String] = []) {
        self.path = path
        self.domain = domain
        self.linkDestination = linkDestination
        self.label = label
        self.executable = executable
        self.arguments = arguments
        self.runAtLoad = runAtLoad
        self.keepAlive = keepAlive
        self.startInterval = startInterval
        self.hasCalendarSchedule = hasCalendarSchedule
        self.watchedPaths = watchedPaths
        self.disabledInPlist = disabledInPlist
        self.otherKeys = otherKeys
    }
}

/// A file in a launchd folder that couldn't be read as a job.
public struct LaunchdProblem: Sendable, Equatable {
    public var path: String
    public var reason: String

    public init(path: String, reason: String) {
        self.path = path
        self.reason = reason
    }
}

public struct LaunchdScan: Sendable, Equatable {
    public var jobs: [LaunchdJob]
    public var problems: [LaunchdProblem]

    public init(jobs: [LaunchdJob] = [], problems: [LaunchdProblem] = []) {
        self.jobs = jobs
        self.problems = problems
    }
}

extension LaunchdJob {
    static let explainedKeys: Set<String> = [
        "Label", "Program", "ProgramArguments", "RunAtLoad", "KeepAlive",
        "StartInterval", "StartCalendarInterval", "WatchPaths", "QueueDirectories", "Disabled",
    ]

    /// Read one plist (XML or binary). Throws `LaunchdJob.ReadError` when
    /// the data isn't a property list, its top level isn't a dictionary, or
    /// the dictionary is empty.
    public static func parse(_ data: Data, path: String, domain: LaunchdFolder.Domain,
                             linkDestination: String? = nil) throws -> LaunchdJob {
        let plist: Any
        do {
            plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        } catch {
            throw ReadError.notAPropertyList
        }
        guard let dict = plist as? [String: Any] else { throw ReadError.notADictionary }
        // Seen in the wild: Google's old updater leaves `<dict/>` files behind.
        guard !dict.isEmpty else { throw ReadError.empty }

        let arguments = (dict["ProgramArguments"] as? [Any])?.compactMap { $0 as? String } ?? []
        let keepAlive: KeepAlive = switch dict["KeepAlive"] {
        case let flag as Bool: flag ? .always : .no
        case let conditions as [String: Any]: .when(conditions.keys.sorted())
        default: .no
        }
        let watched = ["WatchPaths", "QueueDirectories"].flatMap {
            (dict[$0] as? [Any])?.compactMap { $0 as? String } ?? []
        }
        return LaunchdJob(
            path: path,
            domain: domain,
            linkDestination: linkDestination,
            label: dict["Label"] as? String,
            executable: (dict["Program"] as? String) ?? arguments.first,
            arguments: arguments,
            runAtLoad: dict["RunAtLoad"] as? Bool ?? false,
            keepAlive: keepAlive,
            startInterval: (dict["StartInterval"] as? NSNumber)?.intValue,
            hasCalendarSchedule: dict["StartCalendarInterval"] != nil,
            watchedPaths: watched,
            disabledInPlist: dict["Disabled"] as? Bool ?? false,
            otherKeys: dict.keys.filter { !explainedKeys.contains($0) }.sorted()
        )
    }

    public enum ReadError: Error, Equatable, CustomStringConvertible {
        case notAPropertyList
        case notADictionary
        case empty

        public var description: String {
            switch self {
            case .notAPropertyList: "not a property list"
            case .notADictionary: "the property list isn't a dictionary"
            case .empty: "empty, so launchd ignores it"
            }
        }
    }
}

extension LaunchdScan {
    /// Read every `.plist` in `folders`. A missing folder is skipped (the
    /// user's own LaunchAgents folder often doesn't exist); a file that
    /// can't be read is a problem, never a failed scan. Needs no admin
    /// rights: these folders are readable by everyone.
    public static func scan(_ folders: [LaunchdFolder], fileManager: FileManager = .default) -> LaunchdScan {
        var scan = LaunchdScan()
        for folder in folders {
            guard let names = try? fileManager.contentsOfDirectory(atPath: folder.path) else { continue }
            for name in names.sorted() where name.hasSuffix(".plist") && !name.hasPrefix(".") {
                let path = (folder.path as NSString).appendingPathComponent(name)
                let link = try? fileManager.destinationOfSymbolicLink(atPath: path)
                guard let data = fileManager.contents(atPath: path) else {
                    let reason = link != nil && !fileManager.fileExists(atPath: path)
                        ? "a link to a file that no longer exists (\(link!))"
                        : "couldn't be read"
                    scan.problems.append(LaunchdProblem(path: path, reason: reason))
                    continue
                }
                do {
                    scan.jobs.append(try LaunchdJob.parse(data, path: path, domain: folder.domain, linkDestination: link))
                } catch {
                    scan.problems.append(LaunchdProblem(path: path, reason: "\(error)"))
                }
            }
        }
        return scan
    }
}
