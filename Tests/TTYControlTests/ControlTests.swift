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
