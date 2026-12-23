import Darwin
import Foundation
import Testing

@testable import TTYPty

/// A TCP listener on an ephemeral loopback port, and its port.
private func listen() throws -> (fd: Int32, port: Int) {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    try #require(fd >= 0)
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    address.sin_port = 0
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let bound = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, length) }
    }
    try #require(bound == 0 && Darwin.listen(fd, 4) == 0)
    _ = withUnsafeMutablePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
    }
    return (fd, Int(UInt16(bigEndian: address.sin_port)))
}

private func connect(to port: Int) throws -> Int32 {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    address.sin_port = UInt16(port).bigEndian
    let connected = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
    try #require(connected == 0)
    return fd
}

@Test func aListeningPortAndAConnectionToItAreReadFromTheProcessItself() throws {
    let (server, port) = try listen()
    let client = try connect(to: port)
    defer {
        close(client)
        close(server)
    }
    let sockets = ProcessInspector.sockets(of: getpid())
    let listening = sockets.filter { $0.state == .listening && $0.local.port == port }
    #expect(listening.count == 1)
    #expect(listening.first?.local.isLoopback == true)
    // The client's end, connected to the port.
    #expect(sockets.contains { $0.state == .established && $0.remote?.port == port && $0.remote?.isLoopback == true })
}

@Test func aChildsNameAndArgumentsAreRead() throws {
    let child = Foundation.Process()
    child.executableURL = URL(fileURLWithPath: "/bin/sleep")
    child.arguments = ["5"]
    try child.run()
    defer { child.terminate() }

    #expect(ProcessInspector.descendants(of: getpid()).contains(child.processIdentifier))
    let info = try #require(ProcessInspector.process(child.processIdentifier))
    #expect(info.name == "sleep")
    #expect(info.arguments == ["/bin/sleep", "5"])
    #expect(info.parent == getpid())
}

@Test func aProcessThatIsGoneReadsAsNothing() {
    #expect(ProcessInspector.process(999_999) == nil)
    #expect(ProcessInspector.sockets(of: 999_999).isEmpty)
}

@Test func aProcessSaysWhenItStarted() throws {
    let before = Date()
    let child = Process()
    child.executableURL = URL(fileURLWithPath: "/bin/sleep")
    child.arguments = ["30"]
    try child.run()
    defer { child.terminate() }
    let started = try #require(ProcessInspector.process(child.processIdentifier)).started
    #expect(started.timeIntervalSince(before) > -1 && started.timeIntervalSince(before) < 10)
}
