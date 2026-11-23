import Foundation

/// Where the container engine listens, found the way the Docker CLI finds
/// it, without running the CLI: `DOCKER_HOST`, then the current context's
/// endpoint, then the sockets the common engines put in known places.
public struct DockerEngine: Sendable, Equatable {
    /// The socket file.
    public var socket: String
    /// What to call it: Docker Desktop, OrbStack, Colima, Podman.
    public var name: String
    /// The CLI that speaks to it, for commands typed into a split.
    public var command: String

    public init(socket: String, name: String, command: String = "docker") {
        self.socket = socket
        self.name = name
        self.command = command
    }

    /// Only `unix://` endpoints: a `tcp://` or `ssh://` context is another
    /// machine, which is not reached from here.
    public static func locate(
        environment: [String: String] = ProcessInfo.processInfo.environment, home: String = NSHomeDirectory(),
        exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> DockerEngine? {
        if let host = environment["DOCKER_HOST"] {
            guard host.hasPrefix("unix://") else { return nil }
            let path = String(host.dropFirst(7))
            return exists(path) ? DockerEngine(socket: path, name: name(for: path, context: nil)) : nil
        }
        if let (context, path) = currentContext(home: home), exists(path) {
            return DockerEngine(socket: path, name: name(for: path, context: context))
        }
        let known: [(String, String, String)] = [
            (home + "/.docker/run/docker.sock", "Docker Desktop", "docker"),
            (home + "/.orbstack/run/docker.sock", "OrbStack", "docker"),
            (home + "/.colima/default/docker.sock", "Colima", "docker"),
            (home + "/.rd/docker.sock", "Rancher Desktop", "docker"),
            ("/var/run/docker.sock", "Docker", "docker"),
            (home + "/.local/share/containers/podman/machine/podman.sock", "Podman", "podman"),
        ]
        for (path, name, command) in known where exists(path) {
            return DockerEngine(socket: path, name: name, command: command)
        }
        return nil
    }

    /// The current context's name and socket, from `~/.docker/config.json`
    /// and the context's `meta.json`. The meta folder is named for the
    /// name's digest; reading each `Name` avoids computing one.
    static func currentContext(home: String) -> (String, String)? {
        let docker = home + "/.docker"
        guard let config = try? Data(contentsOf: URL(fileURLWithPath: docker + "/config.json")),
            let object = try? JSONSerialization.jsonObject(with: config) as? [String: Any],
            let current = object["currentContext"] as? String, current != "default"
        else { return nil }
        let meta = docker + "/contexts/meta"
        for folder in (try? FileManager.default.contentsOfDirectory(atPath: meta)) ?? [] {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: meta + "/" + folder + "/meta.json")),
                let context = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                context["Name"] as? String == current,
                let endpoints = context["Endpoints"] as? [String: Any],
                let docker = endpoints["docker"] as? [String: Any], let host = docker["Host"] as? String,
                host.hasPrefix("unix://")
            else { continue }
            return (current, String(host.dropFirst(7)))
        }
        return nil
    }

    static func name(for socket: String, context: String?) -> String {
        let probe = (context ?? "") + " " + socket
        if probe.contains("orbstack") { return "OrbStack" }
        if probe.contains("colima") { return "Colima" }
        if probe.contains("podman") { return "Podman" }
        if probe.contains("rancher") || probe.contains("/.rd/") { return "Rancher Desktop" }
        if probe.contains("desktop") || probe.contains("/.docker/run/") { return "Docker Desktop" }
        return "Docker"
    }
}

public struct DockerContainer: Sendable, Equatable, Identifiable {
    public enum State: String, Sendable { case running, created, restarting, paused, exited, dead, removing }
    public enum Health: String, Sendable { case healthy, unhealthy, starting }

    public struct Port: Sendable, Equatable, Hashable {
        public var host: Int
        public var container: Int
    }

    public var id: String
    public var name: String
    public var image: String
    public var state: State
    public var health: Health?
    /// The engine's own words: "Up 3 hours", "Exited (1) 2 minutes ago".
    public var status: String
    public var ports: [Port]
    /// Compose's project and service, from its labels.
    public var project: String?
    public var service: String?
    /// The folder the project was started from: what ties it to a repository.
    public var workingDirectory: String?
    /// Holds a named volume, so removing it would be more than a container.
    public var hasVolumes: Bool

    /// The exit code in "Exited (1) …".
    public var exitCode: Int? {
        guard state == .exited, let open = status.firstIndex(of: "("), let close = status.firstIndex(of: ")") else {
            return nil
        }
        return Int(status[status.index(after: open)..<close])
    }

    /// In trouble: restarting, unhealthy, or dead.
    public var isFailing: Bool { state == .restarting || state == .dead || health == .unhealthy }
}

public struct DockerImages: Sendable, Equatable {
    public var count: Int
    public var bytes: Int64
    /// Untagged images nothing uses, which prune would free.
    public var dangling: Int
    public var danglingBytes: Int64
}

public struct DockerSnapshot: Sendable, Equatable {
    public var engine: DockerEngine
    public var containers: [DockerContainer]
    public var images: DockerImages?
}

/// Reads containers and images from an engine, and its event stream.
public struct DockerClient: Sendable {
    public let engine: DockerEngine
    let transport: HTTPTransport
    /// The API version, from `/version`, prefixed to every path after it.
    let version: String

    /// Connects and negotiates the API version, or throws when the engine
    /// is not running.
    public static func connect(_ engine: DockerEngine, transport: HTTPTransport? = nil) async throws -> DockerClient {
        let transport = transport ?? UnixSocketTransport(path: engine.socket)
        let response = try await transport.send(HTTPRequest("GET", URL(string: "http://localhost/version")!))
        guard response.status == 200,
            let object = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any],
            let version = object["ApiVersion"] as? String
        else { throw TransportError.malformed("version") }
        return DockerClient(engine: engine, transport: transport, version: version)
    }

    func url(_ path: String) -> URL { URL(string: "http://localhost/v\(version)" + path)! }

    public func snapshot() async throws -> DockerSnapshot {
        let containers = try await transport.send(HTTPRequest("GET", url("/containers/json?all=1")))
        guard containers.status == 200 else { throw TransportError.malformed("containers \(containers.status)") }
        let images = try? await transport.send(HTTPRequest("GET", url("/images/json")))
        return DockerSnapshot(
            engine: engine, containers: Self.containers(from: containers.body),
            images: images.flatMap { $0.status == 200 ? Self.images(from: $0.body) : nil })
    }

    /// Container and image events, one JSON line each. Every one is a cue
    /// to read the snapshot again: events missed while disconnected are
    /// gone, so a reconnect starts from a fresh snapshot, not from them.
    public func events() -> AsyncThrowingStream<String, Error> {
        let filters = #"{"type":["container","image","volume"]}"#
        let query = filters.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        guard let socket = transport as? UnixSocketTransport else {
            return AsyncThrowingStream { $0.finish() }
        }
        return socket.stream(HTTPRequest("GET", url("/events?filters=" + query)))
    }

    /// Stop, restart or remove: the panel confirms first.
    public func perform(_ action: String, on id: String) async throws {
        guard id.allSatisfy({ $0.isHexDigit }) else { return }
        let request: HTTPRequest =
            switch action {
            case "remove": HTTPRequest("DELETE", url("/containers/\(id)"))
            default: HTTPRequest("POST", url("/containers/\(id)/\(action)"))
            }
        let response = try await transport.send(request)
        guard (200..<300).contains(response.status) || response.status == 304 else {
            throw TransportError.malformed("\(action) \(response.status)")
        }
    }

    /// Untagged images nothing uses. The panel confirms first, and says
    /// how much it frees.
    public func pruneDanglingImages() async throws {
        let filters = #"{"dangling":["true"]}"#.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        let response = try await transport.send(HTTPRequest("POST", url("/images/prune?filters=" + filters)))
        guard response.status == 200 else { throw TransportError.malformed("prune \(response.status)") }
    }

    // MARK: - Parsing

    static func containers(from data: Data) -> [DockerContainer] {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let id = item["Id"] as? String else { return nil }
            let labels = item["Labels"] as? [String: String] ?? [:]
            let names = item["Names"] as? [String] ?? []
            let status = item["Status"] as? String ?? ""
            let health: DockerContainer.Health? =
                status.contains("(healthy)")
                ? .healthy
                : status.contains("(unhealthy)") ? .unhealthy : status.contains("health: starting") ? .starting : nil
            var ports = Set<DockerContainer.Port>()
            for port in item["Ports"] as? [[String: Any]] ?? [] {
                guard let host = port["PublicPort"] as? Int, let inside = port["PrivatePort"] as? Int else { continue }
                ports.insert(DockerContainer.Port(host: host, container: inside))
            }
            let mounts = item["Mounts"] as? [[String: Any]] ?? []
            return DockerContainer(
                id: id,
                name: (names.first ?? String(id.prefix(12))).trimmingCharacters(in: CharacterSet(charactersIn: "/")),
                image: item["Image"] as? String ?? "",
                state: DockerContainer.State(rawValue: item["State"] as? String ?? "") ?? .created,
                health: health, status: status, ports: ports.sorted { $0.host < $1.host },
                project: labels["com.docker.compose.project"], service: labels["com.docker.compose.service"],
                workingDirectory: labels["com.docker.compose.project.working_dir"],
                hasVolumes: mounts.contains { ($0["Type"] as? String) == "volume" })
        }
    }

    static func images(from data: Data) -> DockerImages? {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        var images = DockerImages(count: list.count, bytes: 0, dangling: 0, danglingBytes: 0)
        for image in list {
            let size = (image["Size"] as? NSNumber)?.int64Value ?? 0
            images.bytes += size
            let tags = image["RepoTags"] as? [String] ?? []
            if tags.isEmpty || tags == ["<none>:<none>"] {
                images.dangling += 1
                images.danglingBytes += size
            }
        }
        return images
    }
}
