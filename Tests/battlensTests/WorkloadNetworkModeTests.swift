import Testing
@testable import battlens

@Test
func workloadNetworkModeParsesKnownValues() throws {
    #expect(try WorkloadNetworkMode.parse(nil) == .off)
    #expect(try WorkloadNetworkMode.parse("off") == .off)
    #expect(try WorkloadNetworkMode.parse(" CACHED ") == .cached)
}

@Test
func workloadNetworkModeRejectsUnknownValues() {
    var didThrow = false

    do {
        _ = try WorkloadNetworkMode.parse("live")
    } catch {
        didThrow = true
        #expect(error.localizedDescription.contains("off or cached"))
    }

    #expect(didThrow)
}
