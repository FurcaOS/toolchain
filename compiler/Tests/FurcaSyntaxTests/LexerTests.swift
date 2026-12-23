@testable import FurcaSyntax
import FurcaTestSupport
import Testing

/// Tokenizes `text`; returns the tokens without `.endOfFile` and the
/// rendered diagnostics.
func lex(_ text: String) -> (tokens: [Token], names: [String], errors: [String]) {
    let file = SourceFile(name: "t.furca", text: text)
    var diagnostics = DiagnosticEngine()
    diagnostics.report(issuesOf: file)
    let lexer = Lexer(file: file)
    let tokens = Array(Lexer.tokenize(file, diagnostics: &diagnostics).dropLast())
    if diagnostics.hasErrors { ErrorCases.record(text, origin: "lex") }
    return (tokens, tokens.map(lexer.name), diagnostics.diagnostics.map(\.message))
}

@Suite("Lexer: names and punctuation")
struct LexerTests {
    @Test func endOfFile() {
        let file = SourceFile(name: "t.furca", text: "  \n")
        var diagnostics = DiagnosticEngine()
        let tokens = Lexer.tokenize(file, diagnostics: &diagnostics)
        #expect(tokens == [Token(.endOfFile, 3..<3, followsLineBreak: true)])
    }

    // MARK: Identifiers and keywords

    @Test func identifierClasses() {
        let (tokens, names, errors) = lex("foo Bar _x _ x1_Y E_OK")
        #expect(tokens.map(\.kind) == [.lowerId, .upperId, .lowerId, .punct(.underscore), .lowerId, .upperId])
        #expect(names == ["foo", "Bar", "_x", "_", "x1_Y", "E_OK"])
        #expect(errors.isEmpty)
    }

    @Test("Every keyword is a keyword", arguments: Keyword.allCases)
    func keywords(_ keyword: Keyword) {
        #expect(lex(keyword.rawValue).tokens.map(\.kind) == [.keyword(keyword)])
    }

    @Test func keywordPrefixIsAnIdentifier() {
        #expect(lex("iffy selfish sender").tokens.map(\.kind) == [.lowerId, .lowerId, .lowerId])
        // Keywords are lower case; `Self` and `If` are UpperIds.
        #expect(lex("Self If").tokens.map(\.kind) == [.upperId, .upperId])
    }

    @Test func quotedIdentifiers() {
        let (tokens, names, errors) = lex("lib.`test` `take-2nd` `a b`")
        #expect(tokens.map(\.kind) == [.lowerId, .punct(.dot), .quotedId, .quotedId, .quotedId])
        #expect(names.suffix(3) == ["test", "take-2nd", "a b"])
        #expect(errors.isEmpty)
    }

    @Test func badQuotedIdentifiers() {
        #expect(lex("``").errors == ["empty quoted identifier"])
        #expect(lex("`abc\nx").errors.first?.hasPrefix("unterminated quoted identifier") == true)
        #expect(lex("`aé`").errors.first?.hasPrefix("unterminated quoted identifier") == true)
    }

    @Test func namesAreASCIIOnly() {
        let (tokens, _, errors) = lex("café")
        #expect(tokens.map(\.kind) == [.lowerId, .invalid])
        #expect(errors == ["unexpected character U+00E9; names are ASCII-only"])
    }

    // MARK: Operators and punctuators

    @Test func longestMatchForShiftAssign() {
        #expect(lex(">>>=").tokens.map(\.kind) == [.op(.shiftRightUnsignedAssign)])
        #expect(lex(">>>= >>> >>= >> >= >").tokens.map(\.kind) == [
            .op(.shiftRightUnsignedAssign), .op(.shiftRightUnsigned), .op(.shiftRightAssign),
            .op(.shiftRight), .op(.greaterEqual), .op(.greater),
        ])
        // Without spaces, longest match takes ">>>=" first, then ">".
        #expect(lex(">>>=>").tokens.map(\.kind) == [.op(.shiftRightUnsignedAssign), .op(.greater)])
    }

    @Test("Every operator lexes as itself", arguments: Operator.allCases)
    func operators(_ op: Operator) {
        #expect(lex(op.rawValue).tokens.map(\.kind) == [.op(op)])
    }

    @Test("Every punctuator lexes as itself", arguments: Punctuator.allCases)
    func punctuators(_ punct: Punctuator) {
        #expect(lex(punct.rawValue).tokens.map(\.kind) == [.punct(punct)])
    }

    @Test func dotsAndArrows() {
        #expect(lex("..... -> => |> ->>").tokens.map(\.kind) == [
            .punct(.ellipsis), .punct(.dot), .punct(.dot),
            .punct(.arrow), .punct(.fatArrow), .op(.pipe), .punct(.arrow), .op(.greater),
        ])
    }

    @Test func unexpectedCharacter() {
        let (tokens, _, errors) = lex("a @ b")
        #expect(tokens.map(\.kind) == [.lowerId, .invalid, .lowerId])
        #expect(errors == ["unexpected character '@'"])
    }

    @Test func forbiddenCharacterIsReportedOnce() {
        let (tokens, _, errors) = lex("a \u{202E} b")
        #expect(tokens.map(\.kind) == [.lowerId, .invalid, .lowerId])
        #expect(errors.count == 1)
    }

    // MARK: Comments and line breaks

    @Test func nestedBlockComment() {
        let (tokens, names, errors) = lex("/* a /* b */ c */ x")
        #expect(tokens.map(\.kind) == [.lowerId])
        #expect(names == ["x"])
        #expect(tokens[0].range == 18..<19)
        #expect(errors.isEmpty)
    }

    @Test func unterminatedBlockComment() {
        let (tokens, _, errors) = lex("x /* a /* b */")
        #expect(tokens.map(\.kind) == [.lowerId])
        #expect(errors == ["unterminated block comment"])
    }

    @Test func lineComment() {
        let (tokens, names, _) = lex("a // b /* c\nd")
        #expect(names == ["a", "d"])
        #expect(tokens.map(\.followsLineBreak) == [false, true])
    }

    @Test func commentStartWinsOverSlashAssign() {
        #expect(lex("a /= b").tokens.map(\.kind) == [.lowerId, .op(.slashAssign), .lowerId])
        #expect(lex("a //= b").tokens.map(\.kind) == [.lowerId])
        #expect(lex("a */ b").tokens.map(\.kind) == [.lowerId, .op(.star), .op(.slash), .lowerId])
    }

    @Test func followsLineBreak() {
        // LF, CR LF, CR, and a block comment that spans a line break.
        let (tokens, _, _) = lex("a b\nc\r\nd\re /*\n*/ f /* */ g")
        #expect(tokens.map(\.followsLineBreak) == [false, false, true, true, true, true, false])
    }

    @Test func tokenRangesCountCodePoints() {
        // "é" in a comment is one code point.
        let (tokens, _, _) = lex("/*é*/ x")
        #expect(tokens[0].range == 6..<7)
    }
}
