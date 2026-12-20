/// Renders a diagnostic as
///
///     hello.furca:3:9: error: undeclared name 'cout'
///         send cout to debug
///              ^~~~
///
/// Lines and columns count from 1, and columns count code points. The
/// marker line copies tabs and gives wide characters two cells and
/// combining marks none, so that the marker sits under the range in a
/// terminal.
public enum DiagnosticRenderer {
    public static func render(_ diagnostic: Diagnostic, in file: SourceFile) -> String {
        precondition(diagnostic.fileName == file.name, "diagnostic of another file")
        let start = file.location(of: diagnostic.range.lowerBound)
        let header = "\(file.name):\(start.line):\(start.column): "
            + "\(diagnostic.severity.rawValue): \(diagnostic.message)\n"

        let line = file.lines.range(ofLine: start.line)
        let lowerBound = min(diagnostic.range.lowerBound, line.upperBound)
        let upperBound = min(diagnostic.range.upperBound, line.upperBound)

        // The source line, then padding up to the start of the range and
        // `^~~~` over its cells on this line; at least one `^`.
        var source = ""
        var padding = ""
        var markedCells = 0
        for offset in line {
            let scalar = file.scalars[offset]
            source += display(scalar)
            if offset < lowerBound {
                padding += scalar == "\t" ? "\t" : String(repeating: " ", count: cells(scalar))
            } else if offset < upperBound {
                markedCells += cells(scalar)
            }
        }
        let marker = padding + "^" + String(repeating: "~", count: max(0, markedCells - 1))
        return header + source + "\n" + marker + "\n"
    }

    /// How a code point of the source line is shown: forbidden characters
    /// (grammar §3.1) as `<U+202E>`, so that a diagnostic never passes a
    /// bidirectional or control character to the terminal.
    static func display(_ scalar: Unicode.Scalar) -> String {
        if scalar != "\t", ForbiddenCharacter(scalar) != nil {
            return "<\(scalar.codePointNotation)>"
        }
        return String(scalar)
    }

    /// The terminal cells of a code point: 0 for combining marks, 2 for
    /// wide characters, otherwise 1. An approximation of UAX #11 that
    /// covers emoji and the common East Asian blocks.
    static func cells(_ scalar: Unicode.Scalar) -> Int {
        if scalar != "\t", ForbiddenCharacter(scalar) != nil {
            return display(scalar).unicodeScalars.count
        }
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .enclosingMark:
            return 0
        default:
            break
        }
        if scalar.properties.isEmojiPresentation { return 2 }
        switch scalar.value {
        case 0x1100...0x115F, 0x2E80...0x303E, 0x3041...0x33FF, 0x3400...0x4DBF,
             0x4E00...0x9FFF, 0xA000...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF,
             0xFE30...0xFE4F, 0xFF00...0xFF60, 0xFFE0...0xFFE6, 0x20000...0x3FFFD:
            return 2
        default:
            return 1
        }
    }
}
