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
/// run (`core.fsmonitor`, an external diff, a textconv, the program that
/// checks a signature, the one that connects to a remote), so those are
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
        // A name ending in a slash is a repository inside this one -- a
        // worktree kept under its own repository, most often -- and not a
        // file somebody added here.
        for path in untracked where !path.hasSuffix("/") {
            files.append(untrackedChange(path, root: root))
        }
        return files
    }

    /// Which of `paths` differ from the last commit, untracked ones
    /// included. An ignored file never counts: no commit will settle it.
    public func uncommitted(among paths: [String], root: String) throws -> Set<String> {
        guard !paths.isEmpty else { return [] }
        let output = try run(
            [
                "--literal-pathspecs", "status", "--porcelain=v1", "-z", "--no-renames", "--untracked-files=all",
                "--ignore-submodules=all", "--",
            ] + paths, in: root)
        // `XY path`, each ended by a zero byte.
        return Set(output.split(separator: 0).map { String(decoding: $0.dropFirst(3), as: UTF8.self) })
    }

    /// The well-known hash of a tree with nothing in it.
    static let emptyTree = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"

    /// How long git may take to answer a question about a repository.
    public static let readTimeout: TimeInterval = 10
    /// How long it may take to write or delete a whole working tree. A
    /// large repository takes minutes, and one stopped halfway is a tree
    /// with files missing.
    public static let checkoutTimeout: TimeInterval = 600

    enum GitError: Error {
        case failed(Int32)
        case timedOut
    }

    /// What outranks the repository's config on every run.
    static let overrides: [String] = [
        // Programs a repository can name.
        "core.fsmonitor=false", "diff.external=", "core.hooksPath=/dev/null", "log.showSignature=false",
        // How a diff is written, which the parser counts on: a user who has
        // `diff.noprefix` or `diff.mnemonicPrefix` set would otherwise be
        // shown paths that are not there.
        "core.quotepath=off", "diff.noprefix=false", "diff.mnemonicPrefix=false", "diff.srcPrefix=a/",
        "diff.dstPrefix=b/", "diff.interHunkContext=0", "diff.relative=false",
    ].flatMap { ["-c", $0] }

    /// Runs git in `root` with the repository's own programs turned off, as
    /// every git run on a folder Scry did not choose must be. Throws when
    /// git fails or takes longer than `timeout`.
    ///
    /// `mayFetch` lets git reach the repository's remote for objects a
    /// partial clone left behind. Connecting runs a program the repository
    /// names (`core.sshCommand`), so it is for a folder the user chose to
    /// run a job in, and never for reading one a pane is in.
    public func run(
        _ arguments: [String], in root: String, timeout: TimeInterval = Self.readTimeout, mayFetch: Bool = false
    ) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: git)
        process.arguments =
            ["-C", root, "--no-optional-locks"] + Self.overrides + arguments
        var environment = ProcessInfo.processInfo.environment
        environment["GIT_TERMINAL_PROMPT"] = "0"
        // An index refresh takes a lock the agent's own `git add` would
        // then trip over.
        environment["GIT_OPTIONAL_LOCKS"] = "0"
        if !mayFetch {
            environment["GIT_NO_LAZY_FETCH"] = "1"
            // For a git too old to know that: no protocol may be used, and
            // this outranks a repository that allows one by name.
            environment["GIT_ALLOW_PROTOCOL"] = "none"
        }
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
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()
        if process.terminationReason == .uncaughtSignal { throw GitError.timedOut }
        guard process.terminationStatus == 0 else { throw GitError.failed(process.terminationStatus) }
        return data
    }

    // MARK: - History

    /// The newest commits of HEAD and the local branches, newest first.
    /// Empty in a repository with no commit yet.
    public func log(root: String, limit: Int = 150) throws -> [Commit] {
        guard let output = try? run(CommitLog.arguments(limit: limit), in: root) else { return [] }
        return CommitLog.parse(String(decoding: output, as: UTF8.self))
    }

    /// What one commit changed, file by file, against its first parent; a
    /// root commit against nothing.
    public func files(ofCommit hash: String, root: String) throws -> [FileChange] {
        guard Self.isCommitHash(hash) else { return [] }
        let output = try run(
            [
                "show", "-U0", "--format=", "--no-color", "--no-ext-diff", "--no-textconv", "--no-renames",
                "--first-parent", "-m", hash, "--",
            ], in: root)
        return DiffParser.parse(String(decoding: output, as: UTF8.self))
    }

    /// The lines of a file, as it is on disk now, that `hash` wrote and no
    /// later change has rewritten: how a commit is shown in the file it
    /// belongs to, however much has changed around it since.
    public func lines(introducedBy hash: String, file path: String, root: String) throws -> [Int] {
        guard Self.isCommitHash(hash), hash.count == 40 else { return [] }
        let output = try run(["blame", "--incremental", "--no-textconv", "--", path], in: root)
        return CommitLog.blamedLines(String(decoding: output, as: UTF8.self), commit: hash)
    }

    /// A hash is all that goes on a command line from a commit; anything
    /// else could be read as an option or a range.
    public static func isCommitHash(_ text: String) -> Bool {
        (7...64).contains(text.count) && text.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }

    /// One file against `HEAD`: its hunks, the whole file as added when git
    /// does not track it yet, or nil when it is unchanged or ignored.
    public func change(ofFile path: String, root: String) throws -> FileChange? {
        let arguments = [
            "diff", "-U0", "--no-color", "--no-ext-diff", "--no-textconv", "--no-renames",
            "--ignore-submodules=all", "HEAD", "--", path,
        ]
        if let output = try? run(arguments, in: root),
            let found = DiffParser.parse(String(decoding: output, as: UTF8.self)).first
        {
            return found
        }
        let listed = try run(["ls-files", "--others", "--exclude-standard", "-z", "--", path], in: root)
        return listed.isEmpty ? nil : untrackedChange(path, root: root)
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
