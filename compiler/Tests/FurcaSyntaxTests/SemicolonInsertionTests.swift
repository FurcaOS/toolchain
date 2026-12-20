@testable import FurcaSyntax
import FurcaTestSupport
import Testing

/// The tokens of `text` after semicolon insertion, as their texts joined by
/// spaces; an inserted `;` shows as `⏎`.
func tokensWithSemicolons(_ text: String) -> String {
    let file = SourceFile(name: "t.furca", text: text)
    var diagnostics = DiagnosticEngine()
    let tokens = SemicolonInsertion.apply(Lexer.tokenize(file, diagnostics: &diagnostics))
    return tokens.dropLast().map { token in
        SemicolonInsertion.isInserted(token) ? "⏎" : file.text(token.range)
    }.joined(separator: " ")
}

@Suite("Semicolon insertion")
struct SemicolonInsertionTests {
    // MARK: The scenarios of the furca-parsing spec

    @Test func lineStartingWithBinaryOperator() {
        #expect(tokensWithSemicolons("let x = a\n    + b\n") == "let x = a + b ⏎")
    }

    @Test func lineStartingWithUnaryMinus() {
        #expect(tokensWithSemicolons("let x = a\n-b\n") == "let x = a ⏎ - b ⏎")
    }

    @Test func lineEndingWithClosingAngleBracket() {
        #expect(tokensWithSemicolons("assert x is List<Fixnum>\nf()\n")
            == "assert x is List < Fixnum > ⏎ f ( ) ⏎")
        #expect(tokensWithSemicolons("assert x is List<List<Fixnum>>\n")
            == "assert x is List < List < Fixnum >> ⏎")
    }

    // MARK: Layout of grammar §3.3

    @Test func elseOnItsOwnLine() {
        // `}` and `else` are continuing tokens: no `;` before a closing
        // brace, and `}` then `else` on the next line stay one statement.
        #expect(tokensWithSemicolons("if a {\n    b\n} else {\n    c\n}\n")
            == "if a { b } else { c } ⏎")
        #expect(tokensWithSemicolons("if a {\n    b\n}\nelse {\n    c\n}\n")
            == "if a { b } else { c } ⏎")
    }

    @Test func statementsInBlock() {
        #expect(tokensWithSemicolons("{\n    a\n    b\n}\n") == "{ a ⏎ b } ⏎")
    }

    @Test func braceAtLineStartBeginsStatement() {
        // A `{` on the next line is not continuing.
        #expect(tokensWithSemicolons("if ready\n{\n}\n") == "if ready ⏎ { } ⏎")
    }

    @Test func blankAndCommentOnlyLinesAreSkipped() {
        #expect(tokensWithSemicolons("a\n\n// note\n/* block */\n    + b\n") == "a + b ⏎")
    }

    @Test func blockCommentSpanningLineBreak() {
        #expect(tokensWithSemicolons("a /*\n*/ b") == "a ⏎ b ⏎")
        #expect(tokensWithSemicolons("a /* */ b") == "a b ⏎")
    }

    @Test func chaining() {
        #expect(tokensWithSemicolons("items\n    |> map(f)\n    |> sum()\n")
            == "items |> map ( f ) |> sum ( ) ⏎")
        #expect(tokensWithSemicolons("point\n    .x\n") == "point . x ⏎")
    }

    @Test func closingBracketOnItsOwnLine() {
        #expect(tokensWithSemicolons("f(\n    a,\n    b\n)\n") == "f ( a , b ) ⏎")
        #expect(tokensWithSemicolons("[\n    1\n]\n") == "[ 1 ] ⏎")
    }

    @Test func openingBracketNeverContinues() {
        #expect(tokensWithSemicolons("f\n(x)\n") == "f ⏎ ( x ) ⏎")
        #expect(tokensWithSemicolons("f\n[x]\n") == "f ⏎ [ x ] ⏎")
    }

    @Test func returnEndsTheLine() {
        #expect(tokensWithSemicolons("return\nx\n") == "return ⏎ x ⏎")
    }

    @Test func nonEndingTokenNeedsNoSemicolon() {
        // `=`, `,`, `{` and `(` at a line end continue onto the next line.
        #expect(tokensWithSemicolons("let x =\n    1\n") == "let x = 1 ⏎")
        #expect(tokensWithSemicolons("f(a,\n  b)\n") == "f ( a , b ) ⏎")
    }

    @Test func endOfInput() {
        #expect(tokensWithSemicolons("x") == "x ⏎")
        #expect(tokensWithSemicolons("x = ") == "x =")
        #expect(tokensWithSemicolons("") == "")
    }

    @Test func writtenSemicolonsStay() {
        #expect(tokensWithSemicolons("a; b") == "a ; b ⏎")
    }

    @Test func insertedSemicolonSitsAtEndOfPreviousToken() {
        let file = SourceFile(name: "t.furca", text: "ab  \ncd")
        var diagnostics = DiagnosticEngine()
        let tokens = SemicolonInsertion.apply(Lexer.tokenize(file, diagnostics: &diagnostics))
        #expect(tokens[1] == Token(.punct(.semicolon), 2..<2, followsLineBreak: false))
    }

    // MARK: The token classes, against the lists of grammar §3.3

    @Test func continuingOperators() {
        let continuing = Set(Operator.allCases.filter { SemicolonInsertion.isContinuing(.op($0)) }.map(\.rawValue))
        let grammar = Set(("+ * / % & | ^ << >> >>> && || |> == != < <= > >= "
            + "= += -= *= /= %= &= |= ^= <<= >>= >>>=").split(separator: " ").map(String.init))
        #expect(continuing == grammar)
    }

    @Test func endingKeywords() {
        let ending = Set(Keyword.allCases.filter { SemicolonInsertion.isEnding(.keyword($0)) })
        #expect(ending == [.true, .false, .nil, .undef, .self, .return, .break, .continue, .abort])
    }

    @Test func continuingKeywords() {
        let continuing = Set(Keyword.allCases.filter { SemicolonInsertion.isContinuing(.keyword($0)) })
        #expect(continuing == [.else, .is, .as, .at, .to, .via, .in, .from, .with])
    }

    @Test("Every fixture ends with an inserted semicolon", arguments: Fixtures.all)
    func fixturesEndWithSemicolon(_ fixture: Fixture) throws {
        #expect(try tokensWithSemicolons(fixture.text()).hasSuffix(" ⏎"))
    }
}
