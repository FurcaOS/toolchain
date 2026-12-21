/// An error of the linker: a message, without the tool's prefix.
public struct LinkError: Error, Equatable, Sendable, CustomStringConvertible {
    public var message: String
    /// Whether the request asks for something stage 0 does not do (exit
    /// status 2) rather than for a link that fails (exit status 1).
    public var unsupported: Bool

    public init(_ message: String, unsupported: Bool = false) {
        self.message = message
        self.unsupported = unsupported
    }

    public var description: String { message }
}

/// The errors of one link, reported together.
public struct LinkErrors: Error, Equatable, Sendable, CustomStringConvertible {
    public var errors: [LinkError]

    public init(_ errors: [LinkError]) {
        self.errors = errors
    }

    public var unsupported: Bool { errors.contains(where: \.unsupported) }
    public var description: String { errors.map(\.message).joined(separator: "\n") }
}
