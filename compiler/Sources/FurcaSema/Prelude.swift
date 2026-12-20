/// The predefined names of grammar §4.10, which every module sees in the
/// scope outside its own.
enum Prelude {
    static func install(into model: inout SemanticModel) -> [String: SymbolID] {
        var names: [String: SymbolID] = [:]
        for builtin in BuiltinType.allCases {
            let id = model.add(name: builtin.rawValue, kind: .builtinType(builtin), range: nil, decl: nil)
            names[builtin.rawValue] = id
        }
        model.prelude = names
        return names
    }
}
