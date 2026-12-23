import Foundation
import Testing

@testable import TTYPty

private let shipped = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("shell-integration")

@Test func zshIsPointedAtTheShippedStartupFile() {
    let configuration = ShellIntegration.apply(
        to: .init(executable: "/bin/zsh", arguments: ["-zsh"]), resources: shipped, environment: [:]
    )
    #expect(configuration.environment["ZDOTDIR"] == shipped.appendingPathComponent("zsh").path)
    #expect(configuration.environment["SCRY_ZSH_ZDOTDIR"] == nil, "nothing to put back")
}

@Test func theUsersOwnZdotdirIsKeptToPutBack() {
    let configuration = ShellIntegration.apply(
        to: .init(executable: "/bin/zsh"), resources: shipped, environment: ["ZDOTDIR": "/Users/me/.zsh"]
    )
    #expect(configuration.environment["SCRY_ZSH_ZDOTDIR"] == "/Users/me/.zsh")
}

@Test func bashIsGivenTheShippedStartupFile() {
    let startup = shipped.appendingPathComponent("bash/startup.bash").path
    let login = ShellIntegration.apply(
        to: .init(executable: "/bin/bash", arguments: ["-bash"]), resources: shipped, environment: [:])
    #expect(login.arguments == ["bash", "--rcfile", startup], "no dash, or bash would ignore the file")
    #expect(login.environment["SCRY_BASH_STARTUP"] == "login")
    #expect(ShellIntegration.isApplied(to: login))

    let ordinary = ShellIntegration.apply(
        to: .init(executable: "/bin/bash"), resources: shipped, environment: [:])
    #expect(ordinary.environment["SCRY_BASH_STARTUP"] == "interactive")
}

@Test func aBashAskedForSomethingInParticularIsLeftAlone() {
    let script = PtyProcess.Configuration(executable: "/bin/bash", arguments: ["bash", "-c", "true"])
    let configuration = ShellIntegration.apply(to: script, resources: shipped, environment: [:])
    #expect(configuration.arguments == script.arguments)
    #expect(configuration.environment.isEmpty)
    #expect(!ShellIntegration.isApplied(to: configuration))
}

@Test func aShellWithNoWayInIsLeftAlone() {
    let fish = PtyProcess.Configuration(executable: "/opt/homebrew/bin/fish", arguments: ["-fish"])
    let configuration = ShellIntegration.apply(to: fish, resources: shipped, environment: [:])
    #expect(configuration.arguments == fish.arguments)
    #expect(configuration.environment.isEmpty)
    #expect(!ShellIntegration.isApplied(to: configuration))
}

/// Output collected off the pty's read queue.
private final class Output: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes: [UInt8] = []
    func append(_ buffer: UnsafeRawBufferPointer) { lock.withLock { bytes.append(contentsOf: buffer) } }
    var text: String { lock.withLock { String(decoding: bytes, as: UTF8.self) } }
}

private let prompt = "\u{1B}]133;B\u{07}"
private func began(_ encoded: String) -> String { "\u{1B}]133;C;cmdline_url=\(encoded)\u{07}" }
private func ended(_ status: Int) -> String { "\u{1B}]133;D;\(status)\u{07}" }

/// A real shell with the integration, on a pty, in a home of its own so that
/// a test does not depend on anyone's dotfiles.
private final class IntegratedShell {
    let home: URL
    let output = Output()
    private let process: PtyProcess

    /// `files` are written under the home, folders and all, and `~` in a
    /// value of `environment` is that home.
    init(
        _ executable: String, arguments: [String]? = nil, files: [String: String] = [:],
        environment: [String: String] = [:]
    ) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        home = folder
        for (name, text) in files {
            let file = folder.appendingPathComponent(name)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var variables = environment.mapValues { $0.replacingOccurrences(of: "~", with: folder.path) }
        variables["HOME"] = folder.path
        // Whoever runs the tests may set these; each test says what it wants.
        variables["HISTFILE"] = folder.appendingPathComponent("history").path
        let name = URL(fileURLWithPath: executable).lastPathComponent
        let configuration = ShellIntegration.apply(
            to: .init(
                executable: executable, arguments: arguments ?? ["-\(name)"], environment: variables),
            resources: shipped, environment: [:])
        process = try PtyProcess(
            configuration, size: PtySize(columns: 200, rows: 24, cellWidthPx: 8, cellHeightPx: 17),
            onOutput: { [output] in output.append($0) }, onExit: { _ in })
    }

    deinit {
        process.terminate()
        try? FileManager.default.removeItem(at: home)
    }

    func waitFor(_ text: String, times: Int = 1) async throws -> Bool {
        for _ in 0..<250 {
            if output.text.components(separatedBy: text).count > times { return true }
            try await Task.sleep(for: .milliseconds(20))
        }
        return false
    }

    /// Runs `line` at the next prompt and waits for the prompt after it.
    /// Returns what came between.
    func run(_ line: String) async throws -> String {
        try #require(await waitFor(prompt), "a prompt, marked to where input starts")
        let before = output.text
        let prompts = before.components(separatedBy: prompt).count - 1
        try process.pty.write(line + "\r")
        try #require(await waitFor(prompt, times: prompts + 1), "another prompt after \(line)")
        return String(output.text.dropFirst(before.count))
    }
}

// MARK: - zsh

@Test func zshReportsPromptsCommandsTheirStatusAndTheDirectory() async throws {
    let shell = try IntegratedShell(
        "/bin/zsh", files: [".zshenv": "export MINE=yes\n", ".zshrc": "PS1='$ '\n"])
    let said = try await shell.run("echo $MINE; false")
    #expect(said.contains(began("echo%20%24MINE%3B%20false")))
    #expect(said.contains(ended(1)), "and how it ended")
    #expect(said.contains("yes"), "the user's own .zshenv still ran")
    #expect(try await shell.run("cd /usr/bin").contains("/usr/bin\u{07}"), "and where it went")
}

/// Prints ZDOTDIR, and anything of the startup file's left behind.
private let zshState =
    #"print "[${ZDOTDIR-unset}][${SCRY_ZSH_ZDOTDIR-gone}][${(k)parameters[(I)_scry_zsh*]}][$RC][$MINE]""#

@Test func zshWithNoZdotdirReadsTheHomeFolder() async throws {
    let shell = try IntegratedShell("/bin/zsh", files: [".zshenv": "MINE=env\n", ".zshrc": "RC=home\n"])
    #expect(try await shell.run(zshState).contains("[unset][gone][][home][env]"))
}

@Test func zshReadsTheUsersOwnZdotdir() async throws {
    let shell = try IntegratedShell(
        "/bin/zsh",
        files: [
            "z/.zshenv": "MINE=env\n", "z/.zprofile": "RC=profile\n", "z/.zshrc": "RC+=,rc\n",
            "z/.zlogin": "RC+=,login\n", ".zshenv": "MINE=wrong\n", ".zshrc": "RC=wrong\n",
        ], environment: ["ZDOTDIR": "~/z"])
    #expect(
        try await shell.run(zshState).contains("[\(shell.home.path)/z][gone][][profile,rc,login][env]"))
}

/// Set but empty is not unset: zsh then looks in `/`, and not at home.
@Test func zshKeepsAnEmptyZdotdirEmpty() async throws {
    let shell = try IntegratedShell(
        "/bin/zsh", files: [".zshenv": "MINE=wrong\n", ".zshrc": "RC=wrong\n"],
        environment: ["ZDOTDIR": ""])
    #expect(try await shell.run(zshState).contains("[][gone][][][]"))
}

@Test func zshWithoutAZshenvStartsQuietly() async throws {
    let shell = try IntegratedShell("/bin/zsh", files: [".zshrc": "RC=home\n"])
    #expect(try await shell.run(zshState).contains("[unset][gone][][home][]"))
    #expect(!shell.output.text.contains("no such file"))
}

@Test func aZshenvMayMoveZdotdir() async throws {
    let shell = try IntegratedShell(
        "/bin/zsh",
        files: [".zshenv": "ZDOTDIR=$HOME/moved\n", "moved/.zshrc": "RC=moved\n", ".zshrc": "RC=wrong\n"])
    #expect(try await shell.run(zshState).contains("[\(shell.home.path)/moved][gone][][moved][]"))
}

@Test(arguments: [
    "return 3",
    "print ${*nonsense*}",
    "if then fi (",
    "setopt no_unset; print $nope; setopt unset",
    "setopt err_exit; [[ -f /nope ]] && true; unsetopt err_exit",
    "alias builtin='echo BAD' unset='echo BAD' source='echo BAD' local='echo BAD'",
    "setopt ksh_arrays sh_word_split glob_subst",
])
func theIntegrationLoadsWhateverTheUsersZshenvDoes(_ contents: String) async throws {
    let shell = try IntegratedShell("/bin/zsh", files: [".zshenv": contents + "\n", ".zshrc": "RC=home\n"])
    let said = try await shell.run("false")
    #expect(said.contains(began("false")))
    #expect(said.contains(ended(1)))
    #expect(try await shell.run("echo \"[$RC]\"").contains("[home]"), "and zsh went on to the .zshrc")
}

@Test func aZshThatIsNotInteractiveRunsTheUsersZshenvAndNothingElse() async throws {
    let shell = try IntegratedShell(
        "/bin/zsh",
        arguments: [
            "zsh", "-c", zshState + "; print \"<${+functions[_scry_precmd]}>\"; print finished",
        ], files: [".zshenv": "MINE=env\n", ".zshrc": "RC=wrong\n"])
    try #require(await shell.waitFor("finished"))
    #expect(shell.output.text.contains("[unset][gone][][][env]"))
    #expect(shell.output.text.contains("<0>"))
    #expect(!shell.output.text.contains("\u{1B}]133"))
}

// MARK: - bash

/// The bash every Mac has is 3.2, so that is the one these run.
@Test func bashReportsPromptsCommandsTheirStatusAndTheDirectory() async throws {
    let shell = try IntegratedShell("/bin/bash", files: [".bash_profile": "MINE=yes\nPS1='$ '\n"])
    let said = try await shell.run("echo $MINE; false")
    #expect(said.contains(began("echo%20%24MINE%3B%20false")), "the whole line, not its first command")
    #expect(said.contains(ended(1)))
    #expect(said.contains("yes"))
    #expect(try await shell.run("echo é").contains(began("echo%20%C3%A9")))
    #expect(try await shell.run("cd /usr/bin").contains("/usr/bin\u{07}"))
    let empty = try await shell.run("")
    #expect(!empty.contains("133;C") && !empty.contains("133;D"), "an empty line is no command")
}

@Test func aLoginBashReadsTheFirstOfItsProfiles() async throws {
    let shell = try IntegratedShell(
        "/bin/bash", files: [".bash_login": "F=login\n", ".profile": "F=wrong\n", ".bashrc": "F=wrong\n"])
    let said = try await shell.run("echo \"[$F][${SCRY_BASH_STARTUP-gone}][${_scry_startup-gone}]\"")
    #expect(said.contains("[login][gone][gone]"))
}

@Test func anOrdinaryBashReadsItsBashrc() async throws {
    let shell = try IntegratedShell(
        "/bin/bash", arguments: ["bash"], files: [".bash_profile": "F=wrong\n", ".bashrc": "F=rc\n"])
    #expect(try await shell.run("echo \"[$F]\"").contains("[rc]"))
}

/// A companion withholds by the line it is told, so a line that is not in
/// the history must be told as none and never as the one before it.
@Test func bashNamesNoCommandRatherThanTheWrongOne() async throws {
    let shell = try IntegratedShell(
        "/bin/bash", files: [".bash_profile": "HISTCONTROL=ignorespace:ignoredups\nPS1='$ '\n"])
    #expect(try await shell.run("echo first").contains(began("echo%20first")))
    let hidden = try await shell.run(" echo hidden")
    #expect(hidden.contains("\u{1B}]133;C\u{07}"))
    #expect(!hidden.contains("cmdline_url"))
}

@Test func bashKeepsItsMarksOutOfARedirectedLoop() async throws {
    let shell = try IntegratedShell("/bin/bash", files: [".bash_profile": "PS1='$ '\n"])
    let said = try await shell.run("for i in 1; do echo $i; done > ~/list")
    #expect(said.contains("133;C;"))
    #expect(try String(contentsOf: shell.home.appendingPathComponent("list"), encoding: .utf8) == "1\n")
}

@Test func bashKeepsTheUsersPromptCommandAndDebugTrap() async throws {
    let shell = try IntegratedShell(
        "/bin/bash",
        files: [
            ".bash_profile": """
            theme() { SAW=$?; PS1='$ '; }
            PROMPT_COMMAND='theme;'
            trap 'TRAPPED="it'\\''s run"' DEBUG

            """
        ])
    #expect(try await shell.run("false").contains(ended(1)))
    #expect(try await shell.run("echo \"[$SAW][$TRAPPED]\"").contains("[1][it's run]"))
    _ = try await shell.run("trap 'LATER=yes' DEBUG")
    #expect(try await shell.run("echo \"[$LATER]\"").contains("[yes]"), "a trap set later runs")
    #expect(try await shell.run("false").contains(ended(1)), "and does not end the reports")
    _ = try await shell.run("PROMPT_COMMAND=\"true;$PROMPT_COMMAND\"")
    #expect(!(try await shell.run("")).contains("133;C"), "a hook put in front is not a command")
}

@Test func bashStillKnowsTheLastArgumentAndStatus() async throws {
    let shell = try IntegratedShell("/bin/bash", files: [".bash_profile": "PS1='$ '\n"])
    _ = try await shell.run("echo a b")
    #expect(try await shell.run("echo \"[$_]\"").contains("[b]"))
    _ = try await shell.run("false")
    #expect(try await shell.run("echo \"[$?]\"").contains("[1]"))
}

@Test(arguments: [
    "return 3",
    "if then (",
    "set -u; echo $nope",
    "set -e",
    "alias builtin='echo BAD' history='echo BAD' local='echo BAD' trap='echo BAD' source='echo BAD'",
    "PROMPT_COMMAND=(true)",
])
func theIntegrationLoadsWhateverTheUsersProfileDoes(_ contents: String) async throws {
    let shell = try IntegratedShell("/bin/bash", files: [".bash_profile": "PS1='$ '\n" + contents + "\n"])
    let said = try await shell.run("echo ok")
    #expect(said.contains(began("echo%20ok")))
    #expect(said.contains(ended(0)))
}
