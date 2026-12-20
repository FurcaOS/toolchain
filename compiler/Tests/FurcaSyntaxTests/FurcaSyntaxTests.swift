import Testing
@testable import FurcaSyntax

@Test func moduleIsLinked() {
    #expect(FurcaSyntax.moduleName == "FurcaSyntax")
}
