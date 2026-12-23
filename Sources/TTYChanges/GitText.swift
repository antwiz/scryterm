import Foundation

extension String {
    /// The lines git wrote, cut at `\n` alone.
    ///
    /// Swift reads `\r\n` as one character, so `split(separator: "\n")` does
    /// not cut there: a file with Windows line endings inside a diff ran its
    /// lines together, and every file after it was lost.
    func gitLines(omittingEmpty: Bool = false) -> [Substring] {
        utf8.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: omittingEmpty).map(Substring.init)
    }
}

/// The folders git keeps a checkout's state in, when they are not the
/// `.git` inside it: a linked worktree's own and the one it shares, or a
/// submodule's.
struct GitFolders: Equatable, Sendable {
    /// The checkout's `HEAD` and index.
    var own: String
    /// The refs, which every worktree of a repository shares.
    var common: String

    /// Nil for a plain checkout, whose `.git` is a folder under its root.
    init?(outside root: String) {
        let dotGit = root + "/.git"
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dotGit, isDirectory: &isFolder), !isFolder.boolValue,
            let line = Self.line(of: dotGit), line.hasPrefix("gitdir: ")
        else { return nil }
        own = Self.resolve(String(line.dropFirst("gitdir: ".count)), from: root)
        common = Self.line(of: own + "/commondir").map { [own] in Self.resolve($0, from: own) } ?? own
    }

    private static func line(of path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 1 << 16) else { return nil }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func resolve(_ path: String, from folder: String) -> String {
        RepositoryWatcher.realPath(path.hasPrefix("/") ? path : folder + "/" + path)
    }
}
