import Testing
@testable import FurcaSyntax

@Suite("Parser: statements and entry points", .timeLimit(.minutes(1)))
struct ParserStatementTests {
    /// The statements of the body of `fn f() { … }`, one dump line each
    /// (only each statement's header line).
    func statementKinds(_ body: String) -> (kinds: [String], errors: [String]) {
        let (dump, errors) = parse("fn f() {\n\(body)\n}")
        let kinds = dump.split(separator: "\n")
            .filter { $0.hasPrefix("                - Stmt.") }
            .map { String($0.dropFirst(18).prefix { $0 != " " }) }
        return (kinds, errors)
    }

    @Test("Every statement kind of grammar §4.7")
    func kinds() {
        let body = """
            let x: Fixnum = 1
            var y = 2
            y += x
            return
            break
            continue
            send m to a via s
            emit tick(1)
            become C(1)
            abort
            assert a
            while c { }
            for p in xs { }
            fn g() = 1
            g()
            """
        let result = statementKinds(body)
        #expect(result.errors == [])
        #expect(result.kinds == ["Stmt.let", "Stmt.var", "Stmt.assign", "Stmt.return", "Stmt.break",
                                 "Stmt.continue", "Stmt.send", "Stmt.emit", "Stmt.become", "Stmt.abort",
                                 "Stmt.assert", "Stmt.while", "Stmt.for", "Stmt.fn", "Stmt.expr"])
    }

    @Test("let with a type and an await with a failure branch")
    func letAwait() {
        let (dump, errors) = parse("fn f() { let x: Fixnum = await g(1) else e { return 0 }; y += x }")
        #expect(errors == [])
        #expect(dump.hasSuffix("""
                          statements:
                            - Stmt.let 9..<55
                              Pattern.binding 13..<14 x
                              type: TypeExpr.named 16..<22
                                NamedType 16..<22
                                  name: Fixnum @16..<22
                              value: Expr.await 25..<55
                                Expr.call 31..<35
                                  Expr.name 31..<32 g
                                  args:
                                    - Argument 33..<34
                                      value: Expr.literal 33..<34 1
                                else: AwaitElse
                                  binding: e @41..<42
                                  block: Block 43..<55
                                    statements:
                                      - Stmt.return 45..<53
                                        Expr.literal 52..<53 0
                            - Stmt.assign 57..<63
                              target: y @57..<58
                              op: '+='
                              value: Expr.name 62..<63 x

            """))
        #expect(parse("fn f() { let n = await svc() else _ { abort } }").dump.contains("else: AwaitElse\n"))
    }

    @Test("send with and without to and via")
    func send() {
        let (dump, errors) = parse("fn f() { send m to a via s; send c.read() }")
        #expect(errors == [])
        #expect(dump.contains("""
                            - Stmt.send 9..<26
                              message: Expr.name 14..<15 m
                              to: Expr.name 19..<20 a
                              via: Expr.name 25..<26 s
            """))
        #expect(dump.contains("- Stmt.send 28..<41\n"))
    }

    @Test("return and abort take an operand only before the end of the statement")
    func optionalOperands() {
        let (dump, errors) = parse("fn f() { return; abort #x; return 1 + 2\n abort }")
        #expect(errors == [])
        #expect(dump.contains("- Stmt.return 9..<15\n"))
        #expect(dump.contains("- Stmt.abort 17..<25\n"))
        #expect(dump.contains("- Stmt.abort 41..<46\n"))
    }

    @Test("while let and for with a pattern")
    func loops() {
        let result = statementKinds("while let [x, ...r] = xs { break }\nfor (k, v) in d { continue }")
        #expect(result.errors == [])
        #expect(result.kinds == ["Stmt.while", "Stmt.for"])
    }

    /// Grammar §5 rule 10.
    @Test("else before '{' or 'if' belongs to the if, before a name to the await (rule 10)")
    func elseRule() {
        let ifElse = parse("fn f() { let p = await if c { a } else { b } }")
        #expect(ifElse.errors == [])
        #expect(ifElse.dump.contains("else: Expr.block"))
        #expect(!ifElse.dump.contains("AwaitElse"))

        let both = parse("fn f() { let p = await if c { a } else { b } else e { abort e } }")
        #expect(both.errors == [])
        #expect(both.dump.contains("else: Expr.block"))
        #expect(both.dump.contains("binding: e @"))
    }

    @Test("boot and test declarations")
    func entryPoints() {
        #expect(parse("boot(caps) { }").dump == """
            Module 0..<14
              items:
                - TopItem
                  decl: Decl.boot 0..<14
                    parameter: Pattern.binding 5..<9 caps
                    body: Block 11..<14

            """)
        #expect(parse("test \"fib(10) is 55\" { }").dump == """
            Module 0..<24
              items:
                - TopItem
                  decl: Decl.test 0..<24
                    name: string "fib(10) is 55" 5..<20
                    body: Block 21..<24

            """)
        let named = parse("test device_present(caps) { assert caps[debug_key] is Actor }")
        #expect(named.errors == [])
        #expect(named.dump.contains("parameter: Pattern.binding 20..<24 caps"))
    }

    @Test("Malformed statements", arguments: [
        ("x = y = 1", "assignments do not chain; an assignment is a statement, not a value"),
        ("a.b = 1", "only a variable is assigned, as in 'x = …'; fields of other values never change"),
        ("1 + await g()", "'await' begins a 'let', 'var' or expression statement, and nothing else"),
        ("let x 1", "expected '=' and the value, found integer literal"),
        ("var 1 = 1", "expected the name of the variable, found integer literal"),
        ("emit 1", "expected the name of an event, found integer literal"),
        ("emit tick", "expected '(' and the arguments of the event, found '}'"),
        ("for x of xs { }", "expected 'in' and the sequence, found name 'of'"),
        ("while c", "expected '{' and the body of the loop, found '}'"),
        ("let x = await f() else e", "expected '{' and the block that handles the failure, found '}'"),
    ])
    func malformed(body: String, message: String) {
        #expect(statementKinds(body).errors.first == message)
    }

    @Test("Malformed entry points", arguments: [
        ("test 1 { }", "expected the name of the test, a name or a string, found integer literal"),
        ("boot caps { }", "expected '(' and the pattern of the capabilities, found name 'caps'"),
        ("export boot(c) { }", "'boot' and 'test' declarations are exported without 'export'; remove it"),
    ])
    func malformedEntryPoints(text: String, message: String) {
        #expect(parse(text).errors.first == message)
    }

    @Test("An error in one statement does not hide the next")
    func statementRecovery() {
        let result = statementKinds("let = 1\nvar y = 2\nx = = 3\nreturn y")
        #expect(result.errors.count == 2)
        #expect(result.kinds.contains("Stmt.var"))
        #expect(result.kinds.last == "Stmt.return")
    }
}
