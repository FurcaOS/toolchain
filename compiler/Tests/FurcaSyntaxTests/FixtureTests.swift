import FurcaTestSupport
import Testing

@Suite("Fixtures")
struct FixtureTests {
    @Test("Every fixture loads as UTF-8 text", arguments: Fixtures.all)
    func loads(_ fixture: Fixture) throws {
        let text = try fixture.text()
        #expect(!text.isEmpty)
        #expect(text.hasSuffix("\n"))
    }

    @Test func listCoversDirectory() throws {
        #expect(try Fixtures.modulesOnDisk() == Fixtures.all.map(\.module).sorted())
    }

    @Test func lookupByModule() throws {
        #expect(try Fixtures.named("examples.hello") == Fixtures.hello)
        #expect(throws: FixtureError.unknown("examples.nope")) {
            try Fixtures.named("examples.nope")
        }
    }
}
