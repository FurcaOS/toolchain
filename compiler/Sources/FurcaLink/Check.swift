import UForkELF

/// Object format §6 step 8 and the ROM capacity: checks of the laid-out ROM.
public struct ImageChecks {
    let laid: LaidOut
    let table: SymbolTable

    private var format: WordFormat { laid.format }

    /// Field `field` of quad `quad`.
    func word(_ quad: UInt64, _ field: Int) -> UInt64 {
        let w = format.wordSize
        let at = Int(quad) * format.quadSize + field * w
        var v: UInt64 = 0
        for i in 0..<w {
            let shift = format.order == .little ? i * 8 : (w - 1 - i) * 8
            v |= UInt64(laid.rom[at + i]) << UInt64(shift)
        }
        return v
    }

    private var fixnumBit: UInt64 { 1 << UInt64(format.bits - 1) }

    func isFixnum(_ w: UInt64) -> Bool { w & fixnumBit != 0 }

    /// The fixnum of a word that `isFixnum`.
    func fixnum(_ w: UInt64) -> Int64 {
        let shift = 64 - (format.bits - 1)  // sign-extend the bits below the fixnum bit
        return Int64(bitPattern: (w & (fixnumBit - 1)) << UInt64(shift)) >> Int64(shift)
    }

    /// A ROM pointer to a quad of the image, or nil.
    func pointer(_ w: UInt64) -> UInt64? {
        guard !isFixnum(w), w >> UInt64(format.bits - 4) == 0, w < laid.quads else { return nil }
        return w
    }

    /// A ROM pointer as uFork writes it, such as `^001D`.
    func name(_ q: UInt64) -> String {
        let hex = String(q, radix: 16, uppercase: true)
        return "^" + String(repeating: "0", count: max(0, 4 - hex.count)) + hex
    }

    public static func run(_ laid: LaidOut, table: SymbolTable, rom capacity: UInt32?) throws(LinkErrors) {
        let checks = ImageChecks(laid: laid, table: table)
        var errors: [LinkError] = []
        if let capacity, laid.quads > UInt64(capacity) {
            errors.append(LinkError("the image needs \(laid.quads) quads, but the ROM of the target has \(capacity)"))
        }
        errors += checks.customTypes()
        errors += checks.cycles()
        errors += checks.typedImports()
        guard errors.isEmpty else { throw LinkErrors(errors) }
    }

    /// The T field of a quad of a custom type is a type, and the fields
    /// beyond the type's arity hold `#?`.
    func customTypes() -> [LinkError] {
        var errors: [LinkError] = []
        let typeT = ReservedQuad.typeT.rawValue, undef = ReservedQuad.undef.rawValue
        for q in LaidOut.firstSectionQuad..<laid.quads {
            let t = word(q, 0)
            guard !isFixnum(t), t >= 16 else { continue }
            guard let type = pointer(t), word(type, 0) == typeT, isFixnum(word(type, 1)),
                  (0...3).contains(fixnum(word(type, 1)))
            else {
                errors.append(LinkError("quad \(name(q)): its T field \(name(t)) is not a type"))
                continue
            }
            let arity = Int(fixnum(word(type, 1)))
            for field in (arity + 1)..<4 where word(q, field) != undef {
                errors.append(LinkError("quad \(name(q)): its type \(name(type)) has \(arity) fields, "
                                        + "but field \(field) is not #?"))
            }
        }
        return errors
    }

    /// The lists and dictionaries that instructions walk end: no chain of
    /// pairs through their Y field, nor of dicts through their Z field, is a cycle.
    func cycles() -> [LinkError] {
        let pairT = ReservedQuad.pairT.rawValue, dictT = ReservedQuad.dictT.rawValue
        var state = [UInt8](repeating: 0, count: Int(laid.quads))  // 0 new, 1 on the walk, 2 ends
        var errors: [LinkError] = []
        for start in LaidOut.firstSectionQuad..<laid.quads {
            let t = word(start, 0)
            guard t == pairT || t == dictT, state[Int(start)] == 0 else { continue }
            let field = t == pairT ? 2 : 3
            var walk: [UInt64] = []
            var q: UInt64? = start
            while let current = q, word(current, 0) == t, state[Int(current)] != 2 {
                if state[Int(current)] == 1 {
                    errors.append(LinkError("the \(t == pairT ? "list" : "dictionary") at \(name(start)) "
                                            + "is a cycle through \(name(current))"))
                    break
                }
                state[Int(current)] = 1
                walk.append(current)
                q = pointer(word(current, field))
            }
            for w in walk { state[Int(w)] = 2 }
        }
        return errors
    }

    /// An imported name with a type has a constant of that type (grammar §6
    /// rule 19): `Fixnum` and `[Fixnum]` are checked, others taken on trust.
    func typedImports() -> [LinkError] {
        var errors: [LinkError] = []
        let nilWord = ReservedQuad.nil_.rawValue, pairT = ReservedQuad.pairT.rawValue
        for object in table.collection.objects {
            for typed in object.typedNames {
                guard let value = table.lookup(typed.symbol) else { continue }
                func wrong(_ what: String) {
                    errors.append(LinkError("\(object.module) imports \(typed.symbol) as \(typed.type), but it is \(what)"))
                }
                switch (typed.type, value) {
                case ("Fixnum", .absolute(let w)):
                    if !isFixnum(w) { wrong("not a fixnum") }
                case ("Fixnum", _):
                    wrong("not a fixnum")
                case ("[Fixnum]", .absolute(let w)):
                    if w != nilWord { wrong("not a list of fixnums") }
                case ("[Fixnum]", .quad(let ref, let offset)):
                    guard let base = laid.address[ref] else { continue }  // dropped: not used
                    var q: UInt64? = base + offset / UInt64(format.quadSize)
                    var steps: UInt64 = 0
                    var ok = true
                    while let p = q, steps <= laid.quads {
                        guard word(p, 0) == pairT, isFixnum(word(p, 1)) else { ok = false; break }
                        let next = word(p, 2)
                        if next == nilWord { break }
                        q = pointer(next)
                        if q == nil { ok = false }
                        steps += 1
                    }
                    if !ok || steps > laid.quads { wrong("not a list of fixnums") }
                case ("[Fixnum]", .tags):
                    wrong("a tag block")
                default:
                    break
                }
            }
        }
        return errors
    }
}
