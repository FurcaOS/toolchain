/// A Furca source file, decoded once from UTF-8 into Unicode scalars.
///
/// Positions in the compiler are offsets into `scalars`, so a position is
/// the code-point offset that uFork IR and the object format record
/// (grammar §3.1, object format §3.4). Decoding never fails: every
/// ill-formed byte sequence becomes one U+FFFD and an entry in `issues`,
/// so that diagnostics can still show lines and columns.
public struct SourceFile: Sendable {
    /// The name of the file, as diagnostics show it.
    public let name: String

    /// The text as code points.
    public let scalars: [Unicode.Scalar]

    /// The line breaks of the text.
    public let lines: LineTable

    /// Ill-formed UTF-8 and characters outside `SourceChar`, in text order.
    public let issues: [SourceIssue]

    public init(name: String, bytes: some Collection<UInt8>) {
        self.name = name
        var scalars: [Unicode.Scalar] = []
        scalars.reserveCapacity(bytes.count)
        var issues: [SourceIssue] = []

        var parser = Unicode.UTF8.ForwardParser()
        var input = bytes.makeIterator()
        var byteOffset = 0
        // An ill-formed run continues while the parser reports errors.
        var invalidRun: (byteOffset: Int, offset: Int)? = nil

        func endInvalidRun(at end: Int) {
            guard let run = invalidRun else { return }
            issues.append(.invalidUTF8(
                byteOffset: run.byteOffset, byteCount: end - run.byteOffset,
                offset: run.offset))
            invalidRun = nil
        }

        decoding: while true {
            switch parser.parseScalar(from: &input) {
            case .valid(let encoded):
                endInvalidRun(at: byteOffset)
                let scalar = Unicode.UTF8.decode(encoded)
                if let reason = ForbiddenCharacter(scalar) {
                    issues.append(.forbiddenCharacter(scalar, reason, offset: scalars.count))
                }
                scalars.append(scalar)
                byteOffset += encoded.count
            case .error(let length):
                if invalidRun == nil {
                    invalidRun = (byteOffset, scalars.count)
                    scalars.append("\u{FFFD}")
                }
                byteOffset += length
            case .emptyInput:
                endInvalidRun(at: byteOffset)
                break decoding
            }
        }

        self.scalars = scalars
        self.lines = LineTable(scalars)
        self.issues = issues
    }

    /// A file from Swift text, for tests and the language server.
    public init(name: String, text: String) {
        self.init(name: name, bytes: Array(text.utf8))
    }

    /// The text of a range of code-point offsets.
    public func text(_ range: Range<Int>) -> String {
        var text = ""
        text.unicodeScalars.append(contentsOf: scalars[range])
        return text
    }

    /// The text of a line (1-based), without its line break.
    public func lineText(_ line: Int) -> String {
        text(lines.range(ofLine: line))
    }

    /// The line and column of a code-point offset.
    public func location(of offset: Int) -> SourceLocation {
        lines.location(of: offset)
    }
}

/// A problem with the source text itself, found before lexing.
public enum SourceIssue: Hashable, Sendable {
    /// Bytes that are not well-formed UTF-8, from `byteOffset` on. They
    /// stand at `offset` as one U+FFFD.
    case invalidUTF8(byteOffset: Int, byteCount: Int, offset: Int)

    /// A code point that `SourceChar` excludes (grammar §3.1).
    case forbiddenCharacter(Unicode.Scalar, ForbiddenCharacter, offset: Int)

    /// The code-point offset of the issue.
    public var offset: Int {
        switch self {
        case .invalidUTF8(_, _, let offset), .forbiddenCharacter(_, _, let offset):
            offset
        }
    }

    public var message: String {
        switch self {
        case .invalidUTF8(let byteOffset, let byteCount, _):
            byteCount == 1
                ? "invalid UTF-8 at byte offset \(byteOffset)"
                : "invalid UTF-8 at byte offset \(byteOffset) (\(byteCount) bytes)"
        case .forbiddenCharacter(let scalar, let reason, _):
            "\(reason.description) \(scalar.codePointNotation) is not allowed in Furca source"
        }
    }
}

/// Why a code point is not a `SourceChar` (grammar §3.1).
public enum ForbiddenCharacter: Hashable, Sendable, CustomStringConvertible {
    /// C0 and C1 controls other than tab, line feed and carriage return,
    /// and DEL.
    case control
    /// The bidirectional formatting characters of `BidiControl`, which
    /// allow "Trojan Source" attacks.
    case bidirectional
    /// U+FFFE and U+FFFF.
    case noncharacter

    /// The reason that `scalar` is forbidden, or `nil` for a `SourceChar`.
    public init?(_ scalar: Unicode.Scalar) {
        switch scalar.value {
        case 0x09, 0x0A, 0x0D, 0x20...0x7E:
            return nil
        case 0x00...0x1F, 0x7F...0x9F:
            self = .control
        case 0x061C, 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069:
            self = .bidirectional
        case 0xFFFE, 0xFFFF:
            self = .noncharacter
        default:
            return nil
        }
    }

    public var description: String {
        switch self {
        case .control: "control character"
        case .bidirectional: "bidirectional formatting character"
        case .noncharacter: "noncharacter"
        }
    }
}

extension Unicode.Scalar {
    /// The notation `U+202E`, with at least four hex digits.
    public var codePointNotation: String {
        let hex = String(value, radix: 16, uppercase: true)
        return "U+" + String(repeating: "0", count: max(0, 4 - hex.count)) + hex
    }
}
