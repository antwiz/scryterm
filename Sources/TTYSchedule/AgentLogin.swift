import Foundation

/// Whether an agent's CLI is signed in, as the CLI itself reports it.
///
/// Scry never signs an agent in, stores a token or reads a credentials
/// file. It runs the CLI the user signed in to, and asks the CLI: a
/// terminal that held agents' tokens would be one more place for them to
/// leak.
public enum AgentLogin: Sendable, Equatable {
    case signedIn
    case signedOut
    /// The agent has no status command Scry has checked, is not installed,
    /// or did not answer in time. A run goes ahead.
    case unknown
}

extension Agent {
    /// What signs the agent in, typed into a tab for the user to finish.
    public var signInCommand: String? {
        switch self {
        case .claude: "claude auth login"
        case .codex: "codex login"
        case .gemini: nil
        }
    }

    /// How to ask, for the agents whose answer has been checked against the
    /// real CLI. `claude auth status` exits 1 when signed out, and its JSON
    /// says `"loggedIn": false` for an expired login as well as a missing
    /// one. Codex documents `codex login status` without its output.
    var loginStatusArguments: [String]? {
        self == .claude ? ["auth", "status", "--json"] : nil
    }

    /// What the status command's exit and output say.
    static func login(status: Int32, output: Data) -> AgentLogin {
        guard let object = try? JSONSerialization.jsonObject(with: output) as? [String: Any],
            let signedIn = object["loggedIn"] as? Bool
        else { return .unknown }
        return signedIn && status == 0 ? .signedIn : .signedOut
    }

    /// The command line the login shell runs: the CLI where Scry found it,
    /// else by name for the shell's own `PATH` to find, between two
    /// record-separator bytes (`\036`) that mark its output off from
    /// whatever the shell's startup files print around it.
    func loginStatusLine(path: String?) -> String? {
        guard let arguments = loginStatusArguments else { return nil }
        let program = path.map(Shell.quote) ?? executable
        let command = ([program] + arguments).joined(separator: " ")
        return "printf '\\036'; \(command); s=$?; printf '\\036'; exit $s"
    }

    /// The status command's own output, from between the fences.
    static func fenced(_ output: Data) -> Data? {
        let parts = output.split(separator: 0x1E, omittingEmptySubsequences: false)
        guard parts.count >= 3 else { return nil }
        return Data(parts[parts.count - 2])
    }

    /// Asks the CLI. Blocks for as long as the CLI takes, up to `timeout`,
    /// so it runs off the main thread.
    ///
    /// It asks through the user's login shell, interactive, as a run's tab
    /// starts it: what signs the CLI in can come from the shell's startup
    /// files -- an API key, another config folder, a cloud provider's
    /// variables or a key helper -- and a CLI asked in a bare environment
    /// says signed out when the run itself would start. The shell starts
    /// from only what it needs to find its own files, so nothing of Scry's
    /// points the CLI at another account. Nothing is read or kept but the
    /// one answer, and the environment is never logged.
    public func checkLogin(
        timeout: TimeInterval = 10, home: String = NSHomeDirectory(), shell: String = Self.loginShell
    ) -> AgentLogin {
        guard let line = loginStatusLine(path: locate(home: home)) else { return .unknown }
        let name = (shell as NSString).lastPathComponent
        let environment = [
            "HOME": home, "USER": NSUserName(), "LOGNAME": NSUserName(), "SHELL": shell,
            "LANG": "en_US.UTF-8", "TERM": "dumb", "NO_COLOR": "1", "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
        ]
        guard
            let result = BoundedCommand.run(
                shell, arguments: ["-" + name, "-i", "-c", line], environment: environment, timeout: timeout),
            !result.timedOut, let status = result.status, let output = Self.fenced(result.output)
        else { return .unknown }
        return Self.login(status: status, output: output)
    }

    /// The user's login shell, as a pane starts it.
    public static var loginShell: String {
        ProcessInfo.processInfo.environment["SHELL"]
            ?? getpwuid(getuid()).flatMap { $0.pointee.pw_shell }.map { String(cString: $0) } ?? "/bin/zsh"
    }
}
