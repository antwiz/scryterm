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
    #expect(configuration.environment["SPRITTY_ZSH_ZDOTDIR"] == nil, "nothing to put back")
}

@Test func theUsersOwnZdotdirIsKeptToPutBack() {
    let configuration = ShellIntegration.apply(
        to: .init(executable: "/bin/zsh"), resources: shipped, environment: ["ZDOTDIR": "/Users/me/.zsh"]
    )
    #expect(configuration.environment["SPRITTY_ZSH_ZDOTDIR"] == "/Users/me/.zsh")
}

@Test func aShellWithNoWayInIsLeftAlone() {
    let bash = PtyProcess.Configuration(executable: "/bin/bash", arguments: ["-bash"])
    #expect(ShellIntegration.apply(to: bash, resources: shipped, environment: [:]).environment.isEmpty)
}

/// Output collected off the pty's read queue.
private final class Output: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes: [UInt8] = []
    func append(_ buffer: UnsafeRawBufferPointer) { lock.withLock { bytes.append(contentsOf: buffer) } }
    var text: String { lock.withLock { String(decoding: bytes, as: UTF8.self) } }
}

@Test func zshReportsPromptsCommandsAndTheirStatus() async throws {
    // A home of our own, so the test does not depend on anyone's dotfiles,
    // with a .zshenv of its own to show the user's still runs.
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    try "export MINE=yes\n".write(to: home.appendingPathComponent(".zshenv"), atomically: true, encoding: .utf8)
    try "PS1='$ '\n".write(to: home.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)

    var configuration = PtyProcess.Configuration(
        executable: "/bin/zsh", arguments: ["-zsh"], environment: ["HOME": home.path])
    configuration = ShellIntegration.apply(to: configuration, resources: shipped, environment: [:])
    let output = Output()
    let process = try PtyProcess(
        configuration, size: PtySize(columns: 80, rows: 24, cellWidthPx: 8, cellHeightPx: 17),
        onOutput: { output.append($0) }, onExit: { _ in }
    )
    defer { process.terminate() }

    func waitFor(_ text: String) async throws -> Bool {
        for _ in 0..<150 {
            if output.text.contains(text) { return true }
            try await Task.sleep(for: .milliseconds(20))
        }
        return false
    }
    #expect(try await waitFor("\u{1B}]133;B\u{07}"), "a prompt, marked to where input starts")
    try process.pty.write("echo $MINE; false\r")
    #expect(try await waitFor("\u{1B}]133;C;cmdline_url=echo%20%24MINE%3B%20false\u{07}"))
    #expect(try await waitFor("\u{1B}]133;D;1\u{07}"), "and how it ended")
    #expect(output.text.contains("yes"), "the user's own .zshenv still ran")
}
