import Foundation
import Testing

@testable import TTYPty

@Test func sshConnectsToItsFirstArgumentThatIsNotAnOption() {
    #expect(RemoteHost.destination(of: ["ssh", "prod-1"]) == "prod-1")
    #expect(RemoteHost.destination(of: ["/usr/bin/ssh", "deploy@prod-1.example.com"]) == "prod-1.example.com")
    #expect(RemoteHost.destination(of: ["ssh", "-p", "2222", "-i", "~/.ssh/k", "db"]) == "db")
    #expect(RemoteHost.destination(of: ["ssh", "-p2222", "-tt", "db", "uptime"]) == "db")
    #expect(
        RemoteHost.destination(of: ["ssh", "-vJ", "bastion", "inner"]) == "inner",
        "a cluster's last letter takes a value")
    #expect(RemoteHost.destination(of: ["ssh", "-o", "ProxyJump=b", "ssh://me@[::1]:22"]) == "::1")
    #expect(RemoteHost.destination(of: ["mosh", "--ssh", "ssh -p 2", "box"]) == "box")
    #expect(RemoteHost.destination(of: ["vim", "prod-1"]) == nil, "only remote shells")
    #expect(RemoteHost.destination(of: ["ssh", "-p", "2222"]) == nil)
}

@Test func aProcessesArgumentsAreReadFromTheKernel() {
    let arguments = PtyProcess.arguments(of: getpid())
    #expect(arguments?.first == CommandLine.arguments.first)
    #expect(arguments?.count == CommandLine.arguments.count)
}

@Test func theForegroundCommandLineIsWhatTheShellIsRunning() throws {
    let process = try PtyProcess(
        .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", "set -m; sleep 30"]),
        size: PtySize(columns: 80, rows: 24),
        onOutput: { _ in }, onExit: { _ in }
    )
    defer { process.terminate() }
    let deadline = Date().addingTimeInterval(5)
    while process.foregroundProgram != "sleep", Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
    #expect(process.foregroundCommandLine == ["sleep", "30"])
}

@Test func aShellInTheForegroundHasNoCommandLine() throws {
    let printed = DispatchSemaphore(value: 0)
    let process = try PtyProcess(
        .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", "sleep 30 & echo up; wait"]),
        size: PtySize(columns: 80, rows: 24),
        onOutput: { _ in printed.signal() }, onExit: { _ in }
    )
    defer { process.terminate() }
    #expect(printed.wait(timeout: .now() + 5) == .success)
    #expect(process.foregroundCommandLine == nil, "its job is in the background")
}
