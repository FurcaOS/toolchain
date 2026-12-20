/// Modules, imports and exports (grammar §4.1), constants and type aliases
/// (§4.2).
extension Parser {
    /// `Module ::= ';'* ( ImportDecl ';'* )* ( TopItem ';'* )*`
    mutating func parseModule() -> Module {
        let id = makeID()
        var imports: [ImportDecl] = []
        var items: [TopItem] = []
        skipSemicolons()
        while !atEnd {
            let before = index
            if at(.rightBrace) {
                // No block is open at the top of a module.
                error("unmatched '}'", at: current.range)
                advance()
            } else if at(.import) {
                if !items.isEmpty {
                    error("imports come before the declarations of a module", at: current.range)
                }
                if let decl = parseImport() { imports.append(decl) }
            } else if let item = parseTopItem() {
                items.append(item)
            } else {
                synchronize()
            }
            skipSemicolons()
            // Every round takes at least one token, so that no error can
            // stop the parse from reaching the end.
            if index == before { advance() }
        }
        return Module(id: id, range: SourceRange(0, file.scalars.count), imports: imports, items: items)
    }

    // MARK: Imports

    /// `import std from "…"`, `import { a as b: T } from …` or
    /// `import collections.list`. After an error, it skips the rest of the
    /// import and returns `nil`.
    mutating func parseImport() -> ImportDecl? {
        let start = start
        let id = makeID()
        advance()  // 'import'
        let kind: ImportDecl.Kind
        if eat(.leftBrace) != nil {
            guard let items = parseImportItems() else {
                synchronize(openBrackets: 1)  // skip the `}` of the list too
                return nil
            }
            guard expect(.from) != nil, let ref = parseModuleRef() else {
                synchronize()
                return nil
            }
            kind = .items(items, from: ref)
        } else if at(.lowerId) && peek().kind == .keyword(.from) {
            let local = ident(advance())
            advance()  // 'from'
            guard let ref = parseModuleRef() else {
                synchronize()
                return nil
            }
            kind = .module(local: local, from: ref)
        } else {
            guard let path = parsePackagePath("a module name or '{'") else {
                synchronize()
                return nil
            }
            kind = .package(path)
        }
        return ImportDecl(id: id, range: range(from: start), kind: kind)
    }

    /// `ImportItem ( ',' ImportItem )* ','? '}'`, after the `{`.
    mutating func parseImportItems() -> [ImportItem]? {
        var items: [ImportItem] = []
        repeat {
            if at(.rightBrace) && !items.isEmpty { break }  // trailing comma
            guard let item = parseImportItem() else { return nil }
            items.append(item)
        } while eat(.comma) != nil
        return expect(.rightBrace) != nil ? items : nil
    }

    /// `Identifier ( 'as' Identifier )? TypeAnnotation?`
    mutating func parseImportItem() -> ImportItem? {
        let start = start
        let id = makeID()
        guard let name = parseIdentifier("a name to import") else { return nil }
        var alias: Ident? = nil
        if eat(.as) != nil {
            guard let local = parseIdentifier("a local name after 'as'") else { return nil }
            alias = local
        }
        let type = eat(.colon) != nil ? parseType() : nil
        return ImportItem(id: id, range: range(from: start), name: name, alias: alias, type: type)
    }

    /// `StringLiteral | PackagePath`
    mutating func parseModuleRef() -> ModuleRef? {
        if case .string(let scalars) = current.kind {
            let token = advance()
            var text = ""
            text.unicodeScalars.append(contentsOf: scalars)
            return .string(text, SourceRange(token.range))
        }
        return parsePackagePath("a module: a string or a package path").map(ModuleRef.package)
    }

    /// `LowerId ( '.' LowerId )*`
    mutating func parsePackagePath(_ what: String) -> PackagePath? {
        let start = start
        guard let first = parseLowerId(what) else { return nil }
        var segments = [first]
        while eat(.dot) != nil {
            guard let segment = parseLowerId("a module name after '.'") else { return nil }
            segments.append(segment)
        }
        return PackagePath(range: range(from: start), segments: segments)
    }

    // MARK: Declarations

    /// `'export'? Declaration | BootDecl | TestDecl`
    mutating func parseTopItem() -> TopItem? {
        let exportToken = eat(.export)
        if let exportToken, at(.boot) || at(.test) {
            error("'boot' and 'test' declarations are exported without 'export'; remove it",
                  at: exportToken.range)
        }
        guard let decl = parseDeclaration(topLevel: true) else { return nil }
        return TopItem(isExported: exportToken != nil, decl: decl)
    }

    /// A declaration; `boot` and `test` only at the top of a module.
    mutating func parseDeclaration(topLevel: Bool) -> Decl? {
        let start = start
        let id = makeID()
        let kind: Decl.Kind
        switch current.kind {
        case .keyword(.const):
            guard let decl = parseConst() else { return nil }
            kind = .const(decl)
        case .keyword(.type):
            guard let decl = parseTypeAlias() else { return nil }
            kind = .typeAlias(decl)
        case .keyword(.fn):
            guard let decl = parseFnDecl() else { return nil }
            kind = .fn(decl)
        case .keyword(.record):
            guard let decl = parseRecord() else { return nil }
            kind = .record(decl)
        case .keyword(.enum):
            guard let decl = parseEnum() else { return nil }
            kind = .enum(decl)
        case .keyword(.protocol):
            guard let decl = parseProtocol() else { return nil }
            kind = decl
        case .keyword(.actor):
            guard let decl = parseActor() else { return nil }
            kind = .actor(decl)
        case .keyword(.mixin):
            guard let decl = parseMixin() else { return nil }
            kind = .mixin(decl)
        case .keyword(let keyword) where Self.laterDeclarations.contains(keyword):
            // Parsed by the task group 16.
            error("'\(keyword.rawValue)' declarations are not supported by the parser yet", at: current.range)
            return nil
        default:
            errorExpected("a declaration")
            return nil
        }
        return Decl(id: id, range: range(from: start), kind: kind)
    }

    static let laterDeclarations: Set<Keyword> = [.boot, .test]

    /// `'const' ( LowerId | UpperId ) TypeAnnotation? '=' Expression`
    mutating func parseConst() -> ConstDecl? {
        advance()  // 'const'
        guard at(.lowerId) || at(.upperId) else {
            errorExpected("the name of the constant")
            return nil
        }
        let name = ident(advance())
        let type = eat(.colon) != nil ? parseType() : nil
        guard expect(.op(.assign), "'=' and the value of the constant") != nil else { return nil }
        return ConstDecl(name: name, type: type, value: parseExpression())
    }

    /// `'type' UpperId TypeParams? '=' Type`
    mutating func parseTypeAlias() -> TypeAliasDecl? {
        advance()  // 'type'
        guard let name = parseUpperId("the name of the type") else { return nil }
        let typeParams = parseTypeParamsIfPresent()
        guard expect(.op(.assign), "'=' and a type") != nil else { return nil }
        return TypeAliasDecl(name: name, typeParams: typeParams, type: parseType())
    }
}
