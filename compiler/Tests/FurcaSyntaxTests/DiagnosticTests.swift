@testable import FurcaSyntax
import Testing

@Suite("Diagnostics")
struct DiagnosticTests {
    /// The diagnostic for the first occurrence of `needle` in `text`.
    func render(_ text: String, marking needle: String, _ message: String = "message",
                severity: Diagnostic.Severity = .error) -> String {
        let file = SourceFile(name: "hello.furca", text: text)
        let scalars = Array(needle.unicodeScalars)
        let start = (0...(file.scalars.count - scalars.count)).first {
            Array(file.scalars[$0..<($0 + scalars.count)]) == scalars
        }!
        let diagnostic = Diagnostic(severity, message, fileName: file.name,
                                    range: start..<(start + scalars.count))
        return DiagnosticRenderer.render(diagnostic, in: file)
    }

    @Test func errorFormatOfTheCLISpec() {
        let text = "boot(caps) {\n    let debug is Actor = caps[debug_key]\n    x = cout\n}\n"
        #expect(render(text, marking: "cout", "undeclared name 'cout'") == """
            hello.furca:3:9: error: undeclared name 'cout'
                x = cout
                    ^~~~

            """)
    }

    @Test func warningSeverity() {
        #expect(render("let x = 1\n", marking: "x", "unused", severity: .warning)
            .hasPrefix("hello.furca:1:5: warning: unused\n"))
    }

    @Test func caretAfterMultiByteCodePoints() {
        // é is 2 bytes and 1 cell, 😀 is 4 bytes and 2 cells: the column
        // counts code points, the padding counts cells.
        #expect(render("let s = \"é😀\" + cout\n", marking: "cout") == """
            hello.furca:1:16: error: message
            let s = "é😀" + cout
                            ^~~~

            """)
    }

    @Test func combiningMarkTakesNoCell() {
        // "e" + U+0301 is one cell on the screen but two code points.
        #expect(render("\"e\u{301}\" x\n", marking: "x") == """
            hello.furca:1:6: error: message
            "e\u{301}" x
                ^

            """)
    }

    @Test func tabIsKeptInPadding() {
        #expect(render("\tlet x = 1\n", marking: "x") == """
            hello.furca:1:6: error: message
            \tlet x = 1
            \t    ^

            """)
    }

    @Test func rangeOverSeveralLinesIsMarkedToEndOfLine() {
        #expect(render("f(a,\n  b)\n", marking: "a,\n  b") == """
            hello.furca:1:3: error: message
            f(a,
              ^~

            """)
    }

    @Test func emptyRangeAtEndOfFile() {
        let file = SourceFile(name: "e.furca", text: "let x =\n")
        let diagnostic = Diagnostic(.error, "expected expression", fileName: file.name,
                                    range: 8..<8)
        #expect(DiagnosticRenderer.render(diagnostic, in: file) == """
            e.furca:2:1: error: expected expression

            ^

            """)
    }

    @Test func forbiddenCharactersAreNotPassedToTheTerminal() {
        // A source line with U+202E is shown escaped, and the caret still
        // sits under the escaped character.
        let file = SourceFile(name: "t.furca", text: "// a\u{202E}b\n")
        var engine = DiagnosticEngine()
        engine.report(issuesOf: file)
        let output = engine.rendered(files: [file])
        #expect(!output.unicodeScalars.contains("\u{202E}"))
        #expect(output == """
            t.furca:1:5: error: bidirectional formatting character U+202E is not allowed in Furca source
            // a<U+202E>b
                ^~~~~~~~

            """)
    }

    @Test func engineCollectsInOrder() {
        let file = SourceFile(name: "a.furca", text: "a b\n")
        var engine = DiagnosticEngine()
        #expect(!engine.hasErrors)
        engine.warning("w", in: file, at: 0..<1)
        #expect(!engine.hasErrors)
        engine.error("e", in: file, at: 2..<3)
        engine.note("n", in: file, at: 2..<3)
        #expect(engine.hasErrors)
        #expect(engine.errorCount == 1)
        #expect(engine.diagnostics.map(\.severity) == [.warning, .error, .note])
        #expect(engine.rendered(files: [file]).hasPrefix("a.furca:1:1: warning: w\n"))
    }

    @Test func unknownFileRendersHeaderOnly() {
        var engine = DiagnosticEngine()
        engine.report(Diagnostic(.error, "gone", fileName: "x.furca", range: 0..<0))
        #expect(engine.rendered(files: []) == "x.furca: error: gone\n")
    }

    @Test func invalidUTF8IsAnError() {
        let file = SourceFile(name: "b.furca", bytes: [0x61, 0xFF, 0x0A])
        var engine = DiagnosticEngine()
        engine.report(issuesOf: file)
        #expect(engine.rendered(files: [file]) == """
            b.furca:1:2: error: invalid UTF-8 at byte offset 1
            a\u{FFFD}
             ^

            """)
    }
}
