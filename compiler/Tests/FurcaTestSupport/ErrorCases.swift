import Foundation

/// Records the source texts of the tests that give errors, as the error
/// cases of the Furca compiler's agreement corpus (compile/tests/errors).
///
/// With `FURCA_RECORD_ERROR_CASES` set to a directory, every text that a
/// test helper sees fail is written there as `<target>/<origin>_<hash>.furca`:
/// the target is the one whose fixnums have the width the helper checked
/// with, and the hash is FNV-1a of the bytes, so the same text gives the
/// same file and a rerun adds only new cases. Without the variable nothing
/// happens. `FurcaCompileFixtureTests` writes what the Swift compiler
/// prints for each file.
public enum ErrorCases {
    static let directory = ProcessInfo.processInfo.environment["FURCA_RECORD_ERROR_CASES"]

    /// The target whose fixnums have `fixnumBits` bits (grammar §3.5).
    static func target(fixnumBits: Int) -> String? {
        switch fixnumBits {
        case 15: "fpga"
        case 31: "js"
        case 63: "os"
        default: nil
        }
    }

    public static func record(_ text: String, origin: String, fixnumBits: Int = 31) {
        record(bytes: Array(text.utf8), origin: origin, fixnumBits: fixnumBits)
    }

    public static func record(bytes: [UInt8], origin: String, fixnumBits: Int = 31) {
        guard let directory, let target = target(fixnumBits: fixnumBits) else { return }
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in bytes {
            hash ^= UInt64(b)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        let hex = String(hash, radix: 16)
        let name = origin + "_" + String(repeating: "0", count: 16 - hex.count) + hex + ".furca"
        let dir = (directory as NSString).appendingPathComponent(target)
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? Data(bytes).write(to: URL(fileURLWithPath: (dir as NSString).appendingPathComponent(name)))
    }
}
