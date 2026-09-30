import Foundation

/// An sRGB colour, written in a theme as a hex string.
///
/// Themes are hand-authored, so parsing accepts the forms people actually
/// type: `#rgb`, `#rrggbb`, and either with the hash left off.
public struct ThemeColor: Codable, Equatable, Sendable {
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }

        let digits = Array(text.utf8)
        func nibble(_ byte: UInt8) -> UInt8? {
            switch byte {
            case UInt8(ascii: "0")...UInt8(ascii: "9"): return byte - UInt8(ascii: "0")
            case UInt8(ascii: "a")...UInt8(ascii: "f"): return byte - UInt8(ascii: "a") + 10
            case UInt8(ascii: "A")...UInt8(ascii: "F"): return byte - UInt8(ascii: "A") + 10
            default: return nil
            }
        }

        switch digits.count {
        case 3:
            guard let r = nibble(digits[0]), let g = nibble(digits[1]),
                  let b = nibble(digits[2]) else { return nil }
            // #abc means #aabbcc, the CSS shorthand people expect.
            self.init(red: r << 4 | r, green: g << 4 | g, blue: b << 4 | b)
        case 6:
            guard let r0 = nibble(digits[0]), let r1 = nibble(digits[1]),
                  let g0 = nibble(digits[2]), let g1 = nibble(digits[3]),
                  let b0 = nibble(digits[4]), let b1 = nibble(digits[5]) else { return nil }
            self.init(red: r0 << 4 | r1, green: g0 << 4 | g1, blue: b0 << 4 | b1)
        default:
            return nil
        }
    }

    public var hex: String {
        String(format: "#%02x%02x%02x", red, green, blue)
    }

    // MARK: Codable

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let parsed = ThemeColor(hex: text) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "'\(text)' is not a hex colour like #ff2e88 or #f28"
            )
        }
        self = parsed
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(hex)
    }
}
