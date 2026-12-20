/// The literals of grammar §3.5.
extension Lexer {
    // MARK: Integers

    /// `DecimalLiteral` or `RadixLiteral`. The whole run of letters, digits
    /// and `_` is one token, so `12ab` is one bad literal, not `12` `ab`.
    mutating func lexInteger(diagnostics: inout DiagnosticEngine) -> TokenKind {
        let start = position
        advanceWhile(isIdentChar)
        if peek() == "#", text[start..<position].allSatisfy(isDecimalDigit) {
            return lexRadixInteger(prefix: start..<position, diagnostics: &diagnostics)
        }
        let digits = start..<position
        if text[start] == "0" && digits.count > 1 {
            diagnostics.error("leading zeros are not allowed in an integer literal",
                              in: file, at: digits)
            return .invalid
        }
        return integerValue(digits, radix: 10, diagnostics: &diagnostics)
    }

    /// `radix#digits` with a radix from 2 to 36, as in uFork assembly.
    private mutating func lexRadixInteger(
        prefix: Range<Int>, diagnostics: inout DiagnosticEngine
    ) -> TokenKind {
        position += 1  // '#'
        let digitsStart = position
        advanceWhile(isIdentChar)
        let radixText = file.text(prefix)
        guard radixText.first != "0", let radix = Int(radixText), (2...36).contains(radix) else {
            diagnostics.error("radix \(radixText) is not valid; a radix is from 2 to 36 without leading zeros",
                              in: file, at: prefix)
            return .invalid
        }
        guard position > digitsStart else {
            diagnostics.error("expected digits after '\(radixText)#'",
                              in: file, at: prefix.lowerBound..<position)
            return .invalid
        }
        return integerValue(digitsStart..<position, radix: radix, diagnostics: &diagnostics)
    }

    /// The value of digits with single `_` between them.
    private func integerValue(
        _ digits: Range<Int>, radix: Int, diagnostics: inout DiagnosticEngine
    ) -> TokenKind {
        var value: UInt64 = 0
        var overflow = false
        var previous: Unicode.Scalar? = nil
        for offset in digits {
            let c = text[offset]
            defer { previous = c }
            if c == "_" {
                if previous == nil || previous == "_" || offset == digits.upperBound - 1 {
                    diagnostics.error("'_' must stand between two digits", in: file, at: offset..<(offset + 1))
                    return .invalid
                }
                continue
            }
            guard let digit = digitValue(c), digit < radix else {
                let what = radix == 10 ? "a decimal literal" : "radix \(radix)"
                diagnostics.error("the digit '\(c)' is not valid in \(what)", in: file, at: offset..<(offset + 1))
                return .invalid
            }
            let (shifted, o1) = value.multipliedReportingOverflow(by: UInt64(radix))
            let (sum, o2) = shifted.addingReportingOverflow(UInt64(digit))
            overflow = overflow || o1 || o2
            value = sum
        }
        if overflow {
            diagnostics.error("integer literal is too large", in: file, at: digits)
            return .invalid
        }
        return .integer(value)
    }

    private func isDecimalDigit(_ c: Unicode.Scalar) -> Bool {
        ("0"..."9").contains(c)
    }

    /// 0–9, then a–z and A–Z as 10–35.
    private func digitValue(_ c: Unicode.Scalar) -> Int? {
        switch c {
        case "0"..."9": Int(c.value - 0x30)
        case "a"..."z": Int(c.value - 0x61 + 10)
        case "A"..."Z": Int(c.value - 0x41 + 10)
        default: nil
        }
    }

    // MARK: Characters and strings

    /// `'c'`: exactly one code point or escape.
    mutating func lexCharacter(diagnostics: inout DiagnosticEngine) -> TokenKind {
        let start = position
        guard let content = lexQuoted(by: "'", what: "character literal", diagnostics: &diagnostics) else {
            return .invalid
        }
        guard content.count == 1 else {
            diagnostics.error(
                content.isEmpty
                    ? "empty character literal"
                    : "a character literal holds one code point; use a string literal for more",
                in: file, at: start..<position)
            return .invalid
        }
        return .character(content[0])
    }

    /// `"text"` on one line.
    mutating func lexString(diagnostics: inout DiagnosticEngine) -> TokenKind {
        guard let content = lexQuoted(by: "\"", what: "string literal", diagnostics: &diagnostics) else {
            return .invalid
        }
        return .string(content)
    }

    /// The code points between `quote`s, escapes resolved, or `nil` after
    /// an error. On an error, scanning goes on to the closing quote or the
    /// end of the line, so that one bad escape gives one error.
    private mutating func lexQuoted(
        by quote: Unicode.Scalar, what: String, diagnostics: inout DiagnosticEngine
    ) -> [Unicode.Scalar]? {
        let start = position
        position += 1
        var content: [Unicode.Scalar] = []
        var valid = true
        while true {
            guard let c = peek(), c != "\n", c != "\r" else {
                diagnostics.error(
                    "unterminated \(what); it must end on the same line, and \\n writes a line break",
                    in: file, at: start..<(start + 1))
                return nil
            }
            if c == quote {
                position += 1
                return valid ? content : nil
            }
            if c == "\\" {
                if let scalar = lexEscape(diagnostics: &diagnostics) {
                    content.append(scalar)
                } else {
                    valid = false
                }
            } else {
                content.append(c)
                position += 1
            }
        }
    }

    /// `\b \t \n \r \0 \" \' \\` and `\u{1 to 6 hex digits}`.
    private mutating func lexEscape(diagnostics: inout DiagnosticEngine) -> Unicode.Scalar? {
        let start = position
        position += 1  // '\'
        guard let c = peek(), c != "\n", c != "\r" else {
            return nil  // the caller reports the unterminated literal
        }
        position += 1
        switch c {
        case "b": return "\u{8}"
        case "t": return "\t"
        case "n": return "\n"
        case "r": return "\r"
        case "0": return "\0"
        case "\"", "'", "\\": return c
        case "u": return lexUnicodeEscape(start: start, diagnostics: &diagnostics)
        default:
            let shown = (0x21...0x7E).contains(c.value) ? "\\\(c)" : "\\ followed by \(c.codePointNotation)"
            diagnostics.error(
                "unknown escape sequence '\(shown)'; the escapes are \\b \\t \\n \\r \\0 \\\" \\' \\\\ and \\u{…}",
                in: file, at: start..<position)
            return nil
        }
    }

    private mutating func lexUnicodeEscape(
        start: Int, diagnostics: inout DiagnosticEngine
    ) -> Unicode.Scalar? {
        guard peek() == "{" else {
            diagnostics.error("expected '{' after \\u", in: file, at: start..<position)
            return nil
        }
        position += 1
        let digitsStart = position
        advanceWhile { $0.properties.isASCIIHexDigit }
        let digits = file.text(digitsStart..<position)
        guard peek() == "}" else {
            diagnostics.error("expected hexadecimal digits and '}' in \\u{…}", in: file, at: start..<position)
            return nil
        }
        position += 1
        guard (1...6).contains(digits.count) else {
            diagnostics.error("\\u{…} takes 1 to 6 hexadecimal digits", in: file, at: start..<position)
            return nil
        }
        guard let scalar = UInt32(digits, radix: 16).flatMap(Unicode.Scalar.init) else {
            diagnostics.error("U+\(digits.uppercased()) is not a Unicode scalar value",
                              in: file, at: start..<position)
            return nil
        }
        return scalar
    }

    // MARK: Symbols

    /// `#name`, where the name is a `LowerId` or `UpperId` other than `t`
    /// and `f`. The assembly spellings `#t`, `#f`, `#nil` and `#?` are
    /// rejected with a hint to Furca's spelling.
    mutating func lexSymbol(diagnostics: inout DiagnosticEngine) -> TokenKind {
        let start = position
        position += 1
        if peek() == "?" {
            position += 1
            diagnostics.error("'#?' is not Furca; write 'undef'", in: file, at: start..<position)
            return .invalid
        }
        let nameStart = position
        advanceWhile(isIdentChar)
        let name = file.text(nameStart..<position)
        guard let first = name.unicodeScalars.first, !isDecimalDigit(first) else {
            diagnostics.error("expected a name after '#'", in: file, at: start..<position)
            return .invalid
        }
        let replacement: String? = switch name {
        case "t", "true": "true"
        case "f", "false": "false"
        case "nil": "nil"
        case "undef": "undef"
        default: nil
        }
        if let replacement {
            diagnostics.error("'#\(name)' is not a symbol; write '\(replacement)'",
                              in: file, at: start..<position)
            return .invalid
        }
        if name == "_" || Keyword(rawValue: name) != nil {
            diagnostics.error("'#\(name)' is not a symbol: '\(name)' is \(name == "_" ? "the wildcard" : "a keyword")",
                              in: file, at: start..<position)
            return .invalid
        }
        return .symbol
    }
}
