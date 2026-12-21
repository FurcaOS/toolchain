import Testing
@testable import FurcaSema

@Suite("Type checking: generics")
struct CheckerGenericTests {
    static let shape = """
        protocol Shape { fn area() -> Fixnum }
        record Sq(s: Fixnum): Shape { fn area() -> Fixnum = s * s }
        record R(w: Fixnum)

        """

    @Test("Scenario: missing conformance")
    func missingConformance() {
        let text = Self.shape + "fn f<T: Shape>(x: T) -> Fixnum = x.area()\nfn g() -> Fixnum = f(R(2))"
        #expect(analyze(text).errors == ["the record 'R' does not conform to 'Shape', the bound of 'T'"])
        #expect(analyze(Self.shape + "fn f<T: Shape>(x: T) -> Fixnum = x.area()\nfn g() -> Fixnum = f(Sq(2))").errors
                == [])
    }

    @Test("Bounds are protocols, and type arguments conform to them (rule 17)", arguments: [
        ("fn f<T: Fixnum>(x: T) -> Fixnum = 1", "the bound 'Fixnum' of 'T' is not a protocol (rule 17)"),
        ("fn f<T: R>(x: T) -> Fixnum = 1", "the bound 'R' of 'T' is not a protocol (rule 17)"),
        ("record Box<T: Shape>(value: T)\nfn g(b: Box<Fixnum>) = 1",
         "'Fixnum' does not conform to 'Shape', the bound of 'T'"),
        ("fn f<T>(x: T) -> Fixnum = x.area()", "a value of type 'T' has no method 'area'"),
    ])
    func bounds(_ text: String, _ message: String) {
        #expect(analyze(Self.shape + text).errors == [message])
    }

    @Test("Type arguments are inferred from the arguments, left to right", arguments: [
        "fn id<T>(x: T) -> T = x\nfn g() -> Fixnum = id(1)",
        "fn first<T>(xs: List<T>) -> T? = match xs { [] => undef, [x, ...r] => x }\nfn g() -> Fixnum? = first([1, 2])",
        "fn none<T>() -> List<T> = []\nfn g() -> List<Fixnum> = none()",
        "fn pair<A, B>(a: A, b: B) -> (A, B) = (a, b)\nfn g() -> (Fixnum, Bool) = pair(1, true)",
        "fn map<A, B>(xs: List<A>, f: fn(A) -> B) -> List<B> = []\nfn g() -> List<Bool> = map([1, 2], fn (x) => x > 1)",
        "record Box<T>(value: T)\nfn g() -> Fixnum = Box(1).value",
    ])
    func inference(_ text: String) {
        #expect(analyze(text).errors == [])
    }

    @Test("Inferred type arguments are recorded at the call")
    func recorded() {
        let (model, errors) = analyze("fn pair<A, B>(a: A, b: B) -> (A, B) = (a, b)\nfn g() = pair(1, #x)")
        #expect(errors == [])
        #expect(model.typeArguments.values.contains([.fixnum, .symbol]))
    }

    @Test("Wrong uses of generic functions", arguments: [
        ("fn id<T>(x: T) -> T = x\nfn g() -> Bool = id(1)", "cannot use a value of type 'Fixnum' where 'Bool' is expected"),
        ("fn map<A, B>(xs: List<A>, f: fn(A) -> B) -> List<B> = []\nfn g() -> List<Fixnum> = map([1, 2], fn (x) => x > 1)",
         "cannot use a value of type '[Bool]' where '[Fixnum]' is expected"),
        ("fn none<T>() -> List<T> = []\nfn g() { let x = none() }", "the type 'T' of 'none' cannot be inferred from the arguments"),
        ("fn same<T>(a: T, b: T) -> T = a\nfn g() = same(1, true)", "cannot use a value of type 'Bool' where 'Fixnum' is expected"),
        ("record Box<T>(value: T)\nfn g(b: Box<Bool>) -> Fixnum = b.value",
         "cannot use a value of type 'Bool' where 'Fixnum' is expected"),
    ])
    func wrongUses(_ text: String, _ message: String) {
        #expect(analyze(text).errors == [message])
    }

    static let m = "enum M<V> { case E, N(v: V) }\n"

    @Test("A case without fields fits every instance of its generic enum (§4.10)", arguments: [
        m + "fn e<T>() -> M<T> = M.E",
        m + "fn e() -> M<Fixnum> = M.E",
        m + "fn b(c: Bool) -> M<Bool> = if c { M.E } else { M.N(true) }",
        m + "fn wrap<T>(x: T, rest: M<T>) -> M<T> = rest\nfn w<T>(x: T) -> M<T> = wrap(x, M.E)",
        m + "fn w<T>(x: T) -> M<T> = id(M.E, x)\nfn id<T>(m: M<T>, x: T) -> M<T> = m",
    ])
    func caseWithoutFields(_ text: String) {
        #expect(analyze(text).errors == [])
    }

    @Test("Other instances stay invariant")
    func invariance() {
        #expect(analyze(Self.m + "fn e() -> M<Fixnum> = M.N(true)").errors
                == ["cannot use a value of type 'M<Bool>' where 'M<Fixnum>' is expected"])
    }

    @Test("'[]' does not decide a type argument that a later argument widens")
    func emptyListInference() {
        let text = "fn f<A>(init: A, g: fn(A) -> A) -> A = g(init)\n"
            + "fn h() -> [Fixnum] = f([], fn (a: [Fixnum]) -> [Fixnum] => a)"
        #expect(analyze(text).errors == [])
    }
}
