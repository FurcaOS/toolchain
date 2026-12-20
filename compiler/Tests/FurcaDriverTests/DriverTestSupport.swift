import FurcaDriver
import FurcaIR
import FurcaSema
import FurcaSyntax
import UForkELF

/// Parses, checks and lowers `text`, which must have no errors.
func lowerModule(_ text: String, name: String = "t.furca", imports: [String: ImportedModule] = [:]) -> IRModule {
    let file = SourceFile(name: name, text: text)
    var diagnostics = DiagnosticEngine()
    let module = Parser.parse(file, diagnostics: &diagnostics)
    let model = Sema.analyze(module, file: file, imports: imports, diagnostics: &diagnostics)
    let errors = diagnostics.diagnostics.filter { $0.severity == .error }.map(\.message)
    precondition(errors.isEmpty, "\(errors)")
    return Lowering.lower(module, model: model, file: file)
}

/// The object of `text` as a parsed ELF file.
func object(_ text: String, module: String = "examples.hello", format: WordFormat = .word32,
            profile: BuildProfile = .debug, configure: (inout ObjectOptions) -> Void = { _ in }) throws -> ELFFile {
    var options = ObjectOptions(moduleName: module, format: format, profile: profile, source: text)
    configure(&options)
    return try ELFFile(bytes: ObjectWriter.write(lowerModule(text), options: options))
}

extension ELFFile {
    /// The relocations of `.rela<section>` as offset, symbol name or
    /// section name, type and addend.
    func relocationRows(of section: String) throws -> [(offset: UInt64, symbol: String, type: UInt32, addend: Int64)] {
        guard let rela = self.section(named: ".rela" + section) else { return [] }
        return try relocations(of: rela).map { r in
            let symbol = symbols[r.symbol]
            let name = symbol.type == ELF.sttSECTION ? sections[Int(symbol.sectionIndex)].name : symbol.name
            return (r.offset, name, r.type, r.addend)
        }
    }
}
