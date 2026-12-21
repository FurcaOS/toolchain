import Testing
@testable import FurcaSema

@Suite("Type checking: actors")
struct CheckerActorTests {
    static let counter = """
        actor Counter(var count: Fixnum) {
            on bump() { count += 1 }
            on get() -> Fixnum { count }
        }

        """

    @Test("Scenario: effect in a pure function")
    func effectInPureFunction() {
        #expect(rendered("fn f(a: Actor, x: Fixnum) {\n    send x to a\n}") == """
            t.furca:2:5: error: 'send' is an effect; effects are allowed only in actors, 'boot' and 'test'
                send x to a
                ^~~~~~~~~~~

            """)
    }

    @Test("Effects occur only in handlers, actor functions, 'boot' and 'test' (rule 3)", arguments: [
        ("fn f() -> Actor = create Counter(0)", "'create' is an effect; effects are allowed only in actors, 'boot' and 'test'"),
        ("record R(x: Fixnum) { fn f(a: Actor) { send #x to a } }",
         "'send' is an effect; effects are allowed only in actors, 'boot' and 'test'"),
        ("fn f(a: Counter) { send a.bump() }", "'send' is an effect; effects are allowed only in actors, 'boot' and 'test'"),
    ])
    func effects(_ text: String, _ message: String) {
        #expect(analyze(Self.counter + text).errors == [message])
    }

    @Test("Effects are allowed in actors, 'boot' and 'test'", arguments: [
        "actor B(c: Counter) { on go() { send c.bump()\n let x = create Counter(1)\n abort #err } }",
        "actor B { fn me() -> Actor = self\n on go() { send #x to me() } }",
        "boot(caps) { let c = create Counter(0)\n send c.bump()\n send #x to c }",
        "test \"t\" { let c = create Counter(0)\n send c.bump() }",
        "fn f() { assert true\n abort #x }",
    ])
    func allowed(_ text: String) {
        #expect(analyze(Self.counter + text).errors == [])
    }

    @Test("Fields, 'send' and 'create' (rules 6 and 7)", arguments: [
        ("actor B(var n: Fixnum) { on go() { n = true } }", "cannot use a value of type 'Bool' where 'Fixnum' is expected"),
        ("actor B(n: Fixnum) { on go() { n = 1 } }", "'n' is not a 'var' field; only 'var' fields are assigned (rule 7)"),
        ("boot(caps) { let c = create Counter(0)\n send c.nope() }", "the type 'Counter' has no handler 'nope'"),
        ("boot(caps) { let c = create Counter(0)\n send c.bump(1) }", "too many arguments: 0 expected"),
        ("boot(caps) { let c = create Counter(0)\n c.bump() }", "a selector message such as 'bump(…)' to an actor follows 'send' or 'await'"),
        ("boot(caps) { send #x }", "'send' without 'to' sends a selector message such as 'cell.read()' (rule 6)"),
        ("boot(caps) { send 1 to 2 }", "cannot use a value of type 'Fixnum' where 'Actor' is expected"),
        ("boot(caps) { let c = create Counter(true) }", "cannot use a value of type 'Bool' where 'Fixnum' is expected"),
        ("boot(caps) { let c = create 5 }", "'create' takes a behavior value, such as 'Counter(0)', not a value of type 'Fixnum'"),
        ("actor B { on stop() { return 1 } }", "'return' in a handler without a reply type takes no value (rule 5)"),
    ])
    func actorStatements(_ text: String, _ message: String) {
        #expect(analyze(Self.counter + text).errors == [message])
    }

    @Test("'become' keeps the type of the actor (rule 25)")
    func become() {
        let a = "actor A { on ping() { } }\n"
        #expect(analyze(a + "actor B: A { on ping() { become A() } }").errors == [])
        #expect(analyze(a + "actor B: A { on ping() { } }\nactor C: A { on ping() { become B() } }").errors == [])
        #expect(analyze(a + "actor B { on pong() { } }\nactor C: A { on ping() { become B() } }").errors
                == ["'B' is not a subtype of 'C', so 'become' would break the type of the actor (rule 25)"])
        #expect(analyze(a + "boot(caps) { become A() }").errors == ["'become' is used only in an actor"])
    }

    @Test("'boot' gets its message as a Dict<Fixnum, Actor>")
    func bootType() {
        let (model, errors) = analyze("boot(caps) { let d is Actor = caps[0] }")
        #expect(errors == [])
        let caps = model.symbols.first { $0.name == "caps" }!
        #expect(model.symbolTypes[caps.id] == .dict(.fixnum, .actor))
        #expect(analyze("boot(caps) { let d = caps[#a] }").errors
                == ["cannot use a value of type 'Symbol' where 'Fixnum' is expected"])
    }
}
