import Foundation

/// One request to a running Scry, sent as a line of JSON over its
/// control socket. The fields a command does not use are left out.
public struct ControlRequest: Codable, Sendable, Equatable {
    public enum Command: String, Codable, Sendable, CaseIterable {
        /// Every pane in every window.
        case list
        /// A new pane beside `pane`, `direction` right or down.
        case split
        /// A new tab in `pane`'s window.
        case tab
        /// Types `text` into `pane`, as if from the keyboard.
        case send
        /// The text `pane` shows: its last `lines` lines, or all of it.
        case read
        case focus
        case close
        /// The branch's CI for `pane`'s repository, as JSON.
        case ci
        /// What `pane`'s programs serve: ports, dev server URLs, connections.
        case ports
        /// The container engine's containers, as JSON.
        case containers
        /// The commands run in the asking pane's tab's companion: the last
        /// `count`, or with `failed`, the last that failed.
        case companion
        /// Files the asking pane's agent has just written, so its writes are
        /// told from another agent's in the same checkout.
        case wrote
        /// How `pane` came to rest, once it has: a command's end, an agent's
        /// turn over or its question asked.
        case wait
    }

    public var command: Command
    /// The pane acted on: a new pane's neighbour, or the one sent to or read.
    /// Nil means the focused pane of the frontmost window.
    public var pane: String?
    public var direction: String?
    /// Typed into a new pane's shell, followed by Return.
    public var run: String?
    /// Where a new pane's shell starts; the neighbour's directory if nil.
    public var directory: String?
    public var text: String?
    public var lines: Int?
    public var all: Bool?
    /// How many commands `companion` returns, newest last.
    public var count: Int?
    /// `companion`: only commands that exited non-zero.
    public var failed: Bool?
    /// `wrote`: the files, as absolute paths.
    public var paths: [String]?
    /// `wait`: how many seconds to hold the answer while the pane works.
    public var timeout: Double?

    public init(_ command: Command, pane: String? = nil) {
        self.command = command
        self.pane = pane
    }

    /// What a `read` answers with: all of a pane's `text`, or its last
    /// `lines`, or as many as it shows. The count is whatever a client wrote,
    /// so one below zero asks for nothing rather than trapping.
    public func selection(of text: String, visibleRows: Int) -> String {
        if all == true { return text }
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines.suffix(max(0, self.lines ?? visibleRows)).joined(separator: "\n")
    }
}

/// The answer: `ok` and what was asked for, or `error` saying why not.
public struct ControlResponse: Codable, Sendable, Equatable {
    public var ok: Bool
    public var error: String?
    /// The pane a command made or acted on.
    public var pane: String?
    public var panes: [PaneInfo]?
    public var text: String?
    public var commands: [CompanionCommand]?
    /// `wait`: the pane's mood, as in ``PaneInfo/mood``.
    public var mood: String?
    /// `wait`: the exit status of the pane's last command, when its shell
    /// reported one.
    public var exitCode: Int32?

    public init(
        ok: Bool = true, error: String? = nil, pane: String? = nil,
        panes: [PaneInfo]? = nil, text: String? = nil, commands: [CompanionCommand]? = nil,
        mood: String? = nil, exitCode: Int32? = nil
    ) {
        self.ok = ok
        self.error = error
        self.pane = pane
        self.panes = panes
        self.text = text
        self.commands = commands
        self.mood = mood
        self.exitCode = exitCode
    }

    public static func failure(_ message: String) -> ControlResponse { ControlResponse(ok: false, error: message) }
}

/// A pane as `list` reports it.
public struct PaneInfo: Codable, Sendable, Equatable {
    public var id: String
    /// Which window and tab, counting from 1 in the order they opened.
    public var window: Int
    public var tab: Int
    public var title: String?
    public var directory: String?
    /// The program in the foreground, when it is not the shell.
    public var program: String?
    /// The focused pane of its tab, and whether that tab is the one shown.
    public var focused: Bool
    public var visible: Bool
    /// idle, working, waiting, done or failed: what an agent or command in
    /// it is doing, as the sprites act it out.
    public var mood: String
    /// Whether it is its tab's companion: the user's own terminal, whose
    /// commands the tab's agents read with `companion` and never type into.
    public var companion: Bool?
    /// The top of the working tree the pane is in, when it is in one.
    public var checkout: String?
    /// The linked worktree's name; nil in a main checkout.
    public var worktree: String?
    public var branch: String?
    /// Files in that checkout this pane's agent and another have both
    /// changed and nobody has committed, relative to it.
    public var contested: [String]?

    public init(
        id: String, window: Int, tab: Int, title: String?, directory: String?, program: String?,
        focused: Bool, visible: Bool, mood: String, companion: Bool? = nil, checkout: String? = nil,
        worktree: String? = nil, branch: String? = nil, contested: [String]? = nil
    ) {
        self.id = id
        self.window = window
        self.tab = tab
        self.title = title
        self.directory = directory
        self.program = program
        self.focused = focused
        self.visible = visible
        self.mood = mood
        self.companion = companion
        self.checkout = checkout
        self.worktree = worktree
        self.branch = branch
        self.contested = contested
    }
}

/// A command the user ran in a companion pane, as an agent reads it.
public struct CompanionCommand: Codable, Sendable, Equatable {
    /// Counts up for the pane's life, so a reader can tell what is new.
    public var serial: Int
    /// The line as typed, secrets blanked; only the program's name when
    /// withheld, and empty when typed with a leading space.
    public var command: String
    public var directory: String?
    /// ISO 8601.
    public var started: String
    /// ISO 8601, or nil while it runs.
    public var finished: String?
    public var exitCode: Int32?
    /// What it printed, secrets blanked. Nil when withheld or no longer on
    /// screen.
    public var output: String?
    /// Whether `output` is only the end of what it printed.
    public var truncated: Bool?
    /// Why the line and output were kept back, when they were.
    public var withheld: String?

    public init(
        serial: Int, command: String, directory: String?, started: String, finished: String?, exitCode: Int32?,
        output: String?, truncated: Bool?, withheld: String?
    ) {
        self.serial = serial
        self.command = command
        self.directory = directory
        self.started = started
        self.finished = finished
        self.exitCode = exitCode
        self.output = output
        self.truncated = truncated
        self.withheld = withheld
    }
}
