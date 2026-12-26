import Testing
import Foundation

struct Base32Tests {
    @Test("REQ-008#999a base32 round-trips bytes, forgives typos, and rejects stray characters")
    func roundTripAndRejection() throws {
        let bytes = Data([0x00, 0x01, 0x7F, 0x80, 0xFF, 0xA5, 0x5A, 0x10])
        let encoded = Base32.encode(bytes)
        #expect(Base32.decode(encoded) == bytes)
        // Dashes, spaces and case are ignored.
        let spaced = encoded.lowercased().enumerated().map { $0.offset % 4 == 3 ? "\($0.element)-" : "\($0.element)" }.joined()
        #expect(Base32.decode(spaced) == bytes)
        // Crockford typo folding: O -> 0, I/L -> 1.
        #expect(Base32.decode("O") == Base32.decode("0"))
        #expect(Base32.decode("I") == Base32.decode("1"))
        #expect(Base32.decode("L") == Base32.decode("1"))
        // U is outside the alphabet and must be rejected, not remapped.
        #expect(Base32.decode("ABCU") == nil)
    }
}
