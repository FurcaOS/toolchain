import ArgumentParser
import FurcaDriver

/// The `furca` command. Subcommands such as `compile` arrive with task group 45.
@main
struct Furca: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "furca",
        abstract: "The Furca compiler for the uFork virtual machine.",
        version: "0.1.0"
    )
}
