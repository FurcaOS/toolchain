// swift-tools-version: 6.0
//
// The Furca compiler: source text in, uFork IR and ELF objects out.
// See openspec/changes/add-swift-furca-compiler/design.md for the layout.

import PackageDescription

let package = Package(
    name: "FurcaCompiler",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .executable(name: "furca", targets: ["furca"]),
        .library(name: "FurcaDriver", targets: ["FurcaDriver"]),
        .library(name: "UForkELF", targets: ["UForkELF"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.5.0"),
        .package(url: "https://github.com/apple/swift-crypto.git", from: "3.0.0"),
    ],
    targets: [
        // Source text, lexer, parser, syntax tree, diagnostics.
        .target(name: "FurcaSyntax"),
        // Scopes, declarations, types, name resolution, rule checks, type checker.
        .target(name: "FurcaSema", dependencies: ["FurcaSyntax"]),
        // uFork IR model with symbolic extensions, lowering, IR JSON writer.
        .target(name: "FurcaIR", dependencies: ["FurcaSema", "FurcaSyntax"]),
        // Generic ELF writer and the uFork layer; independent of the front end,
        // so that the linker can depend on it alone.
        .target(name: "UForkELF"),
        // The pipeline, import search, reading and writing interfaces.
        .target(
            name: "FurcaDriver",
            dependencies: [
                "FurcaSyntax",
                "FurcaSema",
                "FurcaIR",
                "UForkELF",
                .product(name: "Crypto", package: "swift-crypto"),
            ]
        ),
        // The command-line tool.
        .executableTarget(
            name: "furca",
            dependencies: [
                "FurcaDriver",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]
        ),

        .testTarget(name: "FurcaSyntaxTests", dependencies: ["FurcaSyntax"]),
        .testTarget(name: "FurcaSemaTests", dependencies: ["FurcaSema"]),
        .testTarget(name: "FurcaIRTests", dependencies: ["FurcaIR"]),
        .testTarget(name: "UForkELFTests", dependencies: ["UForkELF"]),
        .testTarget(name: "FurcaDriverTests", dependencies: ["FurcaDriver"]),
    ],
    swiftLanguageModes: [.v6]
)
