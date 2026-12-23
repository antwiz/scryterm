import Foundation
import TTYAttention
import TTYTheme

/// The text behind each line a tab can show, gathered from its panes.
///
/// Read from what the app already has -- the terminal, the process, the
/// attention model -- and the filesystem for the branch, which comes from
/// `.git/HEAD` (`BranchCache`). Nothing here runs a program: details are
/// gathered on every beat for every tab, and running git for each one would
/// be a fork storm.
@MainActor
enum TabDetails {
    /// The details `lines` asks for, for one tab.
    static func gather(
        _ lines: [TabLine], panes: PaneContainerView, branches: inout BranchCache
    ) -> [TabLine: String] {
        guard lines.contains(where: { $0 != .title }) else { return [:] }
        let view = panes.focusedView
        var details: [TabLine: String] = [:]
        let directory =
            lines.contains(.directory) || lines.contains(.branch)
            ? view.flatMap(workingDirectory) : nil

        for line in lines {
            switch line {
            case .title:
                continue
            case .directory:
                details[line] = directory.map(abbreviate)
            case .branch:
                details[line] = directory.flatMap { branches.branch(for: $0) }
            case .command:
                details[line] = view?.attention.runningCommand.flatMap { $0.isEmpty ? nil : $0 }
            case .status:
                details[line] = panes.attentionSummary ?? view?.attention.summary
            case .panes:
                details[line] = panes.paneCount > 1 ? "\(panes.paneCount) panes" : nil
            }
        }
        return details
    }

    /// What a sprite watching `panes` can say about them, for its cloud.
    ///
    /// Gathered on a click rather than kept up to date: a sprite is clicked
    /// far less often than the title timer beats. Every value is program
    /// text or derived from it, so each goes through `Untrusted.text`, and
    /// short, since a cloud is small.
    static func facts(for view: TerminalView?, in panes: PaneContainerView) -> SpriteSpeech.Facts {
        var facts: SpriteSpeech.Facts = [:]
        if panes.paneCount > 1 { facts[.panes] = "\(panes.paneCount)" }
        facts[.status] = panes.attentionSummary ?? view?.attention.summary
        if case .fraction(let done)? = view?.attention.progress ?? panes.attentionProgress {
            facts[.progress] = "\(Int((done * 100).rounded()))%"
        }
        if let view {
            if let directory = workingDirectory(of: view) {
                facts[.dir] = abbreviate(directory)
                facts[.branch] = BranchCache.read(from: directory)
            }
            let attention = view.attention
            facts[.command] = attention.runningCommand
            facts[.last] = attention.lastCommand
            facts[.exit] = attention.lastExitCode.map(String.init)
            if let started = attention.agent?.since ?? attention.commandStarted {
                facts[.elapsed] = SpriteSpeech.duration(ProcessInfo.processInfo.systemUptime - started)
            }
            facts[.agent] = attention.agent?.name
            facts[.title] = view.session.withTerminal { $0.title }
        }
        return facts.compactMapValues { value in
            let clean = Untrusted.text(value, limit: 40)
            return clean.isEmpty ? nil : clean
        }
    }

    static func workingDirectory(of view: TerminalView) -> String? { view.currentDirectory }

    /// OSC 7 carries a `file://host/path` URL; some programs send a bare path.
    static func path(fromReported value: String) -> String? {
        if value.hasPrefix("/") { return value }
        guard let url = URL(string: value), url.isFileURL else { return nil }
        let path = url.path
        return path.isEmpty ? nil : path
    }

    /// `~` for the home directory, the way a prompt shows it.
    /// A tab's title as worth showing, or nil for none.
    ///
    /// Shells commonly title a window `user@host:~/path`. For this user on
    /// this machine the prefix says nothing, so it goes; a remote host's
    /// stays, since which machine a tab is on is the point. When the rest
    /// is the directory shown on the line below, the title becomes the
    /// folder's name rather than say the path twice. An agent's spinner
    /// and mark go too: the tab's own mark says the same.
    static func title(
        _ raw: String?, directory: String?, user: String = NSUserName(), host: String = localHost
    ) -> String? {
        var title = raw?.trimmingCharacters(in: .whitespaces) ?? ""
        // An agent's title is a state mark and its task. The tab draws the
        // state itself, so it keeps the task, or falls back to the folder
        // when the title names only the agent.
        if AgentTitle.read(title) != nil { title = AgentTitle.task(title) ?? "" }
        if let at = title.firstIndex(of: "@"),
            let colon = title[at...].firstIndex(of: ":"),
            title[..<at] == user,
            shortHost(title[title.index(after: at)..<colon]) == shortHost(host)
        {
            title = title[title.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        if let directory, !directory.isEmpty, title.isEmpty || title == directory {
            return directory == "~" || directory == "/" ? directory : String(directory.split(separator: "/").last ?? "")
        }
        return title.isEmpty ? nil : title
    }

    /// The name `%m` gives a prompt: up to the first dot, ignoring case.
    private static func shortHost<S: StringProtocol>(_ name: S) -> String {
        String(name.prefix { $0 != "." }).lowercased()
    }

    /// This machine's name, from `gethostname`: `ProcessInfo.hostName` can
    /// wait on the network, and titles are read on every beat.
    static let localHost: String = {
        var buffer = [CChar](repeating: 0, count: 256)
        guard gethostname(&buffer, buffer.count) == 0 else { return "" }
        return String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }()

    static func abbreviate(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }
}

/// Git branches by directory, read from `.git/HEAD` and kept for a moment,
/// so a bar refreshing every second does not walk the filesystem each time.
struct BranchCache {
    private var entries: [String: (branch: String?, at: Date)] = [:]
    var lifetime: TimeInterval = 2

    mutating func branch(for directory: String, now: Date = Date()) -> String? {
        if let entry = entries[directory], now.timeIntervalSince(entry.at) < lifetime {
            return entry.branch
        }
        let branch = Self.read(from: directory)
        entries[directory] = (branch, now)
        return branch
    }

    /// The branch checked out in the repository containing `directory`, or a
    /// short commit for a detached HEAD.
    static func read(from directory: String) -> String? {
        let manager = FileManager.default
        var current = URL(fileURLWithPath: directory)
        for _ in 0..<64 {
            let dotGit = current.appendingPathComponent(".git")
            var isDirectory: ObjCBool = false
            if manager.fileExists(atPath: dotGit.path, isDirectory: &isDirectory) {
                var gitDirectory = dotGit
                // A worktree or submodule has a file pointing at its git dir.
                if !isDirectory.boolValue,
                    let pointer = try? String(contentsOf: dotGit, encoding: .utf8),
                    let line = pointer.split(whereSeparator: \.isNewline).first,
                    line.hasPrefix("gitdir: ")
                {
                    let target = String(line.dropFirst("gitdir: ".count))
                    gitDirectory =
                        target.hasPrefix("/")
                        ? URL(fileURLWithPath: target)
                        : current.appendingPathComponent(target)
                }
                guard
                    let head = try? String(
                        contentsOf: gitDirectory.appendingPathComponent("HEAD"), encoding: .utf8
                    )
                else { return nil }
                let trimmed = head.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasPrefix("ref: refs/heads/") {
                    return String(trimmed.dropFirst("ref: refs/heads/".count))
                }
                return trimmed.isEmpty ? nil : String(trimmed.prefix(7))
            }
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { return nil }
            current = parent
        }
        return nil
    }
}
