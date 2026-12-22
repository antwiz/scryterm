import Darwin
import Foundation
import Testing

@testable import TTYIntegrations

private func fixture(_ name: String) -> Data {
    try! Data(contentsOf: Bundle.module.url(forResource: "Fixtures/" + name, withExtension: nil)!)
}

/// A unix socket server that answers each connection with the next canned
/// response, as an engine would, and records the request lines it got.
private final class SocketServer: @unchecked Sendable {
    let path: String
    private let fd: Int32
    private let lock = NSLock()
    private var _requests: [String] = []

    init(responses: [String]) throws {
        path = "/tmp/scry-\(UUID().uuidString.prefix(8)).sock"
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            let bytes = Array(path.utf8)
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        _ = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        listen(fd, 8)
        let listener = self.fd
        Thread.detachNewThread { [weak self] in
            for response in responses {
                let client = accept(listener, nil, nil)
                guard client >= 0 else { return }
                var buffer = [UInt8](repeating: 0, count: 4096)
                let count = read(client, &buffer, buffer.count)
                if count > 0 {
                    let line =
                        String(decoding: buffer[0..<count], as: UTF8.self).components(separatedBy: "\r\n").first ?? ""
                    self?.lock.withLock { self?._requests.append(line) }
                }
                let bytes = Array(response.utf8)
                _ = bytes.withUnsafeBufferPointer { write(client, $0.baseAddress, $0.count) }
                close(client)
            }
        }
    }

    var requests: [String] { lock.withLock { _requests } }

    deinit {
        close(fd)
        unlink(path)
    }
}

private func ok(_ body: String) -> String {
    "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\n\r\n" + body
}

struct DockerDiscoveryTests {
    @Test func dockerHostWinsAndOnlyAUnixOneIsUsed() {
        let found = DockerEngine.locate(environment: ["DOCKER_HOST": "unix:///tmp/x.sock"], home: "/h") { _ in true }
        #expect(found?.socket == "/tmp/x.sock")
        #expect(
            DockerEngine.locate(environment: ["DOCKER_HOST": "tcp://10.0.0.5:2375"], home: "/h") { _ in true } == nil)
    }

    @Test func theCurrentContextsEndpointIsFoundByName() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("scry-home-\(UUID())").path
        defer { try? FileManager.default.removeItem(atPath: home) }
        let meta = home + "/.docker/contexts/meta/0123abcd"
        try FileManager.default.createDirectory(atPath: meta, withIntermediateDirectories: true)
        try #"{"currentContext":"orbstack"}"#.write(
            toFile: home + "/.docker/config.json", atomically: true, encoding: .utf8)
        try #"{"Name":"orbstack","Endpoints":{"docker":{"Host":"unix:///Users/me/.orbstack/run/docker.sock"}}}"#
            .write(toFile: meta + "/meta.json", atomically: true, encoding: .utf8)
        let engine = DockerEngine.locate(environment: [:], home: home) { _ in true }
        #expect(engine == DockerEngine(socket: "/Users/me/.orbstack/run/docker.sock", name: "OrbStack"))
    }

    @Test func withNoContextTheKnownSocketsAreTriedInOrder() {
        let engine = DockerEngine.locate(environment: [:], home: "/h") { $0 == "/h/.colima/default/docker.sock" }
        #expect(engine?.name == "Colima")
        #expect(DockerEngine.locate(environment: [:], home: "/h") { _ in false } == nil)
    }
}

struct DockerParsingTests {
    @Test func containersAreReadWithComposeLabelsHealthPortsAndVolumes() {
        let containers = DockerClient.containers(from: fixture("docker/containers.json"))
        #expect(containers.map(\.name) == ["scry-dev-postgres-1", "scry-dev-worker-1", "old-redis"])
        let postgres = containers[0]
        #expect(postgres.health == .healthy)
        #expect(postgres.ports == [DockerContainer.Port(host: 5432, container: 5432)], "v4 and v6 are one port")
        #expect(postgres.project == "scry-dev")
        #expect(postgres.workingDirectory == "/Users/me/scry")
        #expect(postgres.hasVolumes)
        #expect(containers[1].isFailing)
        #expect(containers[2].exitCode == 137)
    }

    @Test func imagesAreSummedWithTheDanglingOnesApart() {
        let images = DockerClient.images(from: fixture("docker/images.json"))
        #expect(images == DockerImages(count: 3, bytes: 1_550_000_100, dangling: 2, danglingBytes: 1_300_000_100))
    }
}

struct UnixSocketTests {
    @Test func theAPIVersionIsNegotiatedAndPrefixedToWhatFollows() async throws {
        let containers = String(decoding: fixture("docker/containers.json"), as: UTF8.self)
        let server = try SocketServer(responses: [
            ok(#"{"ApiVersion":"1.47"}"#), ok(containers),
            ok(String(decoding: fixture("docker/images.json"), as: UTF8.self)),
        ])
        let client = try await DockerClient.connect(DockerEngine(socket: server.path, name: "Docker"))
        let snapshot = try await client.snapshot()
        #expect(snapshot.containers.count == 3)
        #expect(snapshot.images?.count == 3)
        #expect(
            server.requests == [
                "GET /version HTTP/1.1", "GET /v1.47/containers/json?all=1 HTTP/1.1", "GET /v1.47/images/json HTTP/1.1",
            ])
    }

    @Test func aChunkedEventStreamIsYieldedLineByLine() async throws {
        let first = #"{"Type":"container","Action":"start"}"# + "\n"
        let second = #"{"Type":"container","Action":"die"}"# + "\n"
        func chunk(_ text: String) -> String { String(text.utf8.count, radix: 16) + "\r\n" + text + "\r\n" }
        let response =
            "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n" + chunk(first) + chunk(String(second.prefix(10)))
            + chunk(String(second.dropFirst(10))) + "0\r\n\r\n"
        let server = try SocketServer(responses: [response])
        let transport = UnixSocketTransport(path: server.path)
        var lines: [String] = []
        for try await line in transport.stream(HTTPRequest("GET", URL(string: "http://localhost/events")!)) {
            lines.append(line)
        }
        #expect(lines == [first.trimmingCharacters(in: .newlines), second.trimmingCharacters(in: .newlines)])
    }

    /// A pair of connected sockets: the stream's, and the engine's end.
    private func pair() throws -> (ours: Int32, theirs: Int32) {
        var ends: [Int32] = [-1, -1]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
        return (ends[0], ends[1])
    }

    private func isShutDown(_ descriptor: Int32) -> Bool {
        var byte: UInt8 = 0
        return recv(descriptor, &byte, 1, MSG_DONTWAIT) == 0
    }

    /// Closed under a reader, the number may be another file by its next
    /// read.
    @Test func cancellingAStreamLeavesItsDescriptorToTheReader() throws {
        let (ours, theirs) = try pair()
        defer { close(theirs) }
        let box = FDBox()
        box.set(ours)
        #expect(!isShutDown(ours))
        box.cancel()
        #expect(isShutDown(ours), "a blocked read wakes")
        #expect(fcntl(ours, F_GETFD) != -1, "still open, so its number is not reused")
        box.close()
        #expect(isShutDown(theirs), "and the engine hears the end")
    }

    @Test func aStreamCancelledWhileConnectingEnds() throws {
        let (ours, theirs) = try pair()
        defer { close(theirs) }
        let box = FDBox()
        box.cancel()
        box.set(ours)
        #expect(isShutDown(ours))
        box.close()
    }

    @Test func aMissingSocketIsUnreachable() async {
        let transport = UnixSocketTransport(path: "/tmp/scry-nothing-\(UUID()).sock")
        await #expect(throws: TransportError.self) {
            _ = try await transport.send(HTTPRequest("GET", URL(string: "http://localhost/version")!))
        }
    }
}
