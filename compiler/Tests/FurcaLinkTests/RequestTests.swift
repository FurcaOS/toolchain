import Testing
@testable import FurcaLink

@Suite("link request")
struct RequestTests {
    private func errors(_ text: String) -> [String] {
        do {
            _ = try LinkRequest.parse(text)
            return []
        } catch {
            return error.errors.map(\.message)
        }
    }

    @Test("a minimal request takes the defaults")
    func minimal() throws {
        let r = try LinkRequest.parse("""
            output hello.elf
            kind image
            target os
            root examples.hello
            search build

            """)
        #expect(r.output == "hello.elf")
        #expect(r.kind == .image)
        #expect(r.target == .os)
        #expect(r.profile == .debug)
        #expect(r.root == "examples.hello")
        #expect(r.search == ["build"])
        #expect(r.devices.isEmpty)
        #expect(r.rom == nil)
        #expect(r.map == nil)
    }

    @Test("every directive, comments and repetition")
    func full() throws {
        let r = try LinkRequest.parse("""
            # The linker itself.
            output link.elf   # the image
            kind image
            target os
            profile release
            root furca.link.main
            search build
            search lib
            devices 0 3 4 103
            rom 1048576
            map link.map
            """)
        #expect(r.profile == .release)
        #expect(r.search == ["build", "lib"])
        #expect(r.devices == [0, 3, 4, 103])
        #expect(r.rom == 1_048_576)
        #expect(r.map == "link.map")
    }

    @Test("a library lists modules and has no root")
    func library() throws {
        let r = try LinkRequest.parse("output cell.so\nkind library\ntarget os\nmodule examples.cell\nmodule examples.util\n")
        #expect(r.modules == ["examples.cell", "examples.util"])
        #expect(errors("output a\nkind library\ntarget os\n") == ["request:3: a library needs at least one 'module'"])
        #expect(errors("output a\nkind library\ntarget os\nmodule m\nroot r\n") == ["request:5: a library has no 'root'"])
    }

    @Test("an unknown directive names its line")
    func unknown() {
        #expect(errors("output a\nkind image\nentry boot\ntarget os\nroot m\n") ==
                ["request:3: unknown directive 'entry'"])
    }

    @Test("missing directives are reported at the last line")
    func missing() {
        #expect(errors("output a\nkind image\n") ==
                ["request:2: missing directive 'target'", "request:2: missing directive 'root'"])
        #expect(errors("") == ["request:1: missing directive 'output'", "request:1: missing directive 'kind'",
                               "request:1: missing directive 'target'"])
    }

    @Test("malformed values and repeated directives")
    func malformed() {
        #expect(errors("output a\nkind exe\ntarget os\nroot m\n") ==
                ["request:2: 'exe' is not a kind: image, program, library"])
        #expect(errors("output a b\nkind image\ntarget os\nroot m\n") ==
                ["request:1: 'output' takes one value, not 2"])
        #expect(errors("output a\nkind image\ntarget os\nroot m\ndevices 0 x\nrom 8\n") ==
                ["request:5: 'x' is not a device key", "request:6: '8' is not a ROM capacity in quads above 16"])
        #expect(errors("output a\noutput b\nkind image\ntarget os\nroot m\n") ==
                ["request:2: 'output' was already given on line 1"])
    }

    @Test("the line 'end' ends the request")
    func end() throws {
        let r = try LinkRequest.parse("output a\nkind image\ntarget os\nroot m\nend\nentry boot\n")
        #expect(r.root == "m")
        #expect(errors("output a\nkind image\nend # done\ntarget os\n") ==
                ["request:3: missing directive 'target'", "request:3: missing directive 'root'"])
        #expect(errors("output a\nkind image\ntarget os\nroot m\nend now\n") == ["request:5: 'end' takes no value"])
    }
}
