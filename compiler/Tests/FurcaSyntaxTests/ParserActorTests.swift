import Testing
@testable import FurcaSyntax

@Suite("Parser: actors and mixins", .timeLimit(.minutes(1)))
struct ParserActorTests {
    @Test("An actor with state parameters, conformances, mixins, fields and handlers")
    func actor() {
        let text = """
            export actor Counter(var count: Fixnum = 0, limit: Fixnum = 100): Api with Counting, Logging {
              let x = 1
              on get() -> Fixnum { count }
            }
            """
        let (dump, errors) = parse(text)
        #expect(errors == [])
        #expect(dump == """
            Module 0..<139
              items:
                - TopItem
                  isExported: true
                  decl: Decl.actor 7..<139
                    name: Counter @13..<20
                    stateParams:
                      - Param 21..<42
                        binding: var
                        name: count @25..<30
                        type: TypeExpr.named 32..<38
                          NamedType 32..<38
                            name: Fixnum @32..<38
                        defaultValue: Expr.literal 41..<42 0
                      - Param 44..<63
                        binding: plain
                        name: limit @44..<49
                        type: TypeExpr.named 51..<57
                          NamedType 51..<57
                            name: Fixnum @51..<57
                        defaultValue: Expr.literal 60..<63 100
                    conformances:
                      - NamedType 66..<69
                        name: Api @66..<69
                    mixins:
                      - NamedType 75..<83
                        name: Counting @75..<83
                      - NamedType 85..<92
                        name: Logging @85..<92
                    body: ActorBody 93..<139
                      members:
                        - field
                          FieldDecl 97..<106
                            name: x @101..<102
                            value: Expr.literal 105..<106 1
                        - handler
                          Handler 109..<137
                            head: selector
                              name: get @112..<115
                              returnType: TypeExpr.named 121..<127
                                NamedType 121..<127
                                  name: Fixnum @121..<127
                            body: Block 128..<137
                              statements:
                                - Stmt.expr 130..<135
                                  Expr.name 130..<135 count

            """)
    }

    /// Grammar §5 rule 4: `name(` starts a selector handler, `source.name(`
    /// an event handler, and anything else is a pattern.
    @Test("Selector, event and pattern handlers (rule 4)", arguments: [
        ("on increment(by: Fixnum) { }", "head: selector"),
        ("on timer.tick(count: Fixnum) { }", "head: event\n"),
        ("on (cust is Actor, n is Fixnum) { }", "Pattern.tuple"),
        ("on msg { }", "Pattern.binding 13..<16 msg"),
        ("on #wake { }", "Pattern.literal 13..<18 #wake"),
        ("on _ { }", "Pattern.wildcard"),
        ("on module.Name(x) { }", "Pattern.constructor"),
        ("on Point(x, y) { }", "Pattern.constructor"),
        ("on ($Cell.read, _) as request { }", "Pattern.as"),
    ])
    func handlerHeads(handler: String, expected: String) {
        let (dump, errors) = parse("actor A { \(handler) }")
        #expect(errors == [] || handler.hasPrefix("on module.Name"))
        #expect(dump.contains(expected))
    }

    @Test("A guard follows the head and ends before the block (rule 3)")
    func guards() {
        let (dump, errors) = parse("actor A {\n  on increment(by: Fixnum) if count + by <= limit { }\n  on (c, n) if n > 0 { }\n}")
        #expect(errors == [])
        #expect(dump.contains("""
                            guardExpr: Expr.binary 40..<59
                              '<='
            """))
        #expect(dump.contains("""
                            guardExpr: Expr.binary 79..<84
                              '>'
            """))
    }

    @Test("A mixin has fields, functions and handlers, but no state parameters")
    func mixin() {
        let (dump, errors) = parse("mixin Counting: P {\n  var handled = 0\n  on handled_count() -> Fixnum { handled }\n  fn twice() = 2 * handled\n}")
        #expect(errors == [])
        #expect(dump.contains("decl: Decl.mixin"))
        #expect(dump.contains("""
                        - field
                          FieldDecl 22..<37
                            isVar: true
                            name: handled @26..<33
            """))
        #expect(parse("mixin M(x) { }").errors == ["a mixin has no state parameters; declare fields with 'let' or 'var'"])
    }

    @Test("A behavior expression is an anonymous actor body")
    func behaviorExpression() {
        let (dump, errors) = parse("fn once(rcvr: Actor) -> Behavior = actor {\n  on msg {\n    become actor { on _ { } }\n  }\n}")
        #expect(errors.allSatisfy { $0.contains("become") } || errors == [])
        #expect(dump.contains("Expr.behavior 35..<"))
        #expect(shape("actor { on _ { } }").errors == [])
    }

    @Test("The actors of grammar §8.5 and §8.7 parse", arguments: [
        "actor TimerTicker(timer: Actor): Ticker {\n  var period = 0\n  on set_period(ticks: Fixnum) { period }\n  on #wake { 1 }\n}",
        "export actor Blinker(timer: Ticker, led: Led) with Counting {\n  var lit = false\n  on timer.refused(reason: Any) { lit }\n}",
        "export actor PausedBlinker(timer: Ticker, led: Led): RunningBlinker {\n  on pause() {}\n}",
        "actor Box<T>(let value: T): Store<T> { on get() -> T { value } }",
        "actor Empty {}",
    ])
    func examples(text: String) {
        #expect(parse(text).errors == [])
    }

    @Test("Malformed actors and handlers", arguments: [
        ("actor 1 { }", "expected the name of the actor, found integer literal"),
        ("actor A", "expected '{' and the body of the actor, found end of line"),
        ("actor A { on timer.tick { } }", "an event handler lists the parameters of the event, as in 'on timer.tick(…)'"),
        ("actor A { const x = 1 }", "expected 'on', 'fn', 'let' or 'var', found keyword 'const'"),
        ("actor A { on f() }", "expected '{' and the body of the handler, found '}'"),
        ("actor A { var x }", "expected '=' and the initial value of the field, found '}'"),
        ("actor A { let 1 = 1 }", "expected the name of the field, found integer literal"),
        ("actor A { on t.tick(x { } }", "expected ',' or ')', found '{'"),
        ("fn f(var x) = x", "only the state parameters of an actor are marked 'var' or 'let'"),
        ("mixin 1 { }", "expected the name of the mixin, found integer literal"),
    ])
    func malformed(text: String, message: String) {
        #expect(parse(text).errors.first == message)
    }

    @Test("An error in one handler does not hide the next")
    func handlerRecovery() {
        let (dump, errors) = parse("actor A {\n  on f( { }\n  on g() { }\n}\nconst c = 1")
        #expect(errors.count == 1)
        #expect(dump.contains("name: g"))
        #expect(dump.contains("Decl.const"))
    }
}
