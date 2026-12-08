import Foundation
import StowawayCore

let usage = """
    stowaway \(Stowaway.version): see what runs in the background on your Mac

    Usage:
      stowaway list [--all] [--json]
                                List background items, grouped by owner. Without
                                --all, only the launchd folders are read (no
                                password needed); --all also reads the system's
                                full list, which asks for an admin password.
      stowaway help             Show this help
      stowaway version          Show the version
    """

func fail(_ message: String, status: Int32) -> Never {
    FileHandle.standardError.write(Data("stowaway: \(message)\n".utf8))
    exit(status)
}

var arguments = Array(CommandLine.arguments.dropFirst())
let command = arguments.isEmpty ? "help" : arguments.removeFirst()

switch command {
case "help", "-h", "--help":
    print(usage)
case "version", "--version":
    print(Stowaway.version)
case "list":
    var all = false
    var json = false
    for argument in arguments {
        switch argument {
        case "--all": all = true
        case "--json": json = true
        default: fail("unknown option '\(argument)' for list\n\n\(usage)", status: 64)
        }
    }
    // A failed dump still lists the launchd folders (SW-16); with --json the
    // reason goes to standard error too, so scripts notice.
    let inventory = Inventory.read(from: LiveSystem(), includingDump: all)
    let report = ListReport(inventory)
    if json, let problem = inventory.dumpProblem {
        FileHandle.standardError.write(Data("stowaway: the full list couldn't be read: \(problem)\n".utf8))
    }
    do {
        print(json ? try report.json() : report.text(), terminator: "")
    } catch {
        fail("\(error)", status: 1)
    }
default:
    fail("unknown command '\(command)'\n\n\(usage)", status: 64)
}
