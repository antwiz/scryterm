import Foundation
import Testing

@testable import TTYRender

/// The table must give exactly what the formula does: a shade's difference
/// decides whether text is pushed toward black or white.
@Test func tabulatedLuminanceIsTheFormula() {
    for value in UInt8.min...UInt8.max {
        let n = Double(value) / 255
        let channel = n <= 0.03928 ? n / 12.92 : pow((n + 0.055) / 1.055, 2.4)
        #expect(TerminalRenderer.luminance(SIMD4(value, 0, 0, 255)) == 0.2126 * channel)
        #expect(TerminalRenderer.luminance(SIMD4(0, value, 0, 255)) == 0.7152 * channel)
    }
}

@Test func aFingerprintCoversTextAndBothColours() {
    func print(_ text: String, _ fg: UInt8 = 1, _ bg: UInt8 = 2) -> UInt64 {
        Array(text.utf8).withUnsafeBytes {
            TerminalRenderer.fingerprint($0, SIMD4(repeating: fg), SIMD4(repeating: bg))
        }
    }
    #expect(print("a") == print("a"))
    let distinct = [print(""), print("a"), print("b"), print("ab"), print("a", 9), print("a", 1, 9), print("a", 2, 1)]
    #expect(Set(distinct).count == distinct.count)
}
