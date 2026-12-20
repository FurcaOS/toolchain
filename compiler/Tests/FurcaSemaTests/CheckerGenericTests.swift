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
}
