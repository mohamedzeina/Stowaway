import Foundation
import StowawayCore

let usage = """
    stowaway \(Stowaway.version): see what runs in the background on your Mac

    Usage:
      stowaway help             Show this help
    """

var arguments = Array(CommandLine.arguments.dropFirst())
let command = arguments.isEmpty ? "help" : arguments.removeFirst()

switch command {
case "help", "-h", "--help":
    print(usage)
case "version", "--version":
    print(Stowaway.version)
default:
    FileHandle.standardError.write(Data("stowaway: unknown command '\(command)'\n\n\(usage)\n".utf8))
    exit(64)
}
