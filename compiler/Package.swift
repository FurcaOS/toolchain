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
        .library(name: "FurcaLink", targets: ["FurcaLink"]),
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
        // The stage-0 linker: static images for 64-bit words (object format §6, §7).
        .target(
            name: "FurcaLink",
            dependencies: [
                "UForkELF",
                .product(name: "Crypto", package: "swift-crypto"),
            ]
        ),
        // The command-line tool.
        .executableTarget(
            name: "furca",
            dependencies: [
                "FurcaDriver",
                "FurcaLink",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]
        ),

        // Loads the examples of the specifications from Tests/Fixtures.
        .target(name: "FurcaTestSupport", path: "Tests/FurcaTestSupport"),

        .testTarget(name: "FurcaSyntaxTests", dependencies: ["FurcaSyntax", "FurcaTestSupport"]),
        .testTarget(name: "FurcaSemaTests", dependencies: ["FurcaSema", "FurcaTestSupport"]),
        .testTarget(name: "FurcaIRTests", dependencies: ["FurcaIR", "FurcaTestSupport"]),
        .testTarget(name: "UForkELFTests", dependencies: ["UForkELF"]),
        .testTarget(name: "FurcaDriverTests", dependencies: ["FurcaDriver", "FurcaTestSupport"]),
        .testTarget(name: "FurcaLinkTests", dependencies: ["FurcaLink", "FurcaDriver", "UForkELF"]),
        // The oracle of the Furca compiler in compile/: stage fixtures and error expectations.
        .testTarget(name: "FurcaCompileFixtureTests",
                    dependencies: ["FurcaDriver", "FurcaIR", "FurcaSema", "FurcaSyntax"]),
    ],
    swiftLanguageModes: [.v6]
)
