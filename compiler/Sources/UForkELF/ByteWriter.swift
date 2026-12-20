/// The byte order of an ELF file.
public enum ByteOrder: Sendable, Hashable {
    case little
    case big
}

/// Appends integers in one byte order.
struct ByteWriter {
    let order: ByteOrder
    var bytes: [UInt8] = []

    init(order: ByteOrder) {
        self.order = order
    }

    mutating func u8(_ v: UInt8) { bytes.append(v) }

    mutating func unsigned(_ v: UInt64, size: Int) {
        for i in 0..<size {
            let shift = order == .little ? i * 8 : (size - 1 - i) * 8
            bytes.append(UInt8(truncatingIfNeeded: v >> UInt64(shift)))
        }
    }

    mutating func u16(_ v: UInt16) { unsigned(UInt64(v), size: 2) }
    mutating func u32(_ v: UInt32) { unsigned(UInt64(v), size: 4) }
    mutating func u64(_ v: UInt64) { unsigned(v, size: 8) }
    mutating func bytes(_ b: [UInt8]) { bytes.append(contentsOf: b) }

    mutating func align(_ alignment: Int) {
        guard alignment > 1 else { return }
        while bytes.count % alignment != 0 { bytes.append(0) }
    }
}

/// Reads integers in one byte order; out-of-range reads throw.
struct ByteReader {
    let order: ByteOrder
    let bytes: [UInt8]

    func unsigned(at offset: Int, size: Int) throws -> UInt64 {
        guard offset >= 0, offset + size <= bytes.count else { throw ELFError.truncated(offset) }
        var v: UInt64 = 0
        for i in 0..<size {
            let byte = UInt64(bytes[offset + i])
            let shift = order == .little ? i * 8 : (size - 1 - i) * 8
            v |= byte << UInt64(shift)
        }
        return v
    }

    func u8(_ o: Int) throws -> UInt8 { UInt8(try unsigned(at: o, size: 1)) }
    func u16(_ o: Int) throws -> UInt16 { UInt16(try unsigned(at: o, size: 2)) }
    func u32(_ o: Int) throws -> UInt32 { UInt32(try unsigned(at: o, size: 4)) }
    func u64(_ o: Int) throws -> UInt64 { try unsigned(at: o, size: 8) }

    func slice(_ offset: Int, _ size: Int) throws -> [UInt8] {
        guard offset >= 0, size >= 0, offset + size <= bytes.count else { throw ELFError.truncated(offset) }
        return Array(bytes[offset..<(offset + size)])
    }
}

/// LEB128 and the `str`, `vec` and `hash` notation of object format §3.4.
public struct FieldWriter: Sendable {
    public let order: ByteOrder
    public private(set) var bytes: [UInt8] = []

    public init(order: ByteOrder) {
        self.order = order
    }

    public mutating func u8(_ v: UInt8) { bytes.append(v) }

    public mutating func u32(_ v: UInt32) {
        var w = ByteWriter(order: order)
        w.u32(v)
        bytes += w.bytes
    }

    public mutating func uleb(_ value: UInt64) {
        var v = value
        repeat {
            var byte = UInt8(v & 0x7f)
            v >>= 7
            if v != 0 { byte |= 0x80 }
            bytes.append(byte)
        } while v != 0
    }

    public mutating func sleb(_ value: Int64) {
        var v = value
        while true {
            let byte = UInt8(v & 0x7f)
            v >>= 7
            let done = (v == 0 && byte & 0x40 == 0) || (v == -1 && byte & 0x40 != 0)
            bytes.append(done ? byte : byte | 0x80)
            if done { return }
        }
    }

    public mutating func str(_ s: String) {
        let utf8 = Array(s.utf8)
        uleb(UInt64(utf8.count))
        bytes += utf8
    }

    public mutating func raw(_ b: [UInt8]) { bytes += b }
}

/// Reads the notation of object format §3.4.
public struct FieldReader: Sendable {
    public let order: ByteOrder
    public let bytes: [UInt8]
    public private(set) var offset = 0

    public init(order: ByteOrder, bytes: [UInt8]) {
        self.order = order
        self.bytes = bytes
    }

    public var atEnd: Bool { offset >= bytes.count }

    public mutating func u8() throws -> UInt8 {
        guard offset < bytes.count else { throw ELFError.truncated(offset) }
        defer { offset += 1 }
        return bytes[offset]
    }

    public mutating func u32() throws -> UInt32 {
        let v = try ByteReader(order: order, bytes: bytes).u32(offset)
        offset += 4
        return v
    }

    public mutating func uleb() throws -> UInt64 {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while true {
            let byte = try u8()
            result |= UInt64(byte & 0x7f) << shift
            if byte & 0x80 == 0 { return result }
            shift += 7
            if shift > 63 { throw ELFError.malformed("a LEB128 number is too long") }
        }
    }

    public mutating func raw(_ count: Int) throws -> [UInt8] {
        let b = try ByteReader(order: order, bytes: bytes).slice(offset, count)
        offset += count
        return b
    }

    public mutating func str() throws -> String {
        let count = Int(try uleb())
        let bytes = try raw(count)
        let s = String(decoding: bytes, as: UTF8.self)
        guard Array(s.utf8) == bytes else { throw ELFError.malformed("a string is not UTF-8") }
        return s
    }
}
