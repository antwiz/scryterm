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

    public init(_ command: Command, pane: String? = nil) {
        self.command = command
        self.pane = pane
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

    public init(
        ok: Bool = true, error: String? = nil, pane: String? = nil,
        panes: [PaneInfo]? = nil, text: String? = nil
    ) {
        self.ok = ok
        self.error = error
        self.pane = pane
        self.panes = panes
        self.text = text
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

    public init(
        id: String, window: Int, tab: Int, title: String?, directory: String?, program: String?,
        focused: Bool, visible: Bool, mood: String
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
    }
}
