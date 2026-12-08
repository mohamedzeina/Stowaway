import Foundation
import Security

/// Who signed a program or bundle (SW-21). Facts only: Stowaway doesn't
/// judge whether something is safe (scope).
public struct Signature: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// Part of macOS, or one of Apple's own apps.
        case apple
        /// From the Mac App Store.
        case appStore
        /// Signed with a Developer ID certificate and so checked by
        /// Gatekeeper: the usual case for apps from the web.
        case developerID
        /// Signed with some other certificate, such as a development one.
        case otherCertificate
        /// Signed without a certificate ("ad hoc"): no developer stands behind it.
        case adHoc
        case unsigned
        /// The file is there but only root can read it, so its signature
        /// can't be checked without admin rights (Docker's helpers).
        case unreadable
    }

    public var kind: Kind
    public var teamIdentifier: String?
    /// From the signing certificate: "Zoom Video Communications, Inc.".
    public var developerName: String?
    /// The signing certificate's whole name, e.g. "Developer ID Application:
    /// Zoom Video Communications, Inc. (BJ4HAAB9B3)", or "MiniMe Local
    /// Signing" for a certificate someone made themselves.
    public var certificateName: String?

    public init(kind: Kind, teamIdentifier: String? = nil, developerName: String? = nil, certificateName: String? = nil) {
        self.kind = kind
        self.teamIdentifier = teamIdentifier
        self.developerName = developerName
        self.certificateName = certificateName
    }

    /// "Developer ID Application: Zoom Video Communications, Inc. (BJ4HAAB9B3)"
    /// → "Zoom Video Communications, Inc.".
    static func developerName(fromCertificate summary: String) -> String? {
        guard let colon = summary.range(of: ": ") else { return nil }
        var name = String(summary[colon.upperBound...])
        if name.hasSuffix(")"), let open = name.range(of: " (", options: .backwards) {
            name = String(name[..<open.lowerBound])
        }
        return name.isEmpty ? nil : name
    }
}

extension BackgroundItem {
    /// The file whose signature tells who made the item: its program, or
    /// else its bundle (plug-ins, login items, apps that open at login).
    public var signedPath: String? {
        [executablePath, bundlePath].compactMap { $0 }.first { $0.hasPrefix("/") }
    }
}

extension Inventory {
    /// The same inventory with `signature` filled in for every item whose
    /// signed file can be read, using `signature` (`System.signature(atPath:)`).
    /// Files that are gone are skipped.
    public func readingSignatures(_ signature: (String) -> Signature?) -> Inventory {
        var inventory = self
        for g in inventory.groups.indices {
            for i in inventory.groups[g].items.indices {
                let item = inventory.groups[g].items[i]
                guard let path = item.signedPath, !item.missingFiles.contains(where: { path.hasPrefix($0.path) }) else { continue }
                inventory.groups[g].items[i].signature = signature(path)
            }
        }
        return inventory
    }
}

// MARK: - Reading signatures on the real Mac

extension LiveSystem {
    public func signature(atPath path: String) -> Signature? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        guard FileManager.default.isReadableFile(atPath: path) else { return Signature(kind: .unreadable) }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code else {
            return nil
        }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let info = information as? [String: Any] else {
            return nil
        }
        guard info[kSecCodeInfoIdentifier as String] != nil else { return Signature(kind: .unsigned) }

        let team = info[kSecCodeInfoTeamIdentifier as String] as? String
        let flags = (info[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        let certificates = info[kSecCodeInfoCertificates as String] as? [SecCertificate] ?? []
        let certificate = certificates.first.flatMap { SecCertificateCopySubjectSummary($0) as String? }
        let name = certificate.flatMap(Signature.developerName(fromCertificate:))

        if flags & SecCodeSignatureFlags.adhoc.rawValue != 0 || certificates.isEmpty {
            return Signature(kind: .adHoc)
        }
        let kind: Signature.Kind =
            if satisfies(code, "anchor apple") { .apple }
            else if satisfies(code, "anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.9] exists") { .appStore }
            else if satisfies(code, "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists") { .developerID }
            else { .otherCertificate }
        return Signature(kind: kind, teamIdentifier: team, developerName: kind == .apple ? "Apple" : name,
                         certificateName: certificate)
    }

    /// Whether the signature meets `requirement`, without hashing the whole
    /// bundle again (Xcode is gigabytes).
    private func satisfies(_ code: SecStaticCode, _ requirement: String) -> Bool {
        var compiled: SecRequirement?
        guard SecRequirementCreateWithString(requirement as CFString, [], &compiled) == errSecSuccess, let compiled else { return false }
        let flags = SecCSFlags(rawValue: kSecCSDoNotValidateResources | kSecCSDoNotValidateExecutable)
        return SecStaticCodeCheckValidity(code, flags, compiled) == errSecSuccess
    }
}
