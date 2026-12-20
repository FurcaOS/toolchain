@testable import FurcaSyntax
import Testing

@Suite("Parser: modules and simple declarations", .timeLimit(.minutes(1)))
struct ParserModuleTests {
    @Test func importForms() {
        let (dump, errors) = parse("""
            import std from "https://ufork.org/lib/std.asm"
            import { debug_key: Fixnum, fold as reduce, `take-2nd`, } from collections.list
            import collections.list

            """)
        #expect(errors.isEmpty)
        #expect(dump == """
            Module 0..<152
              imports:
                - ImportDecl.module 0..<47
                  local: std @7..<10
                  from: string "https://ufork.org/lib/std.asm" 16..<47
                - ImportDecl.items 48..<127
                  - ImportItem 57..<74
                    name: debug_key @57..<66
                    type: TypeExpr.named 68..<74
                      NamedType 68..<74
                        name: Fixnum @68..<74
                  - ImportItem 76..<90
                    name: fold @76..<80
                    alias: reduce @84..<90
                  - ImportItem 92..<102
                    name: take-2nd @92..<102
                  from: package
                    PackagePath 111..<127
                      segments:
                        - collections @111..<122
                        - list @123..<127
                - ImportDecl.package 128..<151
                  PackagePath 135..<151
                    segments:
                      - collections @135..<146
                      - list @147..<151

            """)
    }

    @Test func constAndTypeDeclarations() {
        let (dump, errors) = parse("""
            export const Limit: Fixnum = -100
            const greeting = "hi"
            type Pair<A, B: HasArea & Hash> = std.Pair<A, List<List<B>>>

            """)
        #expect(errors.isEmpty)
        #expect(dump == """
            Module 0..<117
              items:
                - TopItem
                  isExported: true
                  decl: Decl.const 7..<33
                    name: Limit @13..<18
                    type: TypeExpr.named 20..<26
                      NamedType 20..<26
                        name: Fixnum @20..<26
                    value: Expr.unary 29..<33
                      '-'
                      Expr.literal 30..<33 100
                - TopItem
                  decl: Decl.const 34..<55
                    name: greeting @40..<48
                    value: Expr.literal 51..<55 "hi"
                - TopItem
                  decl: Decl.typeAlias 56..<116
                    name: Pair @61..<65
                    typeParams:
                      - TypeParam 66..<67
                        name: A @66..<67
                      - TypeParam 69..<86
                        name: B @69..<70
                        bounds:
                          - NamedType 72..<79
                            name: HasArea @72..<79
                          - NamedType 82..<86
                            name: Hash @82..<86
                    type: TypeExpr.named 90..<116
                      NamedType 90..<116
                        modulePath:
                          - std @90..<93
                        name: Pair @94..<98
                        args:
                          - TypeExpr.named 99..<100
                            NamedType 99..<100
                              name: A @99..<100
                          - TypeExpr.named 102..<115
                            NamedType 102..<115
                              name: List @102..<106
                              args:
                                - TypeExpr.named 107..<114
                                  NamedType 107..<114
                                    name: List @107..<111
                                    args:
                                      - TypeExpr.named 112..<113
                                        NamedType 112..<113
                                          name: B @112..<113

            """)
    }

    @Test func emptyModule() {
        #expect(parse("").dump == "Module 0..<0\n")
        #expect(parse(";;\n// only a comment\n").dump == "Module 0..<21\n")
    }

    @Test func lowerCaseConstant() {
        // Constants may be LowerIds or UpperIds (§3.4), like `E_OK`.
        #expect(parse("const e_ok = 0\nconst E_OK = 0\n").errors.isEmpty)
    }

    @Test("Syntax errors", arguments: [
        ("import { a } \"x\"", "expected 'from', found string literal"),
        ("import { } from m", "expected a name to import, found '}'"),
        ("import { a as } from m", "expected a local name after 'as', found '}'"),
        ("import \"x\"", "expected a module name or '{', found string literal"),
        ("import m from 1", "expected a module: a string or a package path, found integer literal"),
        ("const x 1", "expected '=' and the value of the constant, found integer literal"),
        ("const x =", "expected an expression, found end of file"),
        ("const 1 = 2", "expected the name of the constant, found integer literal"),
        ("type pair = X", "expected the name of the type, found name 'pair'"),
        ("type A = List<B\n", "expected '>', found end of line"),
        ("type A = std.", "expected a type name after '.', found end of file"),
        ("42", "expected a declaration, found integer literal"),
        ("export boot(caps) {}", "'boot' and 'test' declarations are exported without 'export'; remove it"),
        ("const a = 1\nimport m", "imports come before the declarations of a module"),
    ])
    func syntaxErrors(text: String, error: String) {
        #expect(parse(text).errors.first == error)
    }

    @Test func oneErrorPerToken() {
        // The bad token is reported once, not by every rule that fails on it.
        #expect(parse("import { 1 + 2 } from m").errors.first == "expected a name to import, found integer literal")
        // A lexer error is not reported again by the parser.
        #expect(parse("const x = @").errors == ["unexpected character '@'"])
    }

    @Test func recoveryAtNextDeclaration() {
        // The unsupported declaration is skipped up to its closing brace,
        // and the constant after it parses.
        let (dump, errors) = parse("fn f() { g(1); h() }\nconst a = 1\n")
        #expect(errors == ["'fn' declarations are not supported by the parser yet"])
        #expect(dump.contains("Decl.const"))
        let (dump2, errors2) = parse("const x 1\nconst y = 2\n")
        #expect(errors2.count == 1)
        #expect(dump2.contains("name: y"))
    }

    @Test func errorsInImportListsRecover() {
        let (dump, errors) = parse("import { 1 } from m\nconst a = 1\n")
        #expect(errors == ["expected a name to import, found integer literal"])
        #expect(dump.contains("Decl.const"))
        // An error after the list skips only the rest of the import.
        let (dump2, errors2) = parse("import { a } fron m\nconst b = 1\n")
        #expect(errors2 == ["expected 'from', found name 'fron'"])
        #expect(dump2.contains("name: b"))
    }

    @Test func unmatchedBraceAtTopLevel() {
        // No block owns a `}` at the top level; each one is an error, and
        // the parse goes on.
        #expect(parse("}}}").errors == ["unmatched '}'", "unmatched '}'", "unmatched '}'"])
        #expect(parse("const a = 1 }\nconst b = 2\n").dump.contains("name: b"))
    }

    @Test func importAfterDeclarationIsStillParsed() {
        let (dump, _) = parse("const a = 1\nimport m\n")
        #expect(dump.contains("ImportDecl.package"))
    }
}
