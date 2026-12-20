import Testing
@testable import FurcaSema

@Test func preludeHasThePredefinedTypes() {
    #expect(BuiltinType.allCases.count == 16)
}
