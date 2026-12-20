@testable import FurcaSyntax
import FurcaTestSupport
import Testing

@Suite("Lexer: literals")
struct LiteralTests {
    // MARK: Integers

    @Test("Integer values", arguments: [
        ("0", 0), ("7", 7), ("1_000_000", 1_000_000), ("16#F0a1", 61601),
        ("2#1010_0101", 0xA5), ("36#Zz", 35 * 36 + 35), ("2#0000_1111", 15),
        ("18446744073709551615", UInt64.max),
    ] as [(String, UInt64)])
    func integers(text: String, value: UInt64) {
        let (tokens, _, errors) = lex(text)
        #expect(tokens.map(\.kind) == [.integer(value)])
        #expect(errors.isEmpty)
    }

    @Test func digitOutOfRange() {
        #expect(lex("2#102").errors == ["the digit '2' is not valid in radix 2"])
        #expect(lex("12ab").errors == ["the digit 'a' is not valid in a decimal literal"])
    }

    @Test("Bad integer literals", arguments: [
        ("007", "leading zeros are not allowed in an integer literal"),
        ("0_1", "leading zeros are not allowed in an integer literal"),
        ("1__0", "'_' must stand between two digits"),
        ("10_", "'_' must stand between two digits"),
        ("16#_F", "'_' must stand between two digits"),
        ("1#0", "radix 1 is not valid; a radix is from 2 to 36 without leading zeros"),
        ("37#0", "radix 37 is not valid; a radix is from 2 to 36 without leading zeros"),
        ("08#7", "radix 08 is not valid; a radix is from 2 to 36 without leading zeros"),
        ("16#", "expected digits after '16#'"),
        ("18446744073709551616", "integer literal is too large"),
    ])
    func badIntegers(text: String, error: String) {
        let (tokens, _, errors) = lex(text)
        #expect(tokens.map(\.kind) == [.invalid])
        #expect(errors == [error])
    }

    @Test func minusIsAnOperator() {
        #expect(lex("-17").tokens.map(\.kind) == [.op(.minus), .integer(17)])
    }

    // MARK: Characters and strings

    @Test("Character values", arguments: [
        ("'A'", "A"), ("'é'", "é"), ("'😀'", "😀"), ("'\\n'", "\n"), ("'\\''", "'"),
        ("'\"'", "\""), ("'\\\\'", "\\"), ("'\\0'", "\0"), ("'\\b'", "\u{8}"),
        ("'\\u{41}'", "A"), ("'\\u{1F600}'", "😀"), ("'\\u{10FFFF}'", "\u{10FFFF}"),
    ] as [(String, Unicode.Scalar)])
    func characters(text: String, value: Unicode.Scalar) {
        let (tokens, _, errors) = lex(text)
        #expect(tokens.map(\.kind) == [.character(value)])
        #expect(errors.isEmpty)
    }

    @Test func strings() {
        #expect(lex("\"hi\"").tokens.map(\.kind) == [.string(["h", "i"])])
        #expect(lex("\"\"").tokens.map(\.kind) == [.string([])])
        #expect(lex("\"a\\tb\\\"c\\u{e9}\"").tokens.map(\.kind)
            == [.string(["a", "\t", "b", "\"", "c", "é"])])
        // An escaped bidirectional character is allowed; a raw one is not.
        #expect(lex("\"\\u{202E}\"").errors.isEmpty)
    }

    @Test("Bad character and string literals", arguments: [
        ("''", "empty character literal"),
        ("'ab'", "a character literal holds one code point; use a string literal for more"),
        // e + combining acute: two code points.
        ("'e\u{301}'", "a character literal holds one code point; use a string literal for more"),
        ("\"a\nb\"", "unterminated string literal; it must end on the same line, and \\n writes a line break"),
        ("'a", "unterminated character literal; it must end on the same line, and \\n writes a line break"),
        ("\"\\q\"", "unknown escape sequence '\\q'; the escapes are \\b \\t \\n \\r \\0 \\\" \\' \\\\ and \\u{…}"),
        ("\"\\u41\"", "expected '{' after \\u"),
        ("\"\\u{}\"", "\\u{…} takes 1 to 6 hexadecimal digits"),
        ("\"\\u{1234567}\"", "\\u{…} takes 1 to 6 hexadecimal digits"),
        ("\"\\u{D800}\"", "U+D800 is not a Unicode scalar value"),
        ("\"\\u{110000}\"", "U+110000 is not a Unicode scalar value"),
        ("\"\\u{12x}\"", "expected hexadecimal digits and '}' in \\u{…}"),
    ])
    func badQuoted(text: String, error: String) {
        let (tokens, _, errors) = lex(text)
        #expect(tokens.first?.kind == .invalid)
        #expect(errors.first == error)
    }

    @Test func oneBadEscapeGivesOneError() {
        let (tokens, _, errors) = lex("\"\\q\\z\" x")
        #expect(tokens.map(\.kind) == [.invalid, .lowerId])
        #expect(errors.count == 2)
        // The literal ends at its closing quote, so `x` is a token again.
        let (tokens2, _, errors2) = lex("\"\\q\" x")
        #expect(tokens2.map(\.kind) == [.invalid, .lowerId])
        #expect(errors2.count == 1)
    }

    @Test func unterminatedStringStopsAtLineEnd() {
        let (tokens, _, _) = lex("\"abc\nx")
        #expect(tokens.map(\.kind) == [.invalid, .lowerId])
        #expect(tokens[1].followsLineBreak)
    }

    // MARK: Symbols

    @Test func symbols() {
        let (tokens, names, errors) = lex("#audit #limit_exceeded #Red #_x #tx")
        #expect(tokens.map(\.kind) == Array(repeating: .symbol, count: 5))
        #expect(names == ["audit", "limit_exceeded", "Red", "_x", "tx"])
        #expect(errors.isEmpty)
    }

    @Test("Assembly spellings suggest Furca's", arguments: [
        ("#t", "'#t' is not a symbol; write 'true'"),
        ("#f", "'#f' is not a symbol; write 'false'"),
        ("#nil", "'#nil' is not a symbol; write 'nil'"),
        ("#?", "'#?' is not Furca; write 'undef'"),
        ("#true", "'#true' is not a symbol; write 'true'"),
        ("#undef", "'#undef' is not a symbol; write 'undef'"),
        ("#if", "'#if' is not a symbol: 'if' is a keyword"),
        ("#_", "'#_' is not a symbol: '_' is the wildcard"),
        ("#", "expected a name after '#'"),
        ("#1a", "expected a name after '#'"),
    ])
    func badSymbols(text: String, error: String) {
        let (tokens, _, errors) = lex(text)
        #expect(tokens.map(\.kind) == [.invalid])
        #expect(errors == [error])
    }

    @Test func selectorTagReference() {
        // `$Cell.read` from grammar §8.2 is punctuation and names.
        #expect(lex("$Cell.read").tokens.map(\.kind) == [.punct(.dollar), .upperId, .punct(.dot), .lowerId])
    }

    // MARK: Fixtures

    @Test("Fixtures lex without errors", arguments: Fixtures.all)
    func fixtures(_ fixture: Fixture) throws {
        let (tokens, _, errors) = lex(try fixture.text())
        #expect(errors.isEmpty)
        #expect(!tokens.contains { $0.kind == .invalid })
    }
}
