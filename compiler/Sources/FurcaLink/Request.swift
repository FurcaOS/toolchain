/// A link request (furca-linker spec, "Link request"): UTF-8 text with one
/// directive per line, `#` starting a comment, ending with the line `end`
/// or the end of the text.
public struct LinkRequest: Equatable, Sendable {
    public enum Kind: String, Sendable, CaseIterable { case image, program, library }
    public enum Target: String, Sendable, CaseIterable { case js, rust, fpga, os }
    public enum Profile: String, Sendable, CaseIterable { case debug, release }

    public var output: String
    public var kind: Kind
    public var target: Target
    public var profile: Profile = .debug
    /// The module whose `boot` is the root of an image or a program.
    public var root: String?
    /// The modules of a library.
    public var modules: [String] = []
    public var search: [String] = []
    public var libraries: [String] = []
    /// The keys of `NT_FURCA_DEVICES`.
    public var devices: [Int32] = []
    /// The ROM capacity in quads; nil for a ROM of any size.
    public var rom: UInt32?
    public var map: String?

    public init(output: String, kind: Kind, target: Target) {
        self.output = output
        self.kind = kind
        self.target = target
    }

    /// Parses a request; every error names its line as `request:N:`.
    public static func parse(_ text: String) throws(LinkErrors) -> LinkRequest {
        var errors: [LinkError] = []
        var seen: [String: Int] = [:]
        var output: String?, kind: Kind?, target: Target?, profile: Profile?
        var root: String?, modules: [String] = [], search: [String] = [], libraries: [String] = []
        var devices: [Int32]?, rom: UInt32?, map: String?

        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        var endLine: Int?
        scan: for (index, raw) in lines.enumerated() {
            let number = index + 1
            func fail(_ message: String) { errors.append(LinkError("request:\(number): \(message)")) }
            var line = Substring(raw)
            if let hash = line.firstIndex(of: "#") { line = line[..<hash] }
            let words = line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\r" }).map(String.init)
            guard let directive = words.first else { continue }
            let values = Array(words.dropFirst())

            let repeatable = ["module", "search", "library"]
            if !repeatable.contains(directive) {
                if let first = seen[directive] {
                    fail("'\(directive)' was already given on line \(first)")
                    continue
                }
                seen[directive] = number
            }
            func one() -> String? {
                guard values.count == 1 else {
                    fail("'\(directive)' takes one value, not \(values.count)")
                    return nil
                }
                return values[0]
            }
            func choice<T: RawRepresentable & CaseIterable>(_: T.Type) -> T? where T.RawValue == String {
                guard let v = one() else { return nil }
                guard let c = T(rawValue: v) else {
                    let allowed = T.allCases.map(\.rawValue).joined(separator: ", ")
                    fail("'\(v)' is not a \(directive): \(allowed)")
                    return nil
                }
                return c
            }

            switch directive {
            case "end":
                // The Furca linker cannot see the end of its standard input,
                // so link/furca-link ends the request with this line.
                if !values.isEmpty { fail("'end' takes no value") }
                endLine = number
                break scan
            case "output": output = one()
            case "kind": kind = choice(Kind.self)
            case "target": target = choice(Target.self)
            case "profile": profile = choice(Profile.self)
            case "root": root = one()
            case "module": if let m = one() { modules.append(m) }
            case "search": if let d = one() { search.append(d) }
            case "library": if let l = one() { libraries.append(l) }
            case "map": map = one()
            case "devices":
                var keys: [Int32] = []
                for v in values {
                    guard let k = Int32(v) else {
                        fail("'\(v)' is not a device key")
                        continue
                    }
                    keys.append(k)
                }
                devices = keys
            case "rom":
                guard let v = one() else { break }
                guard let n = UInt32(v), n > 16 else {
                    fail("'\(v)' is not a ROM capacity in quads above 16")
                    break
                }
                rom = n
            default:
                fail("unknown directive '\(directive)'")
            }
        }

        // Missing directives are reported at the last line of the request.
        let end = endLine ?? max(1, text.hasSuffix("\n") ? lines.count - 1 : lines.count)
        for (name, value) in [("output", output as Any?), ("kind", kind), ("target", target)] where value == nil {
            if seen[name] == nil { errors.append(LinkError("request:\(end): missing directive '\(name)'")) }
        }
        if let kind, kind != .library, root == nil, seen["root"] == nil {
            errors.append(LinkError("request:\(end): missing directive 'root'"))
        }
        if kind == .library, modules.isEmpty {
            errors.append(LinkError("request:\(end): a library needs at least one 'module'"))
        }
        if kind == .library, let line = seen["root"] {
            errors.append(LinkError("request:\(line): a library has no 'root'"))
        }
        guard errors.isEmpty, let output, let kind, let target else { throw LinkErrors(errors) }

        var request = LinkRequest(output: output, kind: kind, target: target)
        request.profile = profile ?? .debug
        request.root = root
        request.modules = modules
        request.search = search
        request.libraries = libraries
        request.devices = devices ?? []
        request.rom = rom
        request.map = map
        return request
    }
}
