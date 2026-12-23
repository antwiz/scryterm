import Darwin
import Foundation
import Testing

@testable import TTYControl

private func socketPath() -> String {
    (NSTemporaryDirectory() as NSString).appendingPathComponent("ctl-\(UUID().uuidString.prefix(8)).sock")
}

@Test func aRequestTravelsTheSocketWithItsSendersProcess() async throws {
    let path = socketPath()
    let peers = PeerLog()
    let server = ControlServer(path: path) { request, peer in
        await peers.add(peer)
        return ControlResponse(pane: request.pane, text: request.text?.uppercased())
    }
    try server.start()
    defer { server.stop() }

    var request = ControlRequest(.send, pane: "4")
    request.text = "hello"
    let response = try await Task.detached { try ControlSocket.send(request, to: path) }.value
    #expect(response == ControlResponse(pane: "4", text: "HELLO"))
    #expect(await peers.all == [getpid()], "the sender is read from the socket, not taken on its word")

    let attributes = try FileManager.default.attributesOfItem(atPath: path)
    #expect((attributes[.posixPermissions] as? Int) == 0o600)
}

@Test func garbageGetsAnErrorRatherThanSilence() async throws {
    let path = socketPath()
    let server = ControlServer(path: path) { _, _ in ControlResponse() }
    try server.start()
    defer { server.stop() }
    let reply = try await Task.detached { () -> String in
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(descriptor) }
        var address = try ControlSocket.socketAddress(path)
        _ = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        try ControlSocket.writeAll(Data("not json\n".utf8), to: descriptor)
        return String(decoding: try ControlSocket.readLine(from: descriptor, limit: 1 << 20) ?? Data(), as: UTF8.self)
    }.value
    let response = try JSONDecoder().decode(ControlResponse.self, from: Data(reply.utf8))
    #expect(!response.ok)
}

/// A client that gives up -- Ctrl-C, a timeout -- leaves its answer with
/// nowhere to go. Writing it must fail, not raise SIGPIPE, which would end
/// the app; here, the test run.
@Test func aClientThatHangsUpBeforeItsAnswerDoesNotEndTheServer() async throws {
    let path = socketPath()
    let (hungUp, hangUp) = AsyncStream.makeStream(of: Void.self)
    let server = ControlServer(path: path) { request, _ in
        if request.command == .send { for await _ in hungUp { break } }
        return ControlResponse(text: "answer")
    }
    try server.start()
    defer { server.stop() }

    let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
    var address = try ControlSocket.socketAddress(path)
    let connected = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    try #require(connected == 0)
    var line = try JSONEncoder().encode(ControlRequest(.send))
    line.append(UInt8(ascii: "\n"))
    try ControlSocket.writeAll(line, to: descriptor)
    close(descriptor)
    hangUp.yield()
    // Long enough for the answer to be written to nobody.
    try await Task.sleep(for: .milliseconds(200))

    let next = try await Task.detached { try ControlSocket.send(ControlRequest(.list), to: path) }.value
    #expect(next.text == "answer")
}

@Test func aProcessDescendsFromItsAncestorsOnly() {
    #expect(ProcessAncestry.descends(getpid(), from: [getpid()]))
    #expect(ProcessAncestry.descends(getpid(), from: [getppid()]))
    #expect(!ProcessAncestry.descends(getpid(), from: [999_999]))
    #expect(ProcessAncestry.parent(of: getpid()) == getppid())
}

@Test func aPanesOwnSocketWinsOverSearching() {
    #expect(ControlSocket.find(environment: [ControlSocket.socketVariable: "/tmp/mine.sock"]) == "/tmp/mine.sock")
}

@Test func requestsLeaveOutWhatTheyDoNotUse() throws {
    let json = String(decoding: try JSONEncoder().encode(ControlRequest(.list)), as: UTF8.self)
    #expect(json == #"{"command":"list"}"#)
}

private actor PeerLog {
    var all: [pid_t] = []
    func add(_ pid: pid_t) { all.append(pid) }
}

@Test func aReportedWriteAndAPanesCheckoutTravelAsJSON() throws {
    var request = ControlRequest(.wrote)
    request.paths = ["/work/ferry/Router.swift"]
    let decoded = try JSONDecoder().decode(ControlRequest.self, from: JSONEncoder().encode(request))
    #expect(decoded.command == .wrote)
    #expect(decoded.paths == ["/work/ferry/Router.swift"])
}

/// The count comes from whoever connected, and anything can be written there.
@Test func aReadOfFewerThanNoLinesIsEmptyRatherThanACrash() {
    var request = ControlRequest(.read)
    let text = "one\ntwo\nthree\n\n"
    #expect(request.selection(of: text, visibleRows: 2) == "two\nthree")
    for (lines, expected) in [(1, "three"), (0, ""), (-1, ""), (.min, ""), (.max, "one\ntwo\nthree")] {
        request.lines = lines
        #expect(request.selection(of: text, visibleRows: 2) == expected)
    }
    request.all = true
    #expect(request.selection(of: text, visibleRows: 2) == text)
}
