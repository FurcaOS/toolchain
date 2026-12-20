/// A message about a range of a source file.
public struct Diagnostic: Hashable, Sendable {
    public enum Severity: String, Hashable, Sendable {
        case error, warning, note
    }

    public let severity: Severity
    public let message: String
    /// The `name` of the `SourceFile`.
    public let fileName: String
    /// Code-point offsets into the file; an empty range marks a position.
    public let range: Range<Int>

    public init(_ severity: Severity, _ message: String, fileName: String, range: Range<Int>) {
        self.severity = severity
        self.message = message
        self.fileName = fileName
        self.range = range
    }
}

/// Collects the diagnostics of a compilation, in the order of reporting.
public struct DiagnosticEngine: Sendable {
    public private(set) var diagnostics: [Diagnostic] = []

    public init() {}

    /// Whether an error was reported; a compilation with errors writes no
    /// output files.
    public var hasErrors: Bool {
        diagnostics.contains { $0.severity == .error }
    }

    public var errorCount: Int {
        diagnostics.count { $0.severity == .error }
    }

    public mutating func report(_ diagnostic: Diagnostic) {
        diagnostics.append(diagnostic)
    }

    public mutating func error(_ message: String, in file: SourceFile, at range: Range<Int>) {
        report(Diagnostic(.error, message, fileName: file.name, range: range))
    }

    public mutating func warning(_ message: String, in file: SourceFile, at range: Range<Int>) {
        report(Diagnostic(.warning, message, fileName: file.name, range: range))
    }

    public mutating func note(_ message: String, in file: SourceFile, at range: Range<Int>) {
        report(Diagnostic(.note, message, fileName: file.name, range: range))
    }

    /// Reports the issues of the source text (grammar §3.1) as errors.
    public mutating func report(issuesOf file: SourceFile) {
        for issue in file.issues {
            error(issue.message, in: file, at: issue.offset..<(issue.offset + 1))
        }
    }

    /// All diagnostics rendered in order. A diagnostic for a file that is
    /// not in `files` gets its header line only.
    public func rendered(files: some Sequence<SourceFile>) -> String {
        var byName: [String: SourceFile] = [:]
        for file in files { byName[file.name] = file }
        return diagnostics.map { diagnostic in
            if let file = byName[diagnostic.fileName] {
                DiagnosticRenderer.render(diagnostic, in: file)
            } else {
                "\(diagnostic.fileName): \(diagnostic.severity.rawValue): \(diagnostic.message)\n"
            }
        }.joined()
    }
}
