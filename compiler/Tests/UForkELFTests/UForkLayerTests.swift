import Testing
@testable import UForkELF

@Suite("uFork layer")
struct UForkLayerTests {
    private func endCommit(_ format: WordFormat) throws -> [UInt8] {
        let instr = UForkWord.rom(ReservedQuad.instrT.rawValue)
        return format.bytes([
            try format.encode(instr),
            try format.encode(.fixnum(UForkOpcode.codes["end"]!)),
            try format.encode(.fixnum(UForkOpcode.qualifiers["end"]!["commit"]!)),
            try format.encode(.undef),
        ])
    }

    @Test("'end commit' in the three formats (object format §4.1)")
    func endCommitWords() throws {
        #expect(try endCommit(.word32) == [0x0B, 0, 0, 0, 0x0F, 0, 0, 0x80, 0x01, 0, 0, 0x80, 0, 0, 0, 0])
        #expect(try endCommit(.word64) == [0x0B, 0, 0, 0, 0, 0, 0, 0,
                                           0x0F, 0, 0, 0, 0, 0, 0, 0x80,
                                           0x01, 0, 0, 0, 0, 0, 0, 0x80,
                                           0, 0, 0, 0, 0, 0, 0, 0])
        #expect(try endCommit(.word16) == [0x00, 0x0B, 0x80, 0x0F, 0x80, 0x01, 0x00, 0x00])
    }

    @Test("negative fixnums keep the fixnum bit and fit the width")
    func negative() throws {
        #expect(try WordFormat.word32.encode(.fixnum(-1)) == 0xFFFF_FFFF)
        #expect(try WordFormat.word16.encode(.fixnum(-1)) == 0xFFFF)
        #expect(try WordFormat.word16.encode(.fixnum(-16384)) == 0xC000)
        #expect(throws: WordFormat.WordError.fixnumOutOfRange(16384)) { try WordFormat.word16.encode(.fixnum(16384)) }
        #expect(throws: WordFormat.WordError.pointerOutOfRange(1 << 14)) { try WordFormat.word16.encode(.rom(1 << 14)) }
    }

    @Test("formats map to ELF headers and back")
    func headers() {
        for format in WordFormat.allCases {
            let header = format.header(type: ELF.etREL)
            #expect(WordFormat(header: header) == format)
            #expect(format.quadSize == 4 * format.wordSize)
        }
        #expect(WordFormat(header: ELFHeader(is64: true, order: .little, type: 1, machine: UFork.machine, flags: 1)) == nil)
        #expect(UForkRelocation.allCases.map(\.rawValue) == Array(0...8))
        #expect(WordFormat.word16.valueRelocation == .value16 && WordFormat.word64.tagRelocation == .tag64)
    }
}
