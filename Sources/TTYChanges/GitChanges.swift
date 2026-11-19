import Foundation

/// Where a directory's repository begins.
public enum Repository {
    /// The nearest folder at or above `directory` holding a `.git`, which
    /// is a folder in a plain checkout and a file in a worktree or a
    /// submodule. Nil outside any repository.
    ///
    /// The walk is on path strings, not URLs: a URL's parent of `/` is
    /// `/..`, then `/../..`, so a loop waiting for the parent to equal
    /// itself never ends. Outside a repository that spun the main thread
    /// and grew the app by gigabytes a minute.
    public static func root(containing directory: String) -> String? {
        var current = URL(fileURLWithPath: directory).standardizedFileURL.path as NSString
        while true {
            if FileManager.default.fileExists(atPath: current.appendingPathComponent(".git")) {
                return current as String
            }
            let parent = current.deletingLastPathComponent as NSString
            if parent == current || parent.length == 0 { return nil }
            current = parent
        }
    }
}

/// What differs between a repository's working tree and its last commit.
///
/// It runs git, which is the one program that knows what a repository's
/// files were; reading packed objects here would mean reimplementing it.
/// It runs only when the tree changes and the panel showing it is open,
/// and never on a timer per pane, so it is nothing like a subprocess per
/// tab per beat.
///
/// The repository is whatever folder a pane is in, which may be something
/// just cloned. A repository's own config can name programs for git to
/// run (`core.fsmonitor`, an external diff, a textconv), so those are
/// turned off on the command line, which outranks the repository. A clean
/// filter named by `.gitattributes` still runs, as it does for the
/// `git status` in nearly every prompt.
public struct GitChanges: Sendable {
    public var git: String
    /// Files longer than this are not read for their length.
    public var largestCounted = 4 << 20
    /// Untracked files beyond this many are not listed: a folder of
    /// generated files someone forgot to ignore would otherwise bury what
    /// an agent wrote.
    public var untrackedLimit = 400

    public init(git: String) { self.git = git }

    /// The git to run, preferring one that cannot prompt: `/usr/bin/git` is
    /// a shim that offers to install the developer tools when they are
    /// missing, a dialog no one asked for.
    public static func locate() -> GitChanges? {
        let fm = FileManager.default
        let candidates = [
            "/opt/homebrew/bin/git", "/usr/local/bin/git",
            "/Library/Developer/CommandLineTools/usr/bin/git",
            "/Applications/Xcode.app/Contents/Developer/usr/bin/git",
        ]
        if let found = candidates.first(where: fm.isExecutableFile(atPath:)) { return GitChanges(git: found) }
        return nil
    }

    /// The working tree against `HEAD`, untracked files included.
    public func snapshot(root: String) throws -> [FileChange] {
        let diffArguments = [
            "diff", "-U0", "--no-color", "--no-ext-diff", "--no-textconv",
            "--no-renames", "--ignore-submodules=all",
        ]
        var output: Data
        do {
            output = try run(diffArguments + ["HEAD", "--"], in: root)
        } catch GitError.failed {
            // A repository with no commit yet: everything staged is new.
            output = try run(diffArguments + ["--cached", Self.emptyTree, "--"], in: root)
        }
        var files = DiffParser.parse(String(decoding: output, as: UTF8.self))
        for index in files.indices where files[index].status != .deleted && !files[index].isBinary {
            files[index].lineCount = lineCount(of: root + "/" + files[index].path)
        }

        let listed = try run(["ls-files", "--others", "--exclude-standard", "-z"], in: root)
        let untracked = listed.split(separator: 0).prefix(untrackedLimit)
            .map { String(decoding: $0, as: UTF8.self) }
        for path in untracked {
            files.append(untrackedChange(path, root: root))
        }
        return files
    }

    /// Every file git tracks, up to `FileTree.limit`: the rest of the tree
    /// a change is shown in. It comes from the index, so it changes only
    /// when the index does, and `indexStamp` says when that was.
    public func tracked(root: String) throws -> [String] {
        let listed = try run(["ls-files", "-z"], in: root)
        return listed.split(separator: 0).prefix(FileTree.limit).map { String(decoding: $0, as: UTF8.self) }
    }

    /// When the index last changed, to tell whether `tracked` needs asking
    /// again. Nil when there is no index to look at -- a worktree's lives
    /// elsewhere -- and then it is asked every time.
    public static func indexStamp(root: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: root + "/.git/index"))?[.modificationDate] as? Date
    }

    /// The well-known hash of a tree with nothing in it.
    static let emptyTree = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"

    enum GitError: Error {
        case failed(Int32)
        case timedOut
    }

    private func run(_ arguments: [String], in root: String) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: git)
        process.arguments =
            [
                "-C", root, "--no-optional-locks",
                "-c", "core.fsmonitor=false", "-c", "core.quotepath=off",
                "-c", "diff.external=", "-c", "core.hooksPath=/dev/null",
            ] + arguments
        var environment = ProcessInfo.processInfo.environment
        environment["GIT_TERMINAL_PROMPT"] = "0"
        // An index refresh takes a lock the agent's own `git add` would
        // then trip over.
        environment["GIT_OPTIONAL_LOCKS"] = "0"
        environment.removeValue(forKey: "GIT_DIR")
        environment.removeValue(forKey: "GIT_WORK_TREE")
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()
        // A repository on a stalled network volume must not hold the
        // refresh queue for good.
        let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: watchdog)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()
        if process.terminationReason == .uncaughtSignal { throw GitError.timedOut }
        guard process.terminationStatus == 0 else { throw GitError.failed(process.terminationStatus) }
        return data
    }

    private func untrackedChange(_ path: String, root: String) -> FileChange {
        let full = root + "/" + path
        guard let data = read(full) else {
            return FileChange(path: path, status: .untracked)
        }
        if Self.isBinary(data) { return FileChange(path: path, status: .untracked, isBinary: true) }
        let lines = Self.lines(in: data)
        return FileChange(
            path: path, status: .untracked,
            hunks: lines > 0 ? [Hunk(oldStart: 0, oldCount: 0, newStart: 1, newCount: lines)] : [],
            added: lines, lineCount: lines
        )
    }

    private func lineCount(of path: String) -> Int? {
        read(path).map(Self.lines(in:))
    }

    private func read(_ path: String) -> Data? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
            attributes[.type] as? FileAttributeType == .typeRegular,
            let size = attributes[.size] as? Int, size <= largestCounted
        else { return nil }
        return FileManager.default.contents(atPath: path)
    }

    /// Git's own test: a NUL in the first 8000 bytes.
    static func isBinary(_ data: Data) -> Bool { data.prefix(8000).contains(0) }

    /// Lines as an editor counts them: a last line without a newline
    /// still counts.
    static func lines(in data: Data) -> Int {
        let newlines = data.reduce(0) { $0 + ($1 == 10 ? 1 : 0) }
        return newlines + (data.last.map { $0 == 10 ? 0 : 1 } ?? 0)
    }
}
