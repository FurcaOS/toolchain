/// The identity of a syntax tree node. Semantic analysis keeps what it
/// learns about a node (its declaration, type, constant value) in side
/// tables keyed by `NodeID`; the tree itself never changes.
public struct NodeID: Hashable, Sendable, Comparable, CustomStringConvertible {
    public let rawValue: UInt32

    public init(_ rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    public var description: String { "#\(rawValue)" }
}

/// Hands out the `NodeID`s of one parse, in order.
public struct NodeIDGenerator: Sendable {
    private var next: UInt32

    /// `base` is the first ID. Modules that are analyzed together, such as
    /// a module and the interfaces it imports, use different bases, so
    /// that the side tables of semantic analysis can hold all of them.
    public init(base: UInt32 = 0) {
        next = base
    }

    public mutating func make() -> NodeID {
        defer { next += 1 }
        return NodeID(next)
    }
}

/// Start and end of a node in code points from the start of the source
/// (uFork IR `debug` nodes, object format §3.4); `end` is exclusive.
public struct SourceRange: Hashable, Sendable, CustomStringConvertible {
    public let start: Int
    public let end: Int

    public init(_ start: Int, _ end: Int) {
        precondition(start <= end, "range \(start)..<\(end) is reversed")
        self.start = start
        self.end = end
    }

    public init(_ range: Range<Int>) {
        self.init(range.lowerBound, range.upperBound)
    }

    public var range: Range<Int> { start..<end }

    /// The range from the start of `self` to the end of `other`.
    public func through(_ other: SourceRange) -> SourceRange {
        SourceRange(min(start, other.start), max(end, other.end))
    }

    public var description: String { "\(start)..<\(end)" }
}

/// An identifier as written: the name (for a quoted identifier, the text
/// between the backticks) and where it stands.
public struct Ident: Hashable, Sendable, CustomStringConvertible {
    public let name: String
    public let range: SourceRange

    public init(_ name: String, _ range: SourceRange) {
        self.name = name
        self.range = range
    }

    public var description: String { name }
}

/// A literal (grammar §3.5), in expressions and patterns. Integers carry
/// their magnitude; `negative` is set only in patterns such as `-1`, where
/// the grammar writes the sign into the literal.
public enum Literal: Hashable, Sendable {
    case integer(UInt64, negative: Bool)
    case character(Unicode.Scalar)
    case string([Unicode.Scalar])
    case symbol(String)
    case bool(Bool)
    case `nil`
    case undef
}
