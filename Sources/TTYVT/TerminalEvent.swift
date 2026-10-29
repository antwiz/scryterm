import GhosttyVt

/// Something a program told the terminal that is not screen content: a bell,
/// a notification, a status report, a step of a shell command.
///
/// Delivered to the handler set with ``Terminal/setEventHandler(_:)``,
/// synchronously, from inside ``Terminal/write(_:)``. Every string is copied
/// out of the library's borrowed buffers before the handler sees it, and all
/// of it is untrusted: it is whatever the running program chose to send.
public enum TerminalEvent: Sendable, Equatable {
    /// BEL.
    case bell
    /// OSC 9 or OSC 777. The title is empty when the protocol has none.
    case notification(title: String, body: String)
    /// OSC 9;4, the progress report a build or download draws in a tab.
    case progress(Progress)
    /// OSC 7501: what the program is doing and whether it needs the user.
    case programStatus(ProgramStatus)
    /// OSC 133: a step of a shell command.
    case command(CommandStep)
    /// OSC 7 and friends. Read ``Terminal/workingDirectory`` for the value.
    case workingDirectoryChanged

    public enum Progress: Sendable, Equatable {
        case removed
        /// 0 through 100.
        case value(Int)
        case error(Int?)
        case indeterminate
        case paused(Int?)
    }

    /// One OSC 7501 report. A report replaces its record completely; see
    /// the program-status rules in `terminal.h` for how records are kept.
    public struct ProgramStatus: Sendable, Equatable {
        public enum State: Sendable, Equatable {
            case idle, working, done, blocked, error
            /// Removes the record with this id and every record beneath it.
            case clear
        }

        /// What a blocked program needs from the user.
        public enum Need: Sendable, Equatable {
            case none, permission, question, auth
        }

        public var state: State
        public var need: Need
        /// 0 through 100, or nil when the work has no percentage.
        public var progress: Int?
        /// Empty for the program itself. "/" makes "build/test" a child of
        /// "build".
        public var id: String
        /// A stable machine name such as "cargo" or "claude-code".
        public var app: String
        public var title: String
        public var message: String

        public init(
            state: State, need: Need = .none, progress: Int? = nil,
            id: String = "", app: String = "", title: String = "", message: String = ""
        ) {
            self.state = state
            self.need = need
            self.progress = progress
            self.id = id
            self.app = app
            self.title = title
            self.message = message
        }
    }

    public enum CommandStep: Sendable, Equatable {
        case promptStarted
        case inputStarted
        /// The command line, when the shell sent one.
        case outputStarted(command: String)
        /// The exit code, when the shell reported one.
        case finished(exitCode: Int32?)
    }
}

// MARK: - From the C structs

extension String {
    /// Copies a borrowed `GhosttyString`. The library's strings are only
    /// valid for the duration of a call.
    init(copying value: GhosttyString) {
        guard let pointer = value.ptr, value.len > 0 else {
            self = ""
            return
        }
        self = String(
            decoding: UnsafeRawBufferPointer(start: pointer, count: value.len),
            as: UTF8.self
        )
    }
}

extension TerminalEvent.Progress {
    init(_ report: GhosttyTerminalProgressReport) {
        let value: Int? = report.progress < 0 ? nil : Int(report.progress)
        switch report.state {
        case GHOSTTY_TERMINAL_PROGRESS_STATE_SET: self = .value(value ?? 0)
        case GHOSTTY_TERMINAL_PROGRESS_STATE_ERROR: self = .error(value)
        case GHOSTTY_TERMINAL_PROGRESS_STATE_INDETERMINATE: self = .indeterminate
        case GHOSTTY_TERMINAL_PROGRESS_STATE_PAUSE: self = .paused(value)
        default: self = .removed
        }
    }
}

extension TerminalEvent.ProgramStatus {
    init?(_ report: GhosttyTerminalProgramStatus) {
        let state: State
        switch report.state {
        case GHOSTTY_PROGRAM_STATUS_STATE_IDLE: state = .idle
        case GHOSTTY_PROGRAM_STATUS_STATE_WORKING: state = .working
        case GHOSTTY_PROGRAM_STATUS_STATE_DONE: state = .done
        case GHOSTTY_PROGRAM_STATUS_STATE_BLOCKED: state = .blocked
        case GHOSTTY_PROGRAM_STATUS_STATE_ERROR: state = .error
        case GHOSTTY_PROGRAM_STATUS_STATE_CLEAR: state = .clear
        // A later version's state: the header says to ignore what we do not
        // know rather than guess.
        default: return nil
        }
        let need: Need
        switch report.kind {
        case GHOSTTY_PROGRAM_STATUS_KIND_PERMISSION: need = .permission
        case GHOSTTY_PROGRAM_STATUS_KIND_QUESTION: need = .question
        case GHOSTTY_PROGRAM_STATUS_KIND_AUTH: need = .auth
        default: need = .none
        }
        self.init(
            state: state,
            need: need,
            progress: report.progress < 0 ? nil : Int(report.progress),
            id: String(copying: report.id),
            app: String(copying: report.app),
            title: String(copying: report.title),
            message: String(copying: report.message)
        )
    }
}

extension TerminalEvent.CommandStep {
    init?(_ event: GhosttyTerminalSemanticPrompt) {
        switch event.kind {
        case GHOSTTY_SEMANTIC_PROMPT_PROMPT_START: self = .promptStarted
        case GHOSTTY_SEMANTIC_PROMPT_INPUT_START: self = .inputStarted
        case GHOSTTY_SEMANTIC_PROMPT_OUTPUT_START:
            self = .outputStarted(command: String(copying: event.command))
        case GHOSTTY_SEMANTIC_PROMPT_COMMAND_END:
            self = .finished(exitCode: event.has_exit_code ? event.exit_code : nil)
        default: return nil
        }
    }
}
