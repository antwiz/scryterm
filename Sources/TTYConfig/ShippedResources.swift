import Foundation

/// Folders that ship with ttyerminal: the themes, the shell integration.
///
/// The nearest folder of that name above the executable, which is
/// `Contents/Resources/<name>` in the app and `<name>` at the root of the
/// checkout a bare executable was built in. Walking up rather than asking
/// `Bundle` means one rule covers both, and a test can give it any layout.
public enum ShippedResources {
    public static let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()

    public static func directory(_ name: String, executable: URL = executable) -> URL? {
        var candidate = executable.deletingLastPathComponent()
        for _ in 0..<6 {
            let found = [name, "Resources/\(name)"]
                .map { candidate.appendingPathComponent($0) }
                .first { FileManager.default.fileExists(atPath: $0.path) }
            if let found { return found }
            candidate.deleteLastPathComponent()
        }
        return nil
    }
}
