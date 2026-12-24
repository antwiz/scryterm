import Darwin
import Foundation
import Testing

@testable import TTYPty

/// Runs `command` until the tty looks as `expected`, or five seconds pass.
private func readsPassword(_ command: [String], becomes expected: Bool, after ready: String? = nil) throws -> Bool {
    let output = Output()
    var configuration = PtyProcess.Configuration(executable: command[0], arguments: command)
    configuration.environment = ["HOME": NSTemporaryDirectory(), "ZDOTDIR": "/var/empty", "LESS": ""]
    let process = try PtyProcess(
        configuration, size: PtySize(columns: 80, rows: 24),
        onOutput: { output.append($0) }, onExit: { _ in })
    defer { process.kill() }
    let deadline = Date().addingTimeInterval(5)
    while Date() < deadline {
        if ready.map({ output.text.contains($0) }) ?? true, process.isReadingPassword == expected { return true }
        Thread.sleep(forTimeInterval: 0.01)
    }
    return false
}

private final class Output: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes: [UInt8] = []
    func append(_ buffer: UnsafeRawBufferPointer) { lock.withLock { bytes.append(contentsOf: buffer) } }
    var text: String { lock.withLock { String(decoding: bytes, as: UTF8.self) } }
}

@Test(arguments: [
    ["/bin/bash", "-c", "read -s -p secret: x"],
    ["/bin/zsh", "-fc", "read -s x"],
    ["/usr/bin/openssl", "passwd"],
])
func aPasswordPromptIsSeen(_ command: [String]) throws {
    #expect(try readsPassword(command, becomes: true))
}

/// Each turns echo off as well, once it has drawn what it is waited for.
@Test(arguments: [
    (["/bin/zsh", "-fi"], "%"),
    (["/bin/bash", "--norc", "-i"], "$"),
    (["/usr/bin/less", "/etc/services"], "Network services"),
    (["/bin/sh", "-c", "echo ready; exec cat"], "ready"),
])
func whatReadsKeysWithoutEchoIsNotAPasswordPrompt(_ command: [String], ready: String) throws {
    #expect(try readsPassword(command, becomes: false, after: ready))
}

/// `sudo` with `pwfeedback`, by its modes: running it would ask for a real
/// password.
@Test func aPromptThatShowsAsterisksIsSeen() {
    var modes = termios()
    modes.c_iflag = tcflag_t(ICRNL)
    modes.c_oflag = tcflag_t(OPOST)
    modes.c_lflag = tcflag_t(ISIG)
    #expect(modes.readsPassword)
    // libedit: Python's and sqlite3's prompts.
    modes.c_iflag |= tcflag_t(INLCR)
    #expect(!modes.readsPassword)
    // zsh and less.
    modes.c_iflag = tcflag_t(ICRNL)
    modes.c_lflag |= tcflag_t(IEXTEN)
    #expect(!modes.readsPassword)
}

@Test func aClosedTTYReadsNoPassword() throws {
    let pty = try Pty(size: PtySize(columns: 80, rows: 24))
    pty.close()
    #expect(!pty.isReadingPassword)
}
