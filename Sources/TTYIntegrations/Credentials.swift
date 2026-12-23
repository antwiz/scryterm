import Foundation

/// A command-line tool the user already signed in with, found by absolute
/// path once and run with no shell, a fixed environment and a timeout.
///
/// Scry never asks for a token, stores one, or reads a CLI's config file
/// for it: it asks the CLI, which knows where its own login lives (a
/// keychain, usually). The answer stays in memory for the session.
public struct CommandLineTool: Sendable, Equatable {
    public let path: String

    public init(path: String) { self.path = path }

    /// Where Homebrew, MacPorts and a user install put tools. A Finder
    /// launch has the bare system `PATH`, so the app's own is no help.
    public static func locate(_ name: String, home: String = NSHomeDirectory()) -> CommandLineTool? {
        let folders = [
            "/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin", home + "/.local/bin", home + "/bin", "/usr/bin",
        ]
        let fm = FileManager.default
        return folders.map { $0 + "/" + name }.first(where: fm.isExecutableFile(atPath:)).map(CommandLineTool.init)
    }

    /// Runs the tool and returns what it printed, or nil when it failed,
    /// was not signed in, or took longer than `timeout`.
    public func run(_ arguments: [String], timeout: TimeInterval = 8) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        // Only what a CLI needs to find its own login: no inherited
        // variables that could point it at another account or host.
        let home = NSHomeDirectory()
        process.environment = [
            "HOME": home, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin",
            "LANG": "en_US.UTF-8", "NO_COLOR": "1", "GH_PROMPT_DISABLED": "1", "GLAB_NO_PROMPT": "1",
            "USER": NSUserName(),
        ]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Tokens borrowed from `gh` and `glab`, one per host, asked for once and
/// forgotten once the host refuses it, or refuses to answer without one.
///
/// **A token goes only to the host it belongs to.** A repository's remote
/// can name any server; the token asked for is always that exact host's,
/// so a remote at `evil.example` never receives github.com's. A host the
/// CLI has no login for gets no token at all.
public actor Credentials {
    public enum Kind: String, Sendable { case github, gitlab }

    public typealias Lookup = @Sendable (_ kind: Kind, _ host: String) -> String?

    private let lookup: Lookup
    private var cache: [String: String?] = [:]

    public init(lookup: @escaping Lookup = Credentials.fromCommandLine) {
        self.lookup = lookup
    }

    public func token(_ kind: Kind, host: String) -> String? {
        let key = kind.rawValue + "|" + host.lowercased()
        if let known = cache[key] { return known }
        let token = lookup(kind, host.lowercased()).flatMap { $0.isEmpty ? nil : $0 }
        cache[key] = token
        return token
    }

    /// The server refused it: ask the CLI again next time, in case the
    /// user has signed in since.
    public func forget(_ kind: Kind, host: String) {
        cache.removeValue(forKey: kind.rawValue + "|" + host.lowercased())
    }

    public static let fromCommandLine: Lookup = { kind, host in
        switch kind {
        case .github:
            CommandLineTool.locate("gh")?.run(["auth", "token", "--hostname", host])
        case .gitlab:
            CommandLineTool.locate("glab")?.run(["config", "get", "token", "--host", host])
        }
    }
}
