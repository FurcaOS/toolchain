import Testing
@testable import UForkELF

@Test func moduleIsLinked() {
    #expect(UForkELF.moduleName == "UForkELF")
}
