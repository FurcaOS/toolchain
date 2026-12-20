@testable import FurcaSyntax
import FurcaTestSupport
import Testing

@Suite("Source text")
struct SourceFileTests {
    // MARK: UTF-8 decoding

    @Test func validTextHasNoIssues() {
        let file = SourceFile(name: "a.furca", text: "let s = \"é😀\"\n")
        #expect(file.issues.isEmpty)
        #expect(file.scalars.count == 13)
    }

    @Test("Invalid UTF-8 names the byte offset of the sequence", arguments: [
        // A lone continuation byte, an invalid lead byte, an overlong
        // encoding of "/", an encoded surrogate, a sequence cut short at
        // the end, and a code point above U+10FFFF.
        ([0x61, 0x80, 0x62], 1, 1),
        ([0x61, 0x62, 0xFF], 2, 1),
        ([0x61, 0xC0, 0xAF, 0x62], 1, 2),
        ([0xED, 0xA0, 0x80], 0, 3),
        ([0x61, 0xE2, 0x82], 1, 2),
        ([0xF4, 0x90, 0x80, 0x80], 0, 4),
    ] as [([UInt8], Int, Int)])
    func invalidUTF8(bytes: [UInt8], byteOffset: Int, byteCount: Int) {
        let file = SourceFile(name: "a.furca", bytes: bytes)
        guard case .invalidUTF8(let start, let count, _)? = file.issues.first else {
            Issue.record("no issue for \(bytes)")
            return
        }
        #expect(file.issues.count == 1)
        #expect(start == byteOffset)
        #expect(count == byteCount)
        #expect(file.issues[0].message.contains("byte offset \(byteOffset)"))
    }

    @Test func invalidRunBecomesOneReplacementCharacter() {
        // "a", two bad bytes, "b": positions after the run stay usable.
        let file = SourceFile(name: "a.furca", bytes: [0x61, 0xFF, 0xFE, 0x62])
        #expect(file.scalars == ["a", "\u{FFFD}", "b"])
        #expect(file.issues == [.invalidUTF8(byteOffset: 1, byteCount: 2, offset: 1)])
        #expect(file.issues[0].message == "invalid UTF-8 at byte offset 1 (2 bytes)")
    }

    @Test func separateInvalidRunsAreSeparateIssues() {
        let file = SourceFile(name: "a.furca", bytes: [0xFF, 0x61, 0xFF])
        #expect(file.issues.map(\.offset) == [0, 2])
    }

    // MARK: Forbidden characters

    @Test func bidiControlInLineComment() {
        let file = SourceFile(name: "a.furca", text: "let x = 1\n// a\u{202E}b\n")
        #expect(file.issues == [.forbiddenCharacter("\u{202E}", .bidirectional, offset: 14)])
        #expect(file.location(of: file.issues[0].offset) == SourceLocation(line: 2, column: 5))
        #expect(file.issues[0].message
            == "bidirectional formatting character U+202E is not allowed in Furca source")
    }

    @Test("Every BidiControl is rejected", arguments: [
        0x061C, 0x200E, 0x200F, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E,
        0x2066, 0x2067, 0x2068, 0x2069,
    ] as [UInt32])
    func bidiControls(value: UInt32) {
        #expect(ForbiddenCharacter(Unicode.Scalar(value)!) == .bidirectional)
    }

    @Test("Controls other than tab and line breaks are rejected", arguments: [
        0x00, 0x07, 0x0B, 0x0C, 0x1B, 0x1F, 0x7F, 0x85, 0x9F,
    ] as [UInt32])
    func controls(value: UInt32) {
        #expect(ForbiddenCharacter(Unicode.Scalar(value)!) == .control)
    }

    @Test("SourceChar is accepted", arguments: [
        0x09, 0x0A, 0x0D, 0x20, 0x7E, 0xA0, 0x2028, 0xFEFF, 0xFFFD, 0x1F600, 0x10FFFF,
    ] as [UInt32])
    func sourceChars(value: UInt32) {
        #expect(ForbiddenCharacter(Unicode.Scalar(value)!) == nil)
    }

    @Test func noncharactersAreRejected() {
        #expect(ForbiddenCharacter("\u{FFFE}") == .noncharacter)
        #expect(ForbiddenCharacter("\u{FFFF}") == .noncharacter)
    }

    @Test func controlInStringLiteral() {
        let file = SourceFile(name: "a.furca", text: "\"a\u{7}\"")
        #expect(file.issues == [.forbiddenCharacter("\u{7}", .control, offset: 2)])
        #expect(file.issues[0].message == "control character U+0007 is not allowed in Furca source")
    }

    // MARK: Line table

    @Test func columnsCountCodePoints() {
        // "é" is 2 bytes and "😀" 4, but each is one column.
        let file = SourceFile(name: "a.furca", text: "\"é😀\" x\n")
        let x = file.scalars.firstIndex(of: "x")!
        #expect(x == 5)
        #expect(file.location(of: x) == SourceLocation(line: 1, column: 6))
    }

    @Test func lineBreaks() {
        // LF, CR LF and CR each end a line.
        let file = SourceFile(name: "a.furca", text: "ab\ncd\r\nef\rg")
        #expect(file.lines.count == 4)
        #expect((1...4).map(file.lineText) == ["ab", "cd", "ef", "g"])
        #expect(file.location(of: 3) == SourceLocation(line: 2, column: 1))
        // The LF of CR LF belongs to line 2.
        #expect(file.location(of: 6) == SourceLocation(line: 2, column: 4))
        #expect(file.location(of: 7) == SourceLocation(line: 3, column: 1))
        #expect(file.location(of: 10) == SourceLocation(line: 4, column: 1))
    }

    @Test func endOfText() {
        let file = SourceFile(name: "a.furca", text: "ab\n")
        #expect(file.lines.count == 2)
        #expect(file.location(of: 3) == SourceLocation(line: 2, column: 1))
        #expect(file.lineText(2) == "")

        let empty = SourceFile(name: "e.furca", text: "")
        #expect(empty.lines.count == 1)
        #expect(empty.location(of: 0) == SourceLocation(line: 1, column: 1))
    }

    @Test func codePointNotation() {
        #expect(Unicode.Scalar(0x7).codePointNotation == "U+0007")
        #expect(Unicode.Scalar(0x1F600)!.codePointNotation == "U+1F600")
    }

    @Test("Fixtures decode without issues", arguments: Fixtures.all)
    func fixtures(_ fixture: Fixture) throws {
        let file = SourceFile(name: fixture.module, bytes: try fixture.bytes())
        #expect(file.issues.isEmpty)
        #expect(file.text(0..<file.scalars.count) == (try fixture.text()))
    }
}
