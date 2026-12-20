@testable import FurcaSyntax
import Testing

@Suite("Parser: types and patterns", .timeLimit(.minutes(1)))
struct ParserTypePatternTests {
    // MARK: Types

    @Test func nestedTypeArguments() {
        // The scenario of the furca-parsing spec: `>>` closes two lists.
        let (dump, errors) = parseType("List<List<Fixnum>>")
        #expect(errors.isEmpty)
        #expect(dump == """
            TypeExpr.named 0..<18
              NamedType 0..<18
                name: List @0..<4
                args:
                  - TypeExpr.named 5..<17
                    NamedType 5..<17
                      name: List @5..<9
                      args:
                        - TypeExpr.named 10..<16
                          NamedType 10..<16
                            name: Fixnum @10..<16

            """)
        // `>>>` closes three.
        #expect(parseType("A<B<C<D>>>").errors.isEmpty)
        let three = parseType("A<B<C<D>>>").dump
        #expect(three.contains("NamedType 0..<10") && three.contains("NamedType 2..<9")
            && three.contains("NamedType 4..<8"))
    }

    @Test func functionType() {
        // `?` binds to the result type; an optional function type needs
        // parentheses.
        #expect(parseType("fn(A, List<B>) -> B?").dump == """
            TypeExpr.function 0..<20
              params:
                - TypeExpr.named 3..<4
                  NamedType 3..<4
                    name: A @3..<4
                - TypeExpr.named 6..<13
                  NamedType 6..<13
                    name: List @6..<10
                    args:
                      - TypeExpr.named 11..<12
                        NamedType 11..<12
                          name: B @11..<12
              result: TypeExpr.optional 18..<20
                TypeExpr.named 18..<19
                  NamedType 18..<19
                    name: B @18..<19

            """)
        #expect(parseType("(fn(A) -> B)?").dump.hasPrefix("TypeExpr.optional 0..<13\n  TypeExpr.function 1..<11\n"))
        #expect(parseType("fn() -> Fixnum").errors.isEmpty)
    }

    @Test func collectionAndTupleTypes() {
        #expect(parseType("[(String, String)]").dump.hasPrefix("TypeExpr.list 0..<18\n  TypeExpr.tuple 1..<17\n"))
        #expect(parseType("[Symbol: Row]").dump.hasPrefix("TypeExpr.dict 0..<13\n  key: TypeExpr.named 1..<7\n"))
        // `(T)` is `T` itself.
        #expect(parseType("(A)").dump.hasPrefix("TypeExpr.named 1..<2\n"))
        #expect(parseType("std.build.Package").dump.contains("modulePath:\n      - std @0..<3\n      - build @4..<9\n"))
    }

    @Test("Type errors", arguments: [
        ("fn(A) B", "expected '->' and the result type of the function type, found name 'B'"),
        ("fn A", "expected '(', found name 'A'"),
        ("List<A", "expected '>', found end of line"),
        ("[A", "expected ']', found end of line"),
        ("(A, B", "expected ')', found end of line"),
        ("1", "expected a type, found integer literal"),
        ("x.y", "expected a type name after '.', found name 'y'"),
        ("A??", "expected the end of the input, found '?'"),
    ])
    func typeErrors(text: String, error: String) {
        #expect(parseType(text).errors.first == error)
    }

    // MARK: Patterns

    @Test("Simple patterns", arguments: [
        ("_", "Pattern.wildcard 0..<1\n"),
        ("x", "Pattern.binding 0..<1 x\n"),
        ("_unused", "Pattern.binding 0..<7 _unused\n"),
        ("-17", "Pattern.literal 0..<3 -17\n"),
        ("'A'", "Pattern.literal 0..<3 'A'\n"),
        ("\"hi\"", "Pattern.literal 0..<4 \"hi\"\n"),
        ("#wake", "Pattern.literal 0..<5 #wake\n"),
        ("true", "Pattern.literal 0..<4 true\n"),
        ("nil", "Pattern.literal 0..<3 nil\n"),
        ("undef", "Pattern.literal 0..<5 undef\n"),
        ("[]", "Pattern.list 0..<2\n"),
        ("(x)", "Pattern.binding 1..<2 x\n"),
    ])
    func simplePatterns(text: String, dump: String) {
        let result = parsePattern(text)
        #expect(result.errors.isEmpty)
        #expect(result.dump == dump)
    }

    @Test func tagPatterns() {
        #expect(parsePattern("$Cell.read").dump == """
            Pattern.tagPath 0..<10
              - Cell @1..<5
              - read @6..<10

            """)
        #expect(parsePattern("$(1)").dump == "Pattern.tagExpr 0..<4\n  Expr.literal 2..<3 1\n")
    }

    @Test func constructorPatterns() {
        #expect(parsePattern("Circle(_, r)").dump == """
            Pattern.constructor 0..<12
              path:
                - Circle @0..<6
              args:
                - PatternArg 7..<8
                  pattern: Pattern.wildcard 7..<8
                - PatternArg 10..<11
                  pattern: Pattern.binding 10..<11 r

            """)
        #expect(parsePattern("Point(x: a, y: 0,)").dump.contains("label: y @12..<13"))
        // Without parentheses, `args` is absent; a module path comes first.
        #expect(parsePattern("std.build.Profile.Debug").dump == """
            Pattern.constructor 0..<23
              path:
                - std @0..<3
                - build @4..<9
                - Profile @10..<17
                - Debug @18..<23

            """)
        // `Empty()` has an empty argument list, `Empty` none: the dump
        // keeps them apart.
        #expect(parsePattern("Empty()").dump == "Pattern.constructor 0..<7\n  path:\n    - Empty @0..<5\n  args:\n")
        #expect(!parsePattern("Empty").dump.contains("args:"))
    }

    @Test func handlerPatternOfGrammarExamples() {
        // §8.1 and §8.2.
        #expect(parsePattern("(cust is Actor, n is Fixnum)").dump == """
            Pattern.tuple 0..<28
              - Pattern.typed 1..<14
                Pattern.binding 1..<5 cust
                TypeExpr.named 9..<14
                  NamedType 9..<14
                    name: Actor @9..<14
              - Pattern.typed 16..<27
                Pattern.binding 16..<17 n
                TypeExpr.named 21..<27
                  NamedType 21..<27
                    name: Fixnum @21..<27

            """)
        #expect(parsePattern("($Cell.read, _) as request").dump == """
            Pattern.as 0..<26
              Pattern.tuple 0..<15
                - Pattern.tagPath 1..<11
                  - Cell @2..<6
                  - read @7..<11
                - Pattern.wildcard 13..<14
              request @19..<26

            """)
    }

    @Test func listAndOrPatterns() {
        #expect(parsePattern("[x, ...rest]").dump == """
            Pattern.list 0..<12
              - Pattern.binding 1..<2 x
              rest: Pattern.binding 7..<11 rest

            """)
        #expect(parsePattern("[a, b,]").errors.isEmpty)
        #expect(parsePattern("#a | #b | #c").dump == """
            Pattern.or 0..<12
              - Pattern.literal 0..<2 #a
              - Pattern.literal 5..<7 #b
              - Pattern.literal 10..<12 #c

            """)
    }

    @Test func precedenceOfIsAsAndOr() {
        // `is` binds tighter than `as`, and `as` tighter than `|`.
        #expect(parsePattern("n is Fixnum as m | _").dump.hasPrefix("""
            Pattern.or 0..<20
              - Pattern.as 0..<16
                Pattern.typed 0..<11
            """))
        #expect(parsePattern("n is Fixnum?").dump.contains("TypeExpr.optional 5..<12"))
    }

    @Test("Pattern errors", arguments: [
        ("[...xs]", "a list pattern needs an element before '...'; '[...xs]' is written 'xs'"),
        ("-x", "expected an integer after '-' in a pattern, found name 'x'"),
        ("$", "expected a name or '(' after '$', found end of file"),
        ("x as", "expected a name after 'as', found end of file"),
        ("x as Y", "expected a name after 'as', found name 'Y'"),
        ("(a,)", "expected a pattern, found ')'"),
        ("Foo(", "expected a pattern, found end of file"),
        ("x.y", "expected a type or case name after '.', found name 'y'"),
        ("+", "expected a pattern, found '+'"),
        ("[a, b", "expected ']', found end of line"),
    ])
    func patternErrors(text: String, error: String) {
        #expect(parsePattern(text).errors.first == error)
    }
}
