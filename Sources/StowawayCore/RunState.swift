import Foundation

/// What `launchctl print <domain>` says about the jobs in one launchd
/// domain (`system`, `gui/501`): which are loaded, which are running, and
/// launchd's own on/off overrides (SW-24). Read without admin rights.
public struct LaunchdDomain: Sendable, Equatable {
    public struct Service: Sendable, Equatable {
        /// The process ID; `nil` when it isn't running.
        public var pid: Int?
        /// How it last exited; `nil` if it hasn't (shown as `-`).
        public var lastExitStatus: Int?

        public init(pid: Int?, lastExitStatus: Int?) {
            self.pid = pid
            self.lastExitStatus = lastExitStatus
        }
    }

    /// Loaded jobs by label. Running apps appear as `application.<bundle id>.…`.
    public var services: [String: Service]
    /// launchd's overrides: `true` enabled, `false` disabled (`launchctl disable`).
    public var overrides: [String: Bool]

    public init(services: [String: Service] = [:], overrides: [String: Bool] = [:]) {
        self.services = services
        self.overrides = overrides
    }

    /// Read `launchctl print` output: only the `services` and `disabled
    /// services` blocks; lines that don't fit are skipped.
    public static func parse(_ text: String) -> LaunchdDomain {
        var domain = LaunchdDomain()
        var block: String?
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            // Blocks we read start one tab in: "\tservices = {".
            if line.hasPrefix("\t"), !line.hasPrefix("\t\t"), trimmed.hasSuffix("= {") {
                block = String(trimmed.dropLast(3)).trimmingCharacters(in: .whitespaces)
                continue
            }
            if line.hasPrefix("\t"), !line.hasPrefix("\t\t"), trimmed == "}" {
                block = nil
                continue
            }
            switch block {
            case "services":
                // "       587      - 	com.docker.vmnetd"
                let parts = trimmed.split(whereSeparator: \.isWhitespace)
                guard parts.count >= 3, let pid = Int(parts[0]) else { continue }
                let label = parts[2...].joined(separator: " ")
                domain.services[label] = Service(pid: pid > 0 ? pid : nil, lastExitStatus: Int(parts[1]))
            case "disabled services":
                // "\"com.docker.helper\" => enabled"
                guard let arrow = trimmed.range(of: " => ") else { continue }
                let label = trimmed[..<arrow.lowerBound].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                switch trimmed[arrow.upperBound...] {
                case "enabled": domain.overrides[label] = true
                case "disabled": domain.overrides[label] = false
                default: continue
                }
            default:
                continue
            }
        }
        return domain
    }
}

/// Whether an item is running now (SW-24).
public enum RunState: Sendable, Equatable {
    case running(pid: Int)
    /// Loaded by launchd but not running, e.g. waiting for its schedule.
    case notRunning(lastExitStatus: Int?)
    /// launchd doesn't have it loaded: switched off, or never started.
    case notLoaded
}

extension BackgroundItem {
    /// The label launchd knows it by: the plist's, or else the one in its
    /// BTM identifier (login items and agents inside apps use their bundle
    /// identifier).
    var launchdLabel: String? {
        if let label = job?.label { return label }
        guard [.agent, .daemon, .loginItem].contains(kind), let id = record?.identifier,
              let dot = id.firstIndex(of: "."), Int(id[..<dot]) != nil else { return nil }
        return String(id[id.index(after: dot)...])
    }

    /// When it last ran, as the BTM dump records it ("Last ran in
    /// background … ago" in System Settings).
    public var lastUsed: Date? { record?.lastUse }
}

extension Inventory {
    /// The same inventory with `runState` filled in from launchd's `system`
    /// domain (daemons) and the user's `gui/<uid>` domain (agents, login
    /// items, apps). A domain that couldn't be read leaves its items' state
    /// unknown; plug-ins and background app refresh have none.
    public func readingRunStates(system: LaunchdDomain?, user: LaunchdDomain?) -> Inventory {
        var inventory = self
        for g in inventory.groups.indices {
            let bundleID = inventory.groups[g].owner?.bundleIdentifier
            for i in inventory.groups[g].items.indices {
                let item = inventory.groups[g].items[i]
                let domain = item.scope == .system ? system : user
                guard let domain else { continue }
                if item.kind == .app {
                    // Running apps are listed as application.<bundle id>.<numbers>.
                    guard let bundleID else { continue }
                    let running = domain.services.first { $0.key.hasPrefix("application.\(bundleID).") && $0.value.pid != nil }
                    inventory.groups[g].items[i].runState = running.map { .running(pid: $0.value.pid!) } ?? .notRunning(lastExitStatus: nil)
                } else if let label = item.launchdLabel {
                    inventory.groups[g].items[i].launchdOverride = domain.overrides[label]
                    let service = domain.services[label]
                    inventory.groups[g].items[i].runState = switch service {
                    case let service?: service.pid.map { .running(pid: $0) } ?? .notRunning(lastExitStatus: service.lastExitStatus)
                    case nil: .notLoaded
                    }
                }
            }
        }
        return inventory
    }
}
