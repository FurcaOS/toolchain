@testable import FurcaSyntax
import Testing

/// Builds the tree of object format §10.1 by hand:
///
///     import { debug_key: Fixnum } from "https://ufork.org/lib/dev.asm"
///
///     boot(caps) {
///         let debug is Actor = caps[debug_key]
///         send #hello to debug
///     }
func helloTree() -> Module {
    var ids = NodeIDGenerator()
    func r(_ a: Int, _ b: Int) -> SourceRange { SourceRange(a, b) }
    func named(_ name: String, _ a: Int, _ b: Int) -> TypeExpr {
        TypeExpr(id: ids.make(), range: r(a, b),
                 kind: .named(NamedType(id: ids.make(), range: r(a, b), name: Ident(name, r(a, b)))))
    }
    func name(_ text: String, _ a: Int, _ b: Int) -> Expr {
        Expr(id: ids.make(), range: r(a, b), kind: .name(Ident(text, r(a, b))))
    }

    let item = ImportItem(id: ids.make(), range: r(9, 26), name: Ident("debug_key", r(9, 18)),
                          alias: nil, type: named("Fixnum", 20, 26))
    let importDecl = ImportDecl(
        id: ids.make(), range: r(0, 65),
        kind: .items([item], from: .string("https://ufork.org/lib/dev.asm", r(34, 65))))

    let letStmt = Stmt(id: ids.make(), range: r(84, 120), kind: .let(
        Pattern(id: ids.make(), range: r(88, 102), kind: .typed(
            Pattern(id: ids.make(), range: r(88, 93), kind: .binding(Ident("debug", r(88, 93)))),
            named("Actor", 97, 102))),
        type: nil,
        value: Expr(id: ids.make(), range: r(105, 120),
                    kind: .index(name("caps", 105, 109), name("debug_key", 110, 119)))))
    let sendStmt = Stmt(id: ids.make(), range: r(125, 145), kind: .send(
        message: Expr(id: ids.make(), range: r(130, 136), kind: .literal(.symbol("hello"))),
        to: name("debug", 140, 145), via: nil))
    let boot = Decl(id: ids.make(), range: r(67, 147), kind: .boot(BootDecl(
        parameter: Pattern(id: ids.make(), range: r(72, 76), kind: .binding(Ident("caps", r(72, 76)))),
        body: Block(id: ids.make(), range: r(78, 147), statements: [letStmt, sendStmt]))))

    return Module(id: ids.make(), range: r(0, 148), imports: [importDecl],
                  items: [TopItem(isExported: false, decl: boot)])
}

@Suite("Syntax tree dump")
struct ASTDumperTests {
    @Test func handBuiltHelloTree() {
        #expect(ASTDumper.dump(helloTree()) == """
            Module 0..<148
              imports:
                - ImportDecl.items 0..<65
                  - ImportItem 9..<26
                    name: debug_key @9..<18
                    type: TypeExpr.named 20..<26
                      NamedType 20..<26
                        name: Fixnum @20..<26
                  from: string "https://ufork.org/lib/dev.asm" 34..<65
              items:
                - TopItem
                  decl: Decl.boot 67..<147
                    parameter: Pattern.binding 72..<76 caps
                    body: Block 78..<147
                      statements:
                        - Stmt.let 84..<120
                          Pattern.typed 88..<102
                            Pattern.binding 88..<93 debug
                            TypeExpr.named 97..<102
                              NamedType 97..<102
                                name: Actor @97..<102
                          value: Expr.index 105..<120
                            Expr.name 105..<109 caps
                            Expr.name 110..<119 debug_key
                        - Stmt.send 125..<145
                          message: Expr.literal 130..<136 #hello
                          to: Expr.name 140..<145 debug

            """)
    }

    @Test func literals() {
        var ids = NodeIDGenerator()
        func dump(_ literal: Literal) -> String {
            ASTDumper.dump(Pattern(id: ids.make(), range: SourceRange(0, 1), kind: .literal(literal)))
        }
        #expect(dump(.integer(17, negative: true)) == "Pattern.literal 0..<1 -17\n")
        #expect(dump(.integer(0, negative: false)) == "Pattern.literal 0..<1 0\n")
        #expect(dump(.character("\n")) == "Pattern.literal 0..<1 '\\n'\n")
        #expect(dump(.string(["h", "é"])) == "Pattern.literal 0..<1 \"h\\u{00E9}\"\n")
        #expect(dump(.bool(true)) == "Pattern.literal 0..<1 true\n")
        #expect(dump(.nil) == "Pattern.literal 0..<1 nil\n")
        #expect(dump(.undef) == "Pattern.literal 0..<1 undef\n")
    }

    @Test func operatorsAndFlags() {
        var ids = NodeIDGenerator()
        let x = Expr(id: ids.make(), range: SourceRange(0, 1), kind: .name(Ident("x", SourceRange(0, 1))))
        let one = Expr(id: ids.make(), range: SourceRange(4, 5), kind: .literal(.integer(1, negative: false)))
        let sum = Expr(id: ids.make(), range: SourceRange(0, 5), kind: .binary(.plus, x, one))
        #expect(ASTDumper.dump(sum) == """
            Expr.binary 0..<5
              '+'
              Expr.name 0..<1 x
              Expr.literal 4..<5 1

            """)
        let assign = Stmt(id: ids.make(), range: SourceRange(0, 6),
                          kind: .assign(target: Ident("x", SourceRange(0, 1)), op: .plusAssign, value: one))
        #expect(ASTDumper.dump(assign) == """
            Stmt.assign 0..<6
              target: x @0..<1
              op: '+='
              value: Expr.literal 4..<5 1

            """)
        let create = Expr(id: ids.make(), range: SourceRange(0, 8), kind: .unary(.create, x))
        #expect(ASTDumper.dump(create).hasPrefix("Expr.unary 0..<8\n  'create'\n"))
    }

    @Test func omitsNilEmptyAndFalse() {
        var ids = NodeIDGenerator()
        let param = Param(id: ids.make(), range: SourceRange(0, 9), binding: .var,
                          name: Ident("count", SourceRange(4, 9)), type: nil, defaultValue: nil)
        let actor = Decl(id: ids.make(), range: SourceRange(0, 30), kind: .actor(ActorDecl(
            name: Ident("Counter", SourceRange(6, 13)), typeParams: [], stateParams: [param],
            conformances: [], mixins: [], body: ActorBody(range: SourceRange(25, 30), members: []))))
        #expect(ASTDumper.dump(TopItem(isExported: true, decl: actor)) == """
            TopItem
              isExported: true
              decl: Decl.actor 0..<30
                name: Counter @6..<13
                stateParams:
                  - Param 0..<9
                    binding: var
                    name: count @4..<9
                body: ActorBody 25..<30

            """)
        #expect(!ASTDumper.dump(TopItem(isExported: false, decl: actor)).contains("isExported"))
    }

    @Test func idsAreSequential() {
        var ids = NodeIDGenerator()
        #expect([ids.make(), ids.make(), ids.make()] == [NodeID(0), NodeID(1), NodeID(2)])
        #expect(NodeID(0) < NodeID(1))
    }

    @Test func rangeThrough() {
        #expect(SourceRange(3, 5).through(SourceRange(8, 12)) == SourceRange(3, 12))
        #expect(SourceRange(4..<9).range == 4..<9)
    }

    @Test func treeIsSendable() async {
        // The tree crosses concurrency domains, as the driver compiles
        // modules in parallel.
        let tree = helloTree()
        let dumped = await Task.detached { ASTDumper.dump(tree) }.value
        #expect(dumped == ASTDumper.dump(helloTree()))
    }
}
