import Testing
@testable import SauberCore

@Suite struct ByteFormatTests {
    @Test func sizesReadAsInTheDesign() {
        #expect(ByteFormat.string(183_300_000_000) == "183.3 GB")
        #expect(ByteFormat.string(212_000_000) == "212 MB")
        #expect(ByteFormat.string(6_100_000) == "6.1 MB")
        #expect(ByteFormat.string(24_000) == "24 KB")
        #expect(ByteFormat.string(0) == "0 KB")
        #expect(ByteFormat.string(999_960_000) == "1.0 GB")
        #expect(ByteFormat.count(2163) == "2,163")
    }
}
