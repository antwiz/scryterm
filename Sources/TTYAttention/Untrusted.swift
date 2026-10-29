/// Cleaning for text a program sends that the app shows outside the grid --
/// in a tab, a tooltip, the dock.
///
/// Inside the grid the terminal decides what a byte means. Outside it, a
/// notification is a way for whatever is running to put words in front of
/// the user, so it is cleaned before it is stored: no control characters, no
/// direction overrides that make text read as something else, no invisible
/// characters that hide part of it, and a length cap.
public enum Untrusted {
    /// `raw` on one line, without control or format characters, at most
    /// `limit` UTF-8 bytes, cut on a character boundary.
    public static func text(_ raw: String, limit: Int) -> String {
        var scalars = String.UnicodeScalarView()
        var pendingSpace = false
        for scalar in raw.unicodeScalars {
            let properties = scalar.properties
            if properties.isWhitespace {
                pendingSpace = !scalars.isEmpty
                continue
            }
            switch properties.generalCategory {
            // Cf holds the bidi overrides and the zero-width characters.
            case .control, .format, .surrogate, .unassigned:
                continue
            default:
                if pendingSpace { scalars.append(" ") }
                pendingSpace = false
                scalars.append(scalar)
            }
        }

        let cleaned = String(scalars)
        guard cleaned.utf8.count > limit else { return cleaned }
        let ellipsis = "…"
        var result = ""
        var used = 0
        for character in cleaned {
            let size = character.utf8.count
            if used + size + ellipsis.utf8.count > limit { break }
            result.append(character)
            used += size
        }
        return result + ellipsis
    }
}
