import Foundation
import FurcaSema
import FurcaSyntax
import FurcaTestSupport
import Testing
@testable import FurcaIR

@Suite("IR JSON")
struct IRJSONTests {
    private func json(_ text: String) throws -> (text: String, object: [String: Any]) {
        let (module, errors) = lower(text)
        #expect(errors.isEmpty, "\(errors)")
        let output = IRJSONWriter(module: module).write()
        let object = try JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any]
        return (output, try #require(object))
    }

    /// Every instruction object in a JSON tree.
    private func instructions(in value: Any) -> [[String: Any]] {
        if let object = value as? [String: Any] {
            let own = object["kind"] as? String == "instr" ? [object] : []
            return own + object.values.flatMap(instructions(in:))
        }
        if let array = value as? [Any] { return array.flatMap(instructions(in:)) }
        return []
    }

    @Test("the document has the uFork shape and states the Furca placement")
    func documentShape() throws {
        let (text, object) = try json(try Fixtures.hello.text())
        #expect(text.hasPrefix("{\n  \"lang\": \"uFork\",\n  \"ast\": {\n    \"kind\": \"module\""))
        #expect(object["lang"] as? String == "uFork")
        let ast = try #require(object["ast"] as? [String: Any])
        #expect((ast["export"] as? [String])?.contains("boot") == true)
        let furca = try #require(object["furca"] as? [String: Any])
        #expect(furca["tags"] != nil && furca["atoms"] != nil)
    }

    @Test("every instruction has a debug range inside the source")
    func debugRanges() throws {
        let source = try Fixtures.hello.text()
        let count = source.unicodeScalars.count
        let (_, object) = try json(source)
        let all = instructions(in: object)
        #expect(!all.isEmpty)
        for instr in all {
            let debug = try #require(instr["debug"] as? [String: Any], "\(instr["op"] ?? "?") has no debug")
            #expect(debug["kind"] as? String == "debug")
            #expect(debug["src"] as? String == "t.furca")
            let start = try #require(debug["start"] as? Int)
            let end = try #require(debug["end"] as? Int)
            #expect(0 <= start && start <= end && end <= count)
        }
    }

    @Test("a send's debug range covers the send expression")
    func sendRange() throws {
        let source = "actor A { on tell(v: Fixnum) { } }\nactor B(a: A) { on go() { send a.tell(5) } }"
        let (_, object) = try json(source)
        let send = try #require(instructions(in: object).first { $0["op"] as? String == "actor" && $0["imm"] as? String == "send" })
        let debug = try #require(send["debug"] as? [String: Any])
        let start = try #require(debug["start"] as? Int), end = try #require(debug["end"] as? Int)
        let scalars = Array(source.unicodeScalars)
        let covered = String(String.UnicodeScalarView(scalars[start..<end]))
        #expect(covered == "send a.tell(5)")
    }

    @Test("two compilations write the same bytes")
    func deterministic() throws {
        let imports = try fixtureImports()
        for fixture in Fixtures.all {
            let text = try fixture.text()
            let writes = (0..<2).map { _ in
                let file = SourceFile(name: fixture.module, text: text)
                var diagnostics = DiagnosticEngine()
                let module = Parser.parse(file, diagnostics: &diagnostics)
                let model = Sema.analyze(module, file: file, imports: imports, diagnostics: &diagnostics)
                return IRJSONWriter(module: Lowering.lower(module, model: model, file: file)).write()
            }
            #expect(writes[0] == writes[1], "\(fixture.module)")
            #expect((try? JSONSerialization.jsonObject(with: Data(writes[0].utf8))) != nil, "\(fixture.module) is not JSON")
        }
    }

    @Test("tags are placed from 0 upward and 'at' fixes a block")
    func tagPlacement() throws {
        let source = """
        protocol A { on a(); on b() }
        protocol B at -1 { on c() }
        protocol C { on d() }
        """
        let (_, object) = try json(source)
        let blocks = try #require((object["furca"] as? [String: Any])?["blocks"] as? [String: Int])
        #expect(blocks["A#tags"] == 0)
        #expect(blocks["B#tags"] == -1)
        #expect(blocks["C#tags"] == 2)
    }

    @Test("atoms become private symbol definitions")
    func atoms() throws {
        let (_, object) = try json("boot(caps) { assert 1 == 2 }")
        let define = try #require((object["ast"] as? [String: Any])?["define"] as? [String: Any])
        let symbolType = try #require(define["#:symbol_t"] as? [String: Any])
        #expect(symbolType["arity"] as? Int == 1)
        let assertAtom = try #require(define["#assert"] as? [String: Any])
        #expect(assertAtom["kind"] as? String == "quad")
    }

    @Test("uFork's JavaScript loader accepts the IR", .enabled(if: ProcessInfo.processInfo.environment["UFORK_SRC"] != nil))
    func uforkLoader() throws {
        let root = try #require(ProcessInfo.processInfo.environment["UFORK_SRC"])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("furca-ir-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (module, errors) = lower(try Fixtures.hello.text())
        #expect(errors.isEmpty)
        let irPath = directory.appendingPathComponent("hello.ir.json")
        try IRJSONWriter(module: module).write().write(to: irPath, atomically: true, encoding: .utf8)
        // The loader is uFork's `vm/js/ufork.js`; `h_load` turns IR into a
        // module. Imports resolve to empty modules, which is enough to see
        // that the document itself is accepted.
        let script = """
        import ufork from "\(root)/vm/js/ufork.js";
        import fs from "node:fs";
        const ir = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
        const core = ufork.make_core({ wasm_url: undefined, import_map: {} });
        if (typeof core.h_load !== "function") { console.error("no h_load"); process.exit(2); }
        const imports = Object.fromEntries(Object.keys(ir.ast.import).map((k) => [k, {}]));
        core.h_load("hello.furca", ir, imports);
        """
        let scriptPath = directory.appendingPathComponent("load.mjs")
        try script.write(to: scriptPath, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["node", scriptPath.path, irPath.path]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }
}
