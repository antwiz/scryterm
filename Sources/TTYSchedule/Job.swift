import Foundation

/// A scheduled job: an agent, a prompt and when to run it.
///
/// Each job is one file in the jobs folder, `<name>.md`: a front matter of
/// `key: value` lines between `---` fences, then the prompt. The file is the
/// source of truth, as the config file is; the window is an editor of it,
/// and a hand edit takes the same path back in.
public struct Job: Sendable, Equatable, Identifiable {
    /// The file's name without `.md`: lower case, digits and hyphens.
    public var name: String
    public var prompt: String
    public var agent: Agent
    /// The model as the agent names it; nil for the agent's own default.
    public var model: String?
    public var when: When
    /// Where each run starts, with `~` for the home folder.
    public var folder: String
    public var isolation: Isolation
    public var permission: Permission
    /// Run once on wake for a time missed while asleep or quit; otherwise
    /// a missed time is recorded and skipped.
    public var catchUp: Bool
    public var paused: Bool

    public var id: String { name }

    public init(
        name: String, prompt: String, agent: Agent, model: String? = nil, when: When, folder: String,
        isolation: Isolation = .folder, permission: Permission = .edit,
        catchUp: Bool = true, paused: Bool = false
    ) {
        self.name = name
        self.prompt = prompt
        self.agent = agent
        self.model = model
        self.when = when
        self.folder = folder
        self.isolation = isolation
        self.permission = permission
        self.catchUp = catchUp
        self.paused = paused
    }

    /// When a job runs: on a cron schedule, or once, at a moment.
    ///
    /// A run-once job is a date, not a cron line: `0 9 5 12 *` has no year,
    /// so a time that has gone comes round again next year, and "has it
    /// passed?" has no answer.
    public enum When: Sendable, Equatable {
        case repeating(CronSchedule)
        case once(Date)
    }

    public var repeats: Bool {
        if case .repeating = when { true } else { false }
    }

    /// The cron schedule of a repeating job.
    public var schedule: CronSchedule? {
        if case .repeating(let schedule) = when { schedule } else { nil }
    }

    /// The first time the job comes due after `date`.
    public func next(after date: Date, in calendar: Calendar = .autoupdatingCurrent) -> Date? {
        switch when {
        case .repeating(let schedule): schedule.next(after: date, in: calendar)
        case .once(let moment): moment > date ? moment : nil
        }
    }

    /// The latest time it came due in `(start, end]`, and how many did.
    public func latest(
        after start: Date, through end: Date, in calendar: Calendar = .autoupdatingCurrent
    ) -> (date: Date, count: Int)? {
        switch when {
        case .repeating(let schedule): schedule.latest(after: start, through: end, in: calendar)
        case .once(let moment): moment > start && moment <= end ? (moment, 1) : nil
        }
    }

    /// Whether each run gets the folder as it is, uncommitted changes and
    /// all, or a git worktree of its own.
    public enum Isolation: String, Sendable, CaseIterable {
        case folder
        case worktree
    }

    /// What a run may do without asking. Anything more and the agent asks,
    /// which shows as the run waiting on you.
    public enum Permission: String, Sendable, CaseIterable {
        case read
        case edit
        case run
    }

    /// The folder with `~` expanded.
    public func expandedFolder(home: String = NSHomeDirectory()) -> String {
        Self.expandingTilde(in: folder, home: home)
    }

    /// `path` with a leading `~` or `~user` expanded: the one rule the sheet
    /// checks a folder by and a run starts in, so a folder the sheet
    /// accepted is the folder the run finds.
    public static func expandingTilde(in path: String, home: String = NSHomeDirectory()) -> String {
        if path == "~" { return home }
        if path.hasPrefix("~/") { return home + path.dropFirst() }
        // `~user`, another account's home, which only the system knows.
        if path.hasPrefix("~") { return (path as NSString).expandingTildeInPath }
        return path
    }

    // MARK: - Names

    /// Whether `name` can name a job's file: nothing that walks out of the
    /// folder, hides itself or needs quoting.
    public static func isValidName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, name.count <= 64,
            CharacterSet.lowercaseLetters.union(.decimalDigits).contains(first)
        else { return false }
        return name.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-"
        }
    }

    /// A name made from a prompt's first words: "Run the resize tests…"
    /// becomes `run-the-resize-tests`.
    public static func suggestedName(for prompt: String) -> String {
        let words = prompt.lowercased().split { !$0.isLetter && !$0.isNumber }
            .map { String($0.unicodeScalars.filter { $0.isASCII }) }.filter { !$0.isEmpty }
        let name = words.prefix(4).joined(separator: "-")
        return isValidName(name) ? name : "job"
    }

    // MARK: - The file

    public enum ParseFailure: Error, Equatable, CustomStringConvertible {
        case noFrontMatter
        case missing(String)
        case invalid(key: String, value: String)
        case schedule(CronSchedule.Failure)
        /// A job that may run commands unasked, for an agent whose flags for
        /// it have not been checked against the real CLI.
        case untested(Agent)

        public var description: String {
            switch self {
            case .noFrontMatter: "A job file starts with a front matter between --- lines."
            case .missing(let key): "The job has no “\(key)”."
            case .invalid(let key, let value): "“\(value)” is not a valid \(key)."
            case .schedule(let failure): failure.description
            case .untested(let agent):
                "“may: run” is only for claude until \(agent.displayName)'s flags for it have been tested."
            }
        }
    }

    /// Reads a job file. Unknown keys are ignored, so a newer file still
    /// opens.
    public init(name: String, file text: String, now: Date = Date()) throws(ParseFailure) {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(
            separator: "\n", omittingEmptySubsequences: false)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
            let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" })
        else { throw .noFrontMatter }
        var values: [String: String] = [:]
        for line in lines[1..<end] {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#"), let colon = trimmed.firstIndex(of: ":") else { continue }
            let key = trimmed[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            values[key] = value
        }
        let prompt = lines[(end + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)

        func required(_ key: String) throws(ParseFailure) -> String {
            guard let value = values[key], !value.isEmpty else { throw .missing(key) }
            return value
        }
        func flag(_ key: String, default fallback: Bool) throws(ParseFailure) -> Bool {
            guard let value = values[key] else { return fallback }
            switch value.lowercased() {
            case "true", "yes", "on": return true
            case "false", "no", "off": return false
            default: throw .invalid(key: key, value: value)
            }
        }
        let agentText = try required("agent")
        guard let agent = Agent(rawValue: agentText.lowercased()) else {
            throw .invalid(key: "agent", value: agentText)
        }
        let when: When
        if let onceText = values["once"] {
            guard let moment = Self.momentFormat.date(from: onceText) else {
                throw .invalid(key: "once", value: onceText)
            }
            when = .once(moment)
        } else {
            let scheduleText = try required("schedule")
            let schedule: CronSchedule
            do { schedule = try CronSchedule(scheduleText) } catch { throw .schedule(error) }
            // Files from before `once` said `repeats: false` over a cron line
            // with no year; its next coming is what that meant. Read with a
            // fresh `now` that would drift on every reload, so the scheduler
            // rewrites such a file once (`migratingRepeats`).
            if try !flag("repeats", default: true) {
                guard let moment = schedule.next(after: now) else { throw .schedule(.neverRuns) }
                when = .once(moment)
            } else {
                when = .repeating(schedule)
            }
        }
        let isolationText = values["each-run"] ?? Isolation.folder.rawValue
        guard let isolation = Isolation(rawValue: isolationText) else {
            throw .invalid(key: "each-run", value: isolationText)
        }
        let permissionText = values["may"] ?? Permission.edit.rawValue
        guard let permission = Permission(rawValue: permissionText) else {
            throw .invalid(key: "may", value: permissionText)
        }
        guard permission != .run || agent.checkedForRun else { throw .untested(agent) }
        guard !prompt.isEmpty else { throw .missing("prompt") }
        let model = values["model"].flatMap { $0.isEmpty || $0 == "default" ? nil : $0 }
        self.init(
            name: name, prompt: prompt, agent: agent, model: model, when: when,
            folder: try required("folder"), isolation: isolation,
            permission: permission, catchUp: try flag("catch-up", default: true),
            paused: try flag("paused", default: false))
    }

    /// The file's text.
    public var file: String {
        """
        ---
        agent: \(agent.rawValue)
        model: \(model ?? "default")
        \(whenLine)
        folder: \(folder)
        each-run: \(isolation.rawValue)
        may: \(permission.rawValue)
        catch-up: \(catchUp)
        paused: \(paused)
        ---
        \(prompt)

        """
    }

    private var whenLine: String {
        switch when {
        case .repeating(let schedule): "schedule: \(schedule.expression)"
        case .once(let moment): "once: \(Self.momentFormat.string(from: moment))"
        }
    }

    /// A run-once job's moment as its file writes it: local wall time to the
    /// minute, `2026-12-05 09:00`, in whatever zone the Mac is in.
    public static let momentFormat: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    /// `text` with its front matter's `key` set to `value`, every other
    /// line kept as it was: pausing a job must not reformat a hand-edited
    /// file. A file written with CRLF line endings keeps them.
    public static func setting(_ key: String, to value: String, in text: String) -> String {
        editingFrontMatter(of: text) { lines, end in
            if let index = lines[1..<end].firstIndex(where: { Self.key(of: $0) == key.lowercased() }) {
                lines[index] = "\(key): \(value)"
            } else {
                lines.insert("\(key): \(value)", at: end)
            }
        }
    }

    /// `text` without its front matter's `key`, every other line kept.
    public static func removing(_ key: String, in text: String) -> String {
        editingFrontMatter(of: text) { lines, end in
            if let index = lines[1..<end].firstIndex(where: { Self.key(of: $0) == key.lowercased() }) {
                lines.remove(at: index)
            }
        }
    }

    /// A file from before `once:` (`repeats: false` over a cron line)
    /// rewritten to the `once:` it meant at `now`, every other line kept;
    /// nil for any other file. Read as it was, its moment is the line's next
    /// coming after whenever it is read, which moves on every reload.
    public static func migratingRepeats(in text: String, now: Date) -> String? {
        guard let job = try? Job(name: "x", file: text, now: now), case .once(let moment) = job.when,
            frontMatterValue("once", in: text) == nil, frontMatterValue("repeats", in: text) != nil
        else { return nil }
        let rewritten = setting("once", to: momentFormat.string(from: moment), in: text)
        return removing("schedule", in: removing("repeats", in: rewritten))
    }

    /// The front matter's value for `key`, as written.
    static func frontMatterValue(_ key: String, in text: String) -> String? {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
            let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }),
            let line = lines[1..<end].first(where: { Self.key(of: $0) == key.lowercased() }),
            let colon = line.firstIndex(of: ":")
        else { return nil }
        return line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
    }

    private static func key(of line: String) -> String? {
        line.split(separator: ":", maxSplits: 1).first?.trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// Splits `text` into lines on whichever ending it uses, lets `change`
    /// edit them given the closing fence's index, and joins them back with
    /// the same ending. Unchanged when there is no front matter.
    private static func editingFrontMatter(
        of text: String, _ change: (inout [String], _ end: Int) -> Void
    ) -> String {
        let ending = text.contains("\r\n") ? "\r\n" : "\n"
        var lines = text.components(separatedBy: ending)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
            let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" })
        else { return text }
        change(&lines, end)
        return lines.joined(separator: ending)
    }
}
