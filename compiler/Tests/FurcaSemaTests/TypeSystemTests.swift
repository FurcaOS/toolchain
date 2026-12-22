import FurcaSyntax
import Testing
@testable import FurcaSema

@Suite("Semantic analysis: type model")
struct TypeSystemTests {
    let types: TypeSystem
    let model: SemanticModel

    init() {
        let text = """
            protocol HasArea { fn area() -> Fixnum }
            protocol Named { fn name() -> String }
            protocol Shape2: HasArea { }
            enum Shape: HasArea { case Circle(r: Fixnum)\n fn area() -> Fixnum = 3 }
            record Square(side: Fixnum): Shape2, Named {
                fn area() -> Fixnum = side * side
                fn name() -> String = "square"
            }
            record Plain(x: Fixnum)
            record Box<T>(value: T)
            protocol Store<T> { on get() -> T }
            actor Cell(var value: Fixnum): Store<Fixnum> { on get() -> Fixnum { value } }
            actor Running { on pause() { } }
            actor Paused: Running { on pause() { } }
            fn sized<T: HasArea>(x: T) = x
            type Pairs<K> = [(K, Fixnum)]
            """
        let (model, errors) = analyze(text)
        precondition(errors == [], "\(errors)")
        self.model = model
        self.types = TypeSystem(model: model, file: SourceFile(name: "t.furca", text: text))
    }

    func t(_ name: String, _ args: FType...) -> FType {
        .nominal(model.topLevel[name]![0], args)
    }

    @Test("Nominal subtyping goes through declared conformances only (rule 21)")
    func nominal() {
        #expect(types.isSubtype(t("Shape"), t("HasArea")))
        #expect(types.isSubtype(t("Square"), t("HasArea")))  // through Shape2
        #expect(types.isSubtype(t("Square"), t("Named")))
        #expect(!types.isSubtype(t("Plain"), t("HasArea")))
        #expect(!types.isSubtype(t("HasArea"), t("Shape")))
        #expect(types.isSubtype(t("Paused"), t("Running")))
        #expect(!types.isSubtype(t("Running"), t("Paused")))
        #expect(types.isSubtype(t("Cell"), t("Store", .fixnum)))
        #expect(!types.isSubtype(t("Cell"), t("Store", .bool)))
    }

    @Test("Capabilities are actors; every type is an Any")
    func topTypes() {
        #expect(types.isSubtype(t("Cell"), .actor))
        #expect(types.isSubtype(t("HasArea"), .actor))
        #expect(!types.isSubtype(t("Square"), .actor))
        #expect(types.isSubtype(.requestor(.fixnum, .bool), .actor))
        for type: FType in [.fixnum, t("Square"), .list(.bool), .function([], .undef)] {
            #expect(types.isSubtype(type, .any))
        }
        #expect(!types.isSubtype(.any, .fixnum))
    }

    @Test("T and Undef are subtypes of T?")
    func optionals() {
        #expect(types.isSubtype(.fixnum, .optional(.fixnum)))
        #expect(types.isSubtype(.undef, .optional(.fixnum)))
        #expect(types.isSubtype(.optional(t("Shape")), .optional(t("HasArea"))))
        #expect(!types.isSubtype(.optional(.fixnum), .fixnum))
        #expect(!types.isSubtype(.undef, .fixnum))
        #expect(FType.optionalOf(.optional(.fixnum)) == .optional(.fixnum))
    }

    @Test("Lists, tuples, pairs, optionals, behaviors and dict values are covariant")
    func covariance() {
        #expect(types.isSubtype(.list(t("Shape")), .list(t("HasArea"))))
        #expect(types.isSubtype(.tuple([t("Shape"), .fixnum]), .tuple([t("HasArea"), .any])))
        #expect(types.isSubtype(.pair(t("Shape"), .fixnum), .pair(t("HasArea"), .fixnum)))
        #expect(types.isSubtype(.tuple([.fixnum, .bool, .symbol]), .pair(.fixnum, .tuple([.bool, .symbol]))))
        #expect(types.isSubtype(.behavior(t("Paused")), .behavior(t("Running"))))
        #expect(types.isSubtype(.dict(.symbol, t("Shape")), .dict(.symbol, t("HasArea"))))
        #expect(!types.isSubtype(.list(t("HasArea")), .list(t("Shape"))))
    }

    @Test("Dict keys and declared generic types are invariant")
    func invariance() {
        #expect(!types.isSubtype(.dict(t("Shape"), .fixnum), .dict(t("HasArea"), .fixnum)))
        #expect(!types.isSubtype(t("Box", t("Shape")), t("Box", t("HasArea"))))
        #expect(types.isSubtype(t("Box", .fixnum), t("Box", .fixnum)))
    }

    @Test("Function types are contravariant in parameters and covariant in results")
    func functions() {
        let takesArea = FType.function([t("HasArea")], t("Shape"))
        let takesShape = FType.function([t("Shape")], t("HasArea"))
        #expect(types.isSubtype(takesArea, takesShape))
        #expect(!types.isSubtype(takesShape, takesArea))
        #expect(types.isSubtype(.requestor(t("HasArea"), t("Shape")), .requestor(t("Shape"), t("HasArea"))))
        #expect(!types.isSubtype(.service(t("Shape"), .fixnum), .service(t("HasArea"), .fixnum)))
    }

    @Test("A type parameter is a subtype of its bounds")
    func typeParameters() {
        let sized = model.topLevel["sized"]![0]
        let param = types.typeParams(of: sized)[0]
        #expect(types.isSubtype(.typeParam(param), t("HasArea")))
        #expect(types.isSubtype(.typeParam(param), .any))
        #expect(!types.isSubtype(.typeParam(param), t("Named")))
        #expect(!types.isSubtype(t("Shape"), .typeParam(param)))
    }

    @Test("Type expressions convert to types; aliases are expanded")
    func conversion() {
        let (dump, _) = (types.describe(.list(.tuple([t("Shape"), .optional(.fixnum)]))), 0)
        #expect(dump == "[(Shape, Fixnum?)]")
        #expect(types.describe(.list(.fixnum)) == "[Fixnum]")
        #expect(types.describe(.dict(.symbol, .function([.fixnum], .bool))) == "[Symbol: fn(Fixnum) -> Bool]")
        let text = "record Shape(x: Fixnum)\ntype Pairs<K> = [(K, Fixnum)]\ntype A = Pairs<Bool>\ntype B = Char\ntype C = List<Fixnum, Bool>\ntype D = Behavior\ntype E = (fn() -> Shape)?"
        let (model, errors) = analyze(text)
        #expect(errors == ["'List' takes 1 type argument, not 2"])
        let types = TypeSystem(model: model, file: SourceFile(name: "t.furca", text: text))
        func alias(_ name: String) -> (FType, [String]) {
            guard case .decl(let decl) = model[model.topLevel[name]![0]].decl,
                  case .typeAlias(let alias) = decl.kind else { return (.error, []) }
            var messages: [String] = []
            let type = types.type(of: alias.type) { message, _ in messages.append(message) }
            return (type, messages)
        }
        #expect(alias("A").0 == .list(.tuple([.bool, .fixnum])))
        #expect(alias("B").0 == .fixnum)
        #expect(alias("C").1 == ["'List' takes 1 type argument, not 2"])
        #expect(alias("D").0 == .behavior(.actor))
        #expect(types.describe(alias("E").0) == "(fn() -> Shape)?")
    }

    @Test("Join gives the closest common supertype")
    func join() {
        #expect(types.join(t("Shape"), t("Square")) == t("HasArea"))
        #expect(types.join(.fixnum, .undef) == .optional(.fixnum))
        #expect(types.join(t("Cell"), t("Running")) == .actor)
        #expect(types.join(.fixnum, .bool) == .any)
        #expect(types.join(.never, .fixnum) == .fixnum)
        // Tuples join element by element.
        #expect(types.join(.tuple([.undef, .bool]), .tuple([.fixnum, .bool])) == .tuple([.optional(.fixnum), .bool]))
        #expect(types.join(.tuple([.fixnum]), .tuple([.fixnum, .bool])) == .any)
    }
}
