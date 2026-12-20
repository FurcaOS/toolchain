/// A line and column, both 1-based. The column counts code points, so a
/// line `"é" x` has `x` in column 5.
public struct SourceLocation: Hashable, Sendable, Comparable, CustomStringConvertible {
    public let line: Int
    public let column: Int

    public init(line: Int, column: Int) {
        self.line = line
        self.column = column
    }

    public static func < (a: Self, b: Self) -> Bool {
        (a.line, a.column) < (b.line, b.column)
    }

    public var description: String { "\(line):\(column)" }
}

/// Maps code-point offsets to lines and columns.
///
/// Line breaks are CR LF, LF and CR (grammar §3.2). A line ends before its
/// break, and an offset inside a break belongs to the line that the break
/// ends.
public struct LineTable: Sendable, Equatable {
    /// The offset of the first code point of each line; `starts[0] == 0`.
    private let starts: [Int]
    /// The offset after the last code point of each line, before its break.
    private let ends: [Int]

    public init(_ scalars: [Unicode.Scalar]) {
        var starts = [0]
        var ends: [Int] = []
        var i = 0
        while i < scalars.count {
            switch scalars[i] {
            case "\r":
                ends.append(i)
                i += (i + 1 < scalars.count && scalars[i + 1] == "\n") ? 2 : 1
                starts.append(i)
            case "\n":
                ends.append(i)
                i += 1
                starts.append(i)
            default:
                i += 1
            }
        }
        ends.append(scalars.count)
        self.starts = starts
        self.ends = ends
    }

    /// The number of lines. A text that ends with a line break has an
    /// empty last line, as editors show it.
    public var count: Int { starts.count }

    /// The code-point offsets of a line (1-based), without its break.
    public func range(ofLine line: Int) -> Range<Int> {
        precondition(1 <= line && line <= count, "line \(line) out of 1...\(count)")
        return starts[line - 1]..<ends[line - 1]
    }

    /// The line and column of an offset, which may be the end of the text.
    public func location(of offset: Int) -> SourceLocation {
        precondition(0 <= offset && offset <= ends[count - 1], "offset \(offset) out of range")
        // The last line whose start is at or before the offset.
        var low = 0
        var high = starts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if starts[mid] <= offset { low = mid } else { high = mid - 1 }
        }
        return SourceLocation(line: low + 1, column: offset - starts[low] + 1)
    }
}
