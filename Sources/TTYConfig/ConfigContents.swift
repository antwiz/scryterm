import Foundation

/// What reading the config file found.
///
/// No file is normal and means the defaults. One that is there and cannot
/// be read is neither that nor empty: taken for either, the next save would
/// write over whatever the user has in it.
public enum ConfigContents: Sendable, Equatable {
    case text(String)
    case missing
    case unreadable(ConfigDiagnostic)

    public static func read(_ file: URL) -> ConfigContents {
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch CocoaError.fileReadNoSuchFile {
            return .missing
        } catch {
            return .unreadable(problem(error.localizedDescription))
        }
        if let text = String(data: data, encoding: .utf8) { return .text(text) }
        // No byte of a longer character is a newline, so a file that does not
        // decode has a line that does not.
        let lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
        let bad = lines.firstIndex { String(data: $0, encoding: .utf8) == nil }
        return .unreadable(problem("not UTF-8 text.", line: bad.map { $0 + 1 }))
    }

    private static func problem(_ what: String, line: Int? = nil) -> ConfigDiagnostic {
        ConfigDiagnostic(
            line: line,
            message: "\(what) Until this is fixed, Scry reads no settings from this file and saves none to it.")
    }
}
