import Testing
@testable import FurcaSema

@Suite("Type checking: await")
struct CheckerAwaitTests {
    static let prelude = """
        actor Counter(var count: Fixnum) {
            on bump() { count += 1 }
            on get() -> Fixnum { count }
            on add(n: Fixnum, m: Fixnum) -> Fixnum { count + n + m }
        }
        type Clock = Service<Undef, Fixnum>
        type Square = Service<Fixnum, Fixnum>
        type Fetch = Requestor<Fixnum, Bool>

        """

    /// The kinds of the `await` expressions of `text`, in source order.
    func kinds(_ text: String) -> [AwaitKind] {
        let (model, errors) = analyze(Self.prelude + text)
        #expect(errors == [])
        return model.awaits.sorted { $0.key < $1.key }.map(\.value)
    }

    @Test("The static type of the callee decides the request; the reply has its declared type (§4.7)")
    func requests() {
        let text = """
            boot(caps) {
                let clock is Clock = caps[1]
                let square is Square = caps[2]
                let fetch is Fetch = caps[3]
                let c = create Counter(0)
                let t: Fixnum = await clock()
                let s: Fixnum = await square(t)
                let ok: Bool = await fetch(s) else _ { abort }
                let n: Fixnum = await c.get()
                let any = await c(1)
                let m is Fixnum = any
            }
            """
        let found = kinds(text)
        #expect(found.count == 5)
        #expect(found.first == .service(reply: .fixnum))
        #expect(found.contains(.requestor(reply: .bool)))
        #expect(found.contains { if case .selector(_, .fixnum) = $0 { true } else { false } })
        #expect(found.last == .service(reply: .any))
    }

    @Test("'await' is allowed in handlers, 'boot' and 'test'", arguments: [
        "actor A(c: Counter) { on go() -> Fixnum { await c.get() } }",
        "actor A(c: Counter) { on _ { let n = await c.add(1, 2)\n send n to c } }",
        "test \"t\" { let c = create Counter(0)\n await c.get() }",
        "actor A(c: Counter, var n: Fixnum) { on go() { n = 1\n let x = await c.get() } }",
        "actor A(c: Counter) { on go() { var i = 0\n while i < 3 { let x = await c.get()\n i += x } } }",
    ])
    func allowed(_ text: String) {
        #expect(analyze(Self.prelude + text).errors == [])
    }

    @Test("Misplaced or malformed 'await' (§4.7, rules 4, 6 and 11)", arguments: [
        ("fn f(c: Counter) -> Fixnum { await c.get() }", "'await' is used only in a handler, 'boot' or 'test' (§4.7)"),
        ("actor A(c: Counter) { fn f() -> Fixnum { await c.get() } }",
         "'await' is used only in a handler, 'boot' or 'test' (§4.7)"),
        ("boot(caps) { let c = create Counter(0)\n let f = fn () { await c.get() } }",
         "'await' is used only in a handler, 'boot' or 'test', not in a function value (§4.7)"),
        ("boot(caps) { let c = create Counter(0)\n await c }",
         "'await' takes a call of a requestor or service, or a selector message such as 'cell.read()' (rule 6)"),
        ("boot(caps) { let c = create Counter(0)\n await c.bump() }",
         "the handler 'bump' declares no reply type, so it cannot be awaited; send the message instead (rule 6)"),
        ("boot(caps) { let x = 3\n await x() }",
         "'await' needs a requestor, a service or a selector message, not a value of type 'Fixnum' (rule 6)"),
        ("boot(caps) { let c = create Counter(0)\n let n = await c.get() else e { abort e } }",
         "only a requestor replies with an error, so this 'await' cannot fail; remove 'else'"),
        ("boot(caps) { let f is Fetch = caps[1]\n let ok = await f(1) else e { } }",
         "the 'else' block of an 'await' ends with 'return' or 'abort' (rule 11)"),
        ("boot(caps) { let s is Square = caps[1]\n let n = await s(true) }",
         "cannot use a value of type 'Bool' where 'Fixnum' is expected"),
        ("boot(caps) { let s is Square = caps[1]\n let n = await s() }", "the request needs an input of type 'Fixnum'"),
        ("boot(caps) { let k is Clock = caps[1]\n let b: Bool = await k() }",
         "cannot use a value of type 'Fixnum' where 'Bool' is expected"),
        ("actor A(c: Counter, var n: Fixnum) { on go() { let x = await c.get()\n n = x } }",
         "after an 'await', fields are read-only copies; 'n' cannot be assigned (rule 4)"),
        ("actor A(c: Counter, var n: Fixnum) { on go() { while n < 3 { n += 1\n let x = await c.get() } } }",
         "after an 'await', fields are read-only copies; 'n' cannot be assigned (rule 4)"),
        ("actor A(c: Counter) { on go() { let x = await c.get()\n become A(c) } }",
         "'become' is not allowed after an 'await': the rest of the handler runs in a continuation actor (rule 4)"),
    ])
    func errors(_ text: String, _ message: String) {
        #expect(analyze(Self.prelude + text).errors == [message])
    }
}
