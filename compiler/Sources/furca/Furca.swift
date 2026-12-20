import ArgumentParser
import Foundation
import FurcaDriver

/// The `furca` command.
@main
struct Furca: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "furca",
        abstract: "The Furca compiler for the uFork virtual machine.",
        version: "0.1.0",
        subcommands: [Compile.self]
    )

    /// Exit statuses: 0 success, 1 errors in the program, 2 errors in the
    /// command line.
    static func main() {
        do {
            var command = try parseAsRoot()
            try command.run()
        } catch let code as ExitCode {
            Foundation.exit(code.rawValue)
        } catch {
            let status = exitCode(for: error)
            if status == .success {
                // Help and version requests.
                print(fullMessage(for: error))
                Foundation.exit(0)
            }
            FileHandle.standardError.write(Data((fullMessage(for: error) + "\n").utf8))
            Foundation.exit(2)
        }
    }
}

extension Target: ExpressibleByArgument {}
extension BuildProfile: ExpressibleByArgument {}

struct Compile: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Compile one module to an object, <name>.o, in the output directory."
    )

    @Argument(help: "The source file, such as examples/hello.furca.")
    var file: String

    @Option(help: "The target, which chooses the word format: js, rust, fpga or os.")
    var target: Target?

    @Option(help: "The build profile: debug or release.")
    var profile: BuildProfile = .debug

    @Option(help: "The directory for the output files.")
    var output: String = "."

    @Flag(help: "Also write <name>.ir.json.")
    var emitIR = false

    @Option(help: "The name of the module; by default the file's path with '.' for '/'.")
    var module: String?

    @Option(name: .customShort("I"), help: "A directory of the import search path.")
    var searchPaths: [String] = []

    func run() throws {
        guard let target else {
            FileHandle.standardError.write(Data("error: a target is required: --target js|rust|fpga|os\n".utf8))
            throw ExitCode(2)
        }
        var options = CompileOptions(input: file, target: target)
        options.profile = profile
        options.outputDirectory = output
        options.emitIR = emitIR
        options.moduleName = module
        options.searchPaths = searchPaths
        let result = Driver.compile(options)
        if !result.diagnostics.isEmpty {
            FileHandle.standardError.write(Data(result.diagnostics.utf8))
        }
        if result.status != 0 { throw ExitCode(result.status) }
    }
}
