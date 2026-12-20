import FurcaSyntax

/// Prints source text canonically: its tokens, separated by one space, or
/// by one line break where the source breaks the line, so that comments,
/// indentation and blank lines do not change it.
struct CanonicalText {
    let file: SourceFile
    let tokens: [Token]

    init(file: SourceFile) {
        self.file = file
        var diagnostics = DiagnosticEngine()
        tokens = Lexer.tokenize(file, diagnostics: &diagnostics).filter { $0.kind != .endOfFile }
    }

    /// The tokens that start inside `range`, without those that start inside
    /// one of `omitting`.
    func print(_ range: SourceRange, omitting: [Range<Int>] = []) -> String {
        var out = ""
        var first = true
        for token in tokens where token.range.lowerBound >= range.start && token.range.lowerBound < range.end {
            if omitting.contains(where: { $0.contains(token.range.lowerBound) }) { continue }
            if !first { out += token.followsLineBreak ? "\n" : " " }
            out += file.text(token.range)
            first = false
        }
        return out
    }

    /// The start of the token before the one at `offset`, when it is `kind`.
    func start(ofTokenBefore offset: Int, if kind: TokenKind) -> Int? {
        guard let index = tokens.firstIndex(where: { $0.range.lowerBound >= offset }), index > 0,
              tokens[index - 1].kind == kind else { return nil }
        return tokens[index - 1].range.lowerBound
    }
}

extension ModuleRef {
    /// The name of the module, as in symbol names (object format §5.2).
    public var moduleName: String {
        switch self {
        case .string(let src, _): src
        case .package(let path): path.segments.map(\.name).joined(separator: ".")
        }
    }

    public var isSrc: Bool {
        if case .string = self { return true }
        return false
    }
}

extension ObjectOptions {
    /// The imported names to which an import item gives a type, as symbol
    /// and type in canonical Furca syntax (object format §5.6).
    public static func typedImports(of module: Module, file: SourceFile) -> [(symbol: String, type: String)] {
        let canonical = CanonicalText(file: file)
        var result: [(symbol: String, type: String)] = []
        for decl in module.imports {
            guard case .items(let items, let from) = decl.kind else { continue }
            for item in items {
                guard let type = item.type else { continue }
                result.append(("\(from.moduleName)::\(item.name.name)", canonical.print(type.range)))
            }
        }
        return result
    }
}
