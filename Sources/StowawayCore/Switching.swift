import Foundation

/// Switching a launchd job off and on again (SW-41): `launchctl bootout`
/// stops it and unloads it, `launchctl disable` keeps launchd from loading it
/// again, even after a restart. Nothing is moved or deleted, and switching
/// it on (`enable`, then `bootstrap`) undoes both.
public struct SwitchPlan: Sendable, Equatable {
    public enum Direction: Sendable, Equatable {
        case off, on
    }

    /// One `launchctl` command.
    public struct Step: Sendable, Equatable {
        public var arguments: [String]
        /// Error messages that mean it was already so: booting out a job
        /// that isn't loaded, bootstrapping one that is.
        public var alreadyDone: [String]

        public init(_ arguments: [String], alreadyDone: [String] = []) {
            self.arguments = arguments
            self.alreadyDone = alreadyDone
        }
    }

    public var direction: Direction
    public var label: String
    /// `system` for daemons, `gui/<uid>` for agents.
    public var domain: String
    public var steps: [Step]
    /// Daemons belong to the whole Mac: changing them takes an
    /// administrator password (SW-40). Agents are the user's own.
    public var needsAdmin: Bool
    /// Registered from inside its app rather than a plist of its own
    /// (SW-45): switching on only enables it, and its app loads it again.
    public var isInsideApp = false

    /// For the confirmation: what will happen, in plain words.
    public var explanation: String {
        switch direction {
        case .off:
            "It stops now and won't start again, even after a restart, until you switch it on. "
                + "Nothing is deleted. Whatever relies on it may stop working while it's off. "
                + "System Settings keeps showing its app's switch as it was: that switch covers all of the app's items."
                + (needsAdmin ? " It runs for the whole Mac, so macOS asks for an administrator password." : "")
        case .on:
            (isInsideApp
                ? "It can start again: its app loads it the next time it asks for it, or at the next login."
                : "launchd may start it again, as it did before it was switched off.")
                + (needsAdmin ? " It runs for the whole Mac, so macOS asks for an administrator password." : "")
        }
    }
}

/// Why an item can't be switched here.
public enum SwitchRefusal: Error, Sendable, Equatable, CustomStringConvertible {
    /// Not a launchd job: Spotlight and Quick Look plug-ins, background
    /// app refresh.
    case notALaunchdJob
    /// An app that opens at login: that's set in System Settings or in the
    /// app itself, not in launchd.
    case opensAtLogin
    /// One of Apple's own: macOS needs those.
    case apple
    /// Switching on needs the plist, and it's gone.
    case plistGone

    public var description: String {
        switch self {
        case .notALaunchdJob: "It isn't something launchd starts, so there's no switch for it here."
        case .opensAtLogin: "It's an app that opens at login. To stop that, use Login Items & Extensions in System Settings, or the app's own settings."
        case .apple: "It's part of macOS, so Stowaway leaves it alone. macOS protects it, and other things rely on it."
        case .plistGone: "Its plist is gone, so there's nothing to switch back on."
        }
    }
}

extension BackgroundItem {
    /// Whether it's one of Apple's: by label, or by signature.
    var isApple: Bool {
        (launchdLabel ?? name).hasPrefix("com.apple.") || signature?.kind == .apple
    }

    /// What switching it off or on would run, or why it can't be.
    public func switchPlan(_ direction: SwitchPlan.Direction, userID: Int) -> Result<SwitchPlan, SwitchRefusal> {
        if kind == .app { return .failure(.opensAtLogin) }
        if isInsideApp { return insideAppSwitchPlan(direction, userID: userID) }
        guard let job, let label = job.label ?? launchdLabel, !label.isEmpty else { return .failure(.notALaunchdJob) }
        if isProtected { return .failure(.apple) }
        let needsAdmin = scope == .system
        let domain = needsAdmin ? "system" : "gui/\(userID)"
        let target = "\(domain)/\(label)"
        var steps: [SwitchPlan.Step] = []
        switch direction {
        case .off:
            // Booting out a job that isn't loaded fails with one of these.
            if runState != .notLoaded {
                steps.append(.init(["bootout", target], alreadyDone: ["No such process", "Could not find specified service"]))
            }
            steps.append(.init(["disable", target]))
        case .on:
            if isGone(job.path) || missingFiles.contains(where: { $0.kind == .plist }) { return .failure(.plistGone) }
            steps.append(.init(["enable", target]))
            if runState == .notLoaded || runState == nil {
                steps.append(.init(["bootstrap", domain, job.linkDestination ?? job.path],
                                   alreadyDone: ["already loaded", "service already loaded"]))
            }
        }
        return .success(SwitchPlan(direction: direction, label: label, domain: domain, steps: steps, needsAdmin: needsAdmin))
    }

    /// An agent, daemon or login item registered from inside its app
    /// (`SMAppService`, SW-45): launchd knows it by the label in its BTM
    /// identifier, and `disable` keeps it from loading whatever registered
    /// it. There's no plist to bootstrap, so switching on only enables it.
    private func insideAppSwitchPlan(_ direction: SwitchPlan.Direction, userID: Int) -> Result<SwitchPlan, SwitchRefusal> {
        guard let label = launchdLabel, !label.isEmpty else { return .failure(.notALaunchdJob) }
        if isProtected { return .failure(.apple) }
        let needsAdmin = scope == .system
        let domain = needsAdmin ? "system" : "gui/\(userID)"
        let target = "\(domain)/\(label)"
        var steps: [SwitchPlan.Step] = []
        switch direction {
        case .off:
            if runState != .notLoaded {
                steps.append(.init(["bootout", target], alreadyDone: ["No such process", "Could not find specified service"]))
            }
            steps.append(.init(["disable", target]))
        case .on:
            steps.append(.init(["enable", target]))
        }
        return .success(SwitchPlan(direction: direction, label: label, domain: domain, steps: steps,
                                   needsAdmin: needsAdmin, isInsideApp: true))
    }
}

extension BackgroundItem {
    /// An agent, daemon or login item its app registered from inside its
    /// own bundle (`SMAppService`) rather than a plist in a launchd folder
    /// (SW-45). It comes and goes with its app: it can be switched off, but
    /// removing it means removing the app.
    public var isInsideApp: Bool {
        !isLegacy && job == nil && [.agent, .daemon, .loginItem].contains(kind) && launchdLabel != nil
    }
}

/// How a switch went.
public enum SwitchOutcome: Sendable, Equatable {
    case done
    /// The password dialog was cancelled: nothing changed.
    case cancelled
    case failed(String)
}

extension SwitchPlan {
    /// Run it: as the user, one `launchctl` at a time, or for daemons all
    /// at once behind a single administrator password prompt.
    public func perform(on system: System) -> SwitchOutcome {
        if needsAdmin {
            do {
                try system.runAsAdministrator(shellScript)
                return .done
            } catch {
                let text = "\(error)"
                // osascript says "User canceled. (-128)".
                if text.contains("-128") || text.range(of: "cancel", options: .caseInsensitive) != nil { return .cancelled }
                return .failed(text)
            }
        }
        for step in steps {
            do {
                _ = try system.launchctl(step.arguments)
            } catch let SystemError.failed(_, _, message) where step.alreadyDone.contains(where: message.contains) {
                continue
            } catch {
                return .failed("\(error)")
            }
        }
        return .done
    }

    /// The steps as one `sh` script, for the administrator prompt. A step
    /// that fails with an "already done" message carries on; any other
    /// failure stops the script and reports what `launchctl` said.
    var shellScript: String {
        steps.map(\.shellLine).joined(separator: "\n")
    }
}

extension SwitchPlan.Step {
    /// The step as one `sh` line: an "already done" failure carries on, any
    /// other stops the script with launchctl's message.
    var shellLine: String {
        let command = (["/bin/launchctl"] + arguments.map(shellQuoted)).joined(separator: " ")
        let tolerated = alreadyDone.map { "*" + shellQuoted($0) + "*" }.joined(separator: "|")
        if tolerated.isEmpty { return "\(command) || exit $?" }
        return "out=$(\(command) 2>&1) || case \"$out\" in \(tolerated)) ;; *) echo \"$out\" >&2; exit 1;; esac"
    }
}

/// `'it'\''s'`: safe inside `sh` whatever the text.
func shellQuoted(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
}
