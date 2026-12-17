import Foundation
internal import GhosttyVt

/// One command a shell ran, as its integration marked it (OSC 133): the line,
/// where it ran, how it ended and what it printed.
public struct ShellCommand: Sendable, Equatable {
    /// Counts up from 1 for the terminal's life; never reused.
    public var serial: Int
    /// The line as the shell reported it (`cmdline_url`); empty when the
    /// shell sent none.
    public var line: String
    /// The directory the shell reported (OSC 7) as the command started.
    public var directory: String?
    public var started: Date
    /// Nil while it runs.
    public var finished: Date?
    public var exitCode: Int32?
    /// What it printed, plain text, wrapped lines joined. Nil when the
    /// text is gone -- cleared, scrolled out of the history -- or cannot be
    /// read now, as while a full-screen program has the alternate screen.
    public var output: String?
    /// Whether `output` is the end of something longer.
    public var outputTruncated: Bool

    public init(
        serial: Int, line: String, directory: String?, started: Date, finished: Date?, exitCode: Int32?,
        output: String?, outputTruncated: Bool
    ) {
        self.serial = serial
        self.line = line
        self.directory = directory
        self.started = started
        self.finished = finished
        self.exitCode = exitCode
        self.output = output
        self.outputTruncated = outputTruncated
    }

    public var isRunning: Bool { finished == nil }
}

extension Terminal {
    /// Keeps the last `limit` commands the shell marks from now on; zero
    /// stops and forgets them. Off by default, so a pane nobody reads the
    /// commands of pays nothing for them.
    ///
    /// Each command's output is not copied as it arrives: where it starts
    /// and ends is pinned with tracked references, which follow the text as
    /// it scrolls and reflows, and the text between is read only when asked
    /// for (``recentCommands(rowLimit:)``).
    public func keepCommands(_ limit: Int) {
        let box = callbacks.takeUnretainedValue()
        if limit <= 0 {
            box.commands = nil
        } else if let log = box.commands {
            log.limit = limit
            log.trim()
        } else {
            box.commands = CommandLog(limit: limit)
        }
        installPromptCallback()
    }

    /// Whether ``keepCommands(_:)`` is on.
    public var keepsCommands: Bool { callbacks.takeUnretainedValue().commands != nil }

    /// The kept commands, oldest first, each with its output read now. A
    /// command still running has what it printed so far.
    ///
    /// - Parameters:
    ///   - rowLimit: the most rows of output read per command; a longer one
    ///     keeps its end and is marked truncated.
    ///   - outputOf: which commands, by serial, to read the output of; the
    ///     rest come without. Reading is the costly part, and is done under
    ///     the terminal's lock.
    public func recentCommands(rowLimit: Int = 400, outputOf wanted: (Int) -> Bool = { _ in true }) -> [ShellCommand] {
        guard let log = callbacks.takeUnretainedValue().commands else { return [] }
        return log.entries.map { entry in
            var command = ShellCommand(
                serial: entry.serial, line: entry.line, directory: entry.directory, started: entry.started,
                finished: entry.finished, exitCode: entry.exitCode, output: nil, outputTruncated: false)
            if wanted(entry.serial) {
                (command.output, command.outputTruncated) = output(of: entry, rowLimit: rowLimit)
            }
            return command
        }
    }

    /// The text between where a command's output started and where it
    /// ended -- or where the cursor is, while it runs.
    private func output(of entry: CommandLog.Entry, rowLimit: Int) -> (String?, Bool) {
        // The formatter reads the active screen; a reference into the
        // primary one cannot be read while a full-screen program covers it.
        guard !isAlternateScreen else { return (nil, false) }
        var startPoint = GhosttyPointCoordinate()
        guard hasValue(ghostty_tracked_grid_ref_point(entry.start, GHOSTTY_POINT_TAG_SCREEN, &startPoint)) else {
            return (nil, false)
        }
        var endPoint = GhosttyPointCoordinate()
        if let end = entry.end {
            guard hasValue(ghostty_tracked_grid_ref_point(end, GHOSTTY_POINT_TAG_SCREEN, &endPoint)) else {
                return (nil, false)
            }
        } else {
            guard let cursor = try? screenPoint(ofActive: cursorPosition) else { return (nil, false) }
            endPoint = cursor
        }
        // A clear can leave the end above the start; nothing printed then is
        // still on screen.
        if endPoint.y < startPoint.y || (endPoint.y == startPoint.y && endPoint.x <= startPoint.x) {
            return ("", false)
        }
        // The end is where the next character would go, which is not output.
        // Both ends of a selection are included, so stop one cell short of it,
        // on the row before when it is the row's first cell.
        if endPoint.x > 0 {
            endPoint.x -= 1
        } else {
            endPoint.y -= 1
            endPoint.x = UInt16(clamping: columns - 1)
        }
        var truncated = false
        if Int(endPoint.y - startPoint.y) >= rowLimit {
            startPoint = GhosttyPointCoordinate(x: 0, y: endPoint.y - UInt32(rowLimit - 1))
            truncated = true
        }
        guard let start = try? screenRef(startPoint), let end = try? screenRef(endPoint) else {
            return (nil, false)
        }
        let selection = GhosttySelection(start: start, end: end, rectangle: false)
        guard let bytes = try? Self.format(handle, as: GHOSTTY_FORMATTER_FORMAT_PLAIN, selection: selection) else {
            return (nil, false)
        }
        return (String(decoding: bytes, as: UTF8.self), truncated)
    }

    /// A cell by its place in the whole screen, scrollback included.
    private func screenRef(_ coordinate: GhosttyPointCoordinate) throws -> GhosttyGridRef {
        var point = GhosttyPoint()
        point.tag = GHOSTTY_POINT_TAG_SCREEN
        point.value.coordinate = coordinate
        var ref = GhosttyGridRef()
        try check(ghostty_terminal_grid_ref(handle, point, &ref))
        return ref
    }

    private func screenPoint(ofActive position: (column: Int, row: Int)) throws -> GhosttyPointCoordinate {
        var point = GhosttyPoint()
        point.tag = GHOSTTY_POINT_TAG_ACTIVE
        point.value.coordinate = GhosttyPointCoordinate(
            x: UInt16(clamping: position.column), y: UInt32(clamping: position.row))
        var ref = GhosttyGridRef()
        try check(ghostty_terminal_grid_ref(handle, point, &ref))
        var screen = GhosttyPointCoordinate()
        try check(ghostty_terminal_point_from_grid_ref(handle, &ref, GHOSTTY_POINT_TAG_SCREEN, &screen))
        return screen
    }
}

/// The commands a terminal keeps, with where each one's output lies.
///
/// Fed from inside the semantic-prompt callback, which may read the
/// terminal and pin a reference but never write to it: it runs in the middle
/// of a write.
final class CommandLog {
    final class Entry {
        let serial: Int
        let line: String
        let directory: String?
        let started: Date
        var finished: Date?
        var exitCode: Int32?
        /// The cell output began at: where the cursor was at OSC 133;C.
        let start: GhosttyTrackedGridRef
        /// Where the cursor was at OSC 133;D.
        var end: GhosttyTrackedGridRef?

        init(serial: Int, line: String, directory: String?, started: Date, start: GhosttyTrackedGridRef) {
            self.serial = serial
            self.line = line
            self.directory = directory
            self.started = started
            self.start = start
        }

        deinit {
            ghostty_tracked_grid_ref_free(start)
            if let end { ghostty_tracked_grid_ref_free(end) }
        }
    }

    var limit: Int
    private(set) var entries: [Entry] = []
    private var serial = 0

    init(limit: Int) { self.limit = limit }

    func trim() {
        if entries.count > limit { entries.removeFirst(entries.count - limit) }
    }

    func note(_ step: TerminalEvent.CommandStep, in terminal: GhosttyTerminal) {
        switch step {
        case .outputStarted(let line):
            guard let start = Self.trackCursor(in: terminal) else { return }
            serial += 1
            entries.append(
                Entry(
                    serial: serial, line: line, directory: Self.directory(of: terminal), started: Date(),
                    start: start))
            trim()
        case .finished(let code):
            guard let last = entries.last, last.finished == nil else { return }
            last.finished = Date()
            last.exitCode = code
            last.end = Self.trackCursor(in: terminal)
        case .promptStarted, .inputStarted:
            break
        }
    }

    private static func trackCursor(in terminal: GhosttyTerminal) -> GhosttyTrackedGridRef? {
        var x: UInt16 = 0
        var y: UInt16 = 0
        expect(ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_CURSOR_X, &x))
        expect(ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_CURSOR_Y, &y))
        var point = GhosttyPoint()
        point.tag = GHOSTTY_POINT_TAG_ACTIVE
        point.value.coordinate = GhosttyPointCoordinate(x: x, y: UInt32(y))
        var ref: GhosttyTrackedGridRef?
        guard (try? check(ghostty_terminal_grid_ref_track(terminal, point, &ref))) != nil else { return nil }
        return ref
    }

    private static func directory(of terminal: GhosttyTerminal) -> String? {
        var value = GhosttyString()
        guard hasValue(ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_PWD, &value)) else { return nil }
        let string = String(copying: value)
        return string.isEmpty ? nil : string
    }
}
