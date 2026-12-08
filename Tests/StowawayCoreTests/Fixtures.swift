import Foundation
import Testing

/// Test data files in `Fixtures/`. See `Fixtures/README.md` for what each
/// one contains and why the contents are made up.
enum Fixtures {
    /// The contents of a fixture file, e.g. `text("dumpbtm-27.2.txt")`.
    static func text(_ name: String) throws -> String {
        let url = try #require(
            Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"),
            "missing fixture \(name)"
        )
        return try String(contentsOf: url, encoding: .utf8)
    }
}
