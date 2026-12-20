import Testing
@testable import FurcaSema

@Suite("Type checking: statements")
struct CheckerStatementTests {
    @Test("Well-typed statements have no errors", arguments: [
        "fn f() -> Fixnum { let x = 1\n var y = x\n y = y + 1\n y += 2\n return y }",
        "fn f() { var i = 0\n while i < 10 { i += 1\n if i == 5 { break }\n continue } }",
        "fn f() { for x in [1, 2] { let y is Fixnum = x } }",
        "fn f() { for (k, v) in [#a: 1] { let s is Symbol = k\n let n is Fixnum = v } }",
        "fn f() { let (a, b) = (1, true)\n let c is Fixnum = a }",
        "fn f(x: Fixnum?) -> Fixnum { if let y = x { return y }\n return 0 }",
        "fn f() -> Fixnum { if true { return 1 }\n 2 }",
        "fn f() -> Fixnum { var x = 0\n x }",
    ])
    func wellTyped(_ text: String) {
        #expect(analyze(text).errors == [])
    }

    @Test("Only local 'var's are assigned (rule 7)", arguments: [
        ("fn f() -> Fixnum { let x = 1\n x = 2\n return x }",
         "'x' is not a 'var' variable; only 'var' variables and fields are assigned (rule 7)"),
        ("fn f(p: Fixnum) -> Fixnum { p = 2\n return p }",
         "'p' is not a 'var' variable; only 'var' variables and fields are assigned (rule 7)"),
        ("fn f(x: Fixnum) -> Fixnum { var y = x\n let g = fn () { y = 1 }\n return y }",
         "the closure copies 'y' when it is created, so it cannot assign it (rule 7)"),
        ("fn f() -> Fixnum { var x = 1\n x = true\n return x }",
         "cannot use a value of type 'Bool' where 'Fixnum' is expected"),
    ])
    func assignments(_ text: String, _ message: String) {
        #expect(analyze(text).errors == [message])
    }

    @Test("Conditions are Bool; loops go over lists and dicts", arguments: [
        ("fn f() { while 1 { } }", "cannot use a value of type 'Fixnum' where 'Bool' is expected"),
        ("fn f() { if 1 { } }", "cannot use a value of type 'Fixnum' where 'Bool' is expected"),
        ("fn f() { for x in 5 { } }", "a 'for' loop goes over a list or a dict, not a value of type 'Fixnum'"),
        ("fn f() { break }", "'break' is used only in a 'while' or 'for' loop"),
        ("fn f() { continue }", "'continue' is used only in a 'while' or 'for' loop"),
        ("fn f() { let x is Fixnum = true }", "a value of type 'Bool' is never a 'Fixnum'"),
    ])
    func controlFlow(_ text: String, _ message: String) {
        #expect(analyze(text).errors == [message])
    }

    @Test("A 'return' gives a value of the declared type (rule 5)", arguments: [
        ("fn f() -> Fixnum { return }", "'return' needs a value of type 'Fixnum'"),
        ("fn f() -> Fixnum { return true }", "cannot use a value of type 'Bool' where 'Fixnum' is expected"),
    ])
    func returns(_ text: String, _ message: String) {
        #expect(analyze(text).errors == [message])
    }

    @Test("Return types of non-recursive functions are inferred (rule 15)")
    func inferredReturns() {
        let (model, errors) = analyze("fn one() = 1\nfn yes() { return true }\nfn none() { }\nfn g() -> Fixnum = one()")
        #expect(errors == [])
        let results = ["one", "yes", "none"].map { name -> FType? in
            guard case .function(_, let result) = model.symbolTypes[model.topLevel[name]![0]] else { return nil }
            return result
        }
        #expect(results == [.fixnum, .bool, .undef])
        #expect(analyze("fn f() = true\nfn g() -> Fixnum = f()").errors
                == ["cannot use a value of type 'Bool' where 'Fixnum' is expected"])
    }

    @Test("Recursive functions declare their return type (rule 15)")
    func recursion() {
        #expect(analyze("fn f(n: Fixnum) = if n == 0 { 0 } else { f(n - 1) }").errors
                == ["'f' calls itself, so it must declare its return type"])
        #expect(analyze("fn f(n: Fixnum) = g(n)\nfn g(n: Fixnum) = f(n)").errors
                == ["'f' calls itself, so it must declare its return type"])
        #expect(analyze("fn f(n: Fixnum) -> Fixnum = if n == 0 { 0 } else { f(n - 1) }").errors == [])
    }

    @Test("An 'if let' on a T? binds a T and records the test")
    func ifLet() {
        let (model, errors) = analyze("fn f(x: Fixnum?) -> Fixnum { if let y = x { return y }\n return 0 }")
        #expect(errors == [])
        #expect(model.unwrappingPatterns.count == 1)
    }
}
