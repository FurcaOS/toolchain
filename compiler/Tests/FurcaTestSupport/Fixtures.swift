import Foundation

/// A Furca source file from `Tests/Fixtures`: an example of the specifications.
public struct Fixture: Sendable, Hashable, CustomStringConvertible {
    /// The module path, such as `examples.fib`; also the file path below
    /// `Tests/Fixtures`, with `/` for `.` and the extension `.furca`.
    public let module: String

    /// The section of the specification that the example comes from.
    public let section: String

    public init(_ module: String, section: String) {
        self.module = module
        self.section = section
    }

    /// The location of the file.
    public var url: URL {
        Fixtures.directory.appendingPathComponent(
            module.replacingOccurrences(of: ".", with: "/") + ".furca")
    }

    /// The raw bytes of the file, for tests of the UTF-8 decoding.
    public func bytes() throws -> [UInt8] {
        [UInt8](try Data(contentsOf: url))
    }

    /// The text of the file, which must be valid UTF-8.
    public func text() throws -> String {
        guard let text = String(bytes: try bytes(), encoding: .utf8) else {
            throw FixtureError.invalidUTF8(module)
        }
        return text
    }

    public var description: String { "\(module) (\(section))" }
}

public enum FixtureError: Error, Equatable {
    case unknown(String)
    case invalidUTF8(String)
}

/// The fixtures of the test suite.
public enum Fixtures {
    /// `Tests/Fixtures`, found from this source file, so that the tests need
    /// no resource bundle and run the same on macOS and Linux.
    public static let directory: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // FurcaTestSupport
        .deletingLastPathComponent()  // Tests
        .appendingPathComponent("Fixtures", isDirectory: true)

    /// The examples of grammar §8, in the order of the grammar.
    public static let grammarExamples: [Fixture] = [
        Fixture("examples.fib", section: "grammar §8.1"),
        Fixture("examples.storage_cell", section: "grammar §8.2"),
        Fixture("examples.program", section: "grammar §8.3"),
        Fixture("examples.shapes", section: "grammar §8.4"),
        Fixture("examples.counter", section: "grammar §8.5"),
        Fixture("examples.tests", section: "grammar §8.6"),
        Fixture("examples.blinker", section: "grammar §8.7"),
        Fixture("std.build", section: "grammar §8.8"),
        Fixture("package", section: "grammar §8.8"),
    ]

    /// The example of object format §10.1, which the golden tests compile.
    public static let hello = Fixture("examples.hello", section: "object format §10.1")

    /// Every fixture.
    public static let all: [Fixture] = grammarExamples + [hello]

    /// The fixture of a module.
    public static func named(_ module: String) throws -> Fixture {
        guard let fixture = all.first(where: { $0.module == module }) else {
            throw FixtureError.unknown(module)
        }
        return fixture
    }

    /// The module paths of the `.furca` files in `directory`, sorted, to
    /// check that `all` lists every file.
    public static func modulesOnDisk() throws -> [String] {
        let base = directory.standardizedFileURL.path
        guard let walker = FileManager.default.enumerator(atPath: base) else {
            return []
        }
        var modules: [String] = []
        while let relative = walker.nextObject() as? String {
            guard relative.hasSuffix(".furca") else { continue }
            modules.append(
                String(relative.dropLast(".furca".count))
                    .replacingOccurrences(of: "/", with: "."))
        }
        return modules.sorted()
    }
}
