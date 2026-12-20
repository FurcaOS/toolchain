import Testing
@testable import FurcaSyntax

@Suite("Parser: protocols", .timeLimit(.minutes(1)))
struct ParserProtocolTests {
    @Test("A protocol with a tag base and handler signatures")
    func tagBase() {
        let (dump, errors) = parse("protocol Cell at -1 {\n    on cas(old: Any, new: Any) -> Any\n    on read() -> Any\n}")
        #expect(errors == [])
        #expect(dump.hasPrefix("""
            Module 0..<82
              items:
                - TopItem
                  decl: Decl.protocol 0..<82
                    name: Cell @9..<13
                    tagBase: TagBase 14..<19
                      negative: true
                      magnitude: 1
                    members:
                      - handler
                        Handler 26..<59
                          head: selector
                            name: cas @29..<32
            """))
        #expect(dump.hasSuffix("""
                      - handler
                        Handler 64..<80
                          head: selector
                            name: read @67..<71
                            returnType: TypeExpr.named 77..<80
                              NamedType 77..<80
                                name: Any @77..<80

            """))
        #expect(parse("protocol P at 16 { }").dump.contains("magnitude: 16"))
    }

    @Test("Handler, event and method members, with default bodies")
    func members() {
        let (dump, errors) = parse("protocol Ticker: Base {\n  on close() { }\n  event tick(count: Fixnum)\n  fn area() -> Fixnum\n}")
        #expect(errors == [])
        #expect(dump == """
            Module 0..<92
              items:
                - TopItem
                  decl: Decl.protocol 0..<92
                    name: Ticker @9..<15
                    conformances:
                      - NamedType 17..<21
                        name: Base @17..<21
                    members:
                      - handler
                        Handler 26..<40
                          head: selector name: close @29..<34
                          body: Block 37..<40
                      - event
                        EventDecl 43..<68
                          name: tick @49..<53
                          params:
                            - Param 54..<67
                              binding: plain
                              name: count @54..<59
                              type: TypeExpr.named 61..<67
                                NamedType 61..<67
                                  name: Fixnum @61..<67
                      - method
                        FnDecl 71..<90
                          name: area @74..<78
                          returnType: TypeExpr.named 84..<90
                            NamedType 84..<90
                              name: Fixnum @84..<90

            """)
        let defaults = parse("protocol HasArea {\n  fn area() -> Fixnum = 0\n  fn double() -> Fixnum { 2 * area() }\n}")
        #expect(defaults.errors == [])
        #expect(defaults.dump.contains("body: expr"))
        #expect(defaults.dump.contains("body: block"))
    }

    @Test("A projection names members of another protocol")
    func projection() {
        let (dump, errors) = parse("protocol CellReader = Cell { read, write, }")
        #expect(errors == [])
        #expect(dump == """
            Module 0..<43
              items:
                - TopItem
                  decl: Decl.projection 0..<43
                    name: CellReader @9..<19
                    base: NamedType 22..<26
                      name: Cell @22..<26
                    members:
                      - read @29..<33
                      - write @35..<40

            """)
        #expect(parse("protocol BlinkerControls = RunningBlinker { pause, resume }").errors == [])
        #expect(parse("protocol Reader<T> = Store<T> { get }").errors == [])
    }

    @Test("Malformed protocols", arguments: [
        ("protocol 1 { }", "expected the name of the protocol, found integer literal"),
        ("protocol P at x { }", "expected the first tag of the protocol, an integer, found name 'x'"),
        ("protocol P { const x = 1 }", "expected 'on', 'fn' or 'event', found keyword 'const'"),
        ("protocol P { on 1() }", "expected the name of the handler, found integer literal"),
        ("protocol P { event tick }", "expected '(' and the parameters of the event, found '}'"),
        ("protocol P = Q { }", "expected the name of a member, found '}'"),
        ("protocol P = Q read", "expected '{' and the members of the projection, found name 'read'"),
    ])
    func malformed(text: String, message: String) {
        #expect(parse(text).errors.first == message)
    }

    @Test("A broken projection is skipped with its braces")
    func projectionRecovery() {
        let (dump, errors) = parse("protocol P = Q { Read }\nconst x = 1")
        #expect(errors == ["expected the name of a member, found name 'Read'"])
        #expect(dump.contains("Decl.const"))
    }
}
