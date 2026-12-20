import Testing
@testable import FurcaIR

@Test func moduleIsLinked() {
    #expect(IRModule(source: "t.furca").instructions.isEmpty)
}
