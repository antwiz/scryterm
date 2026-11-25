import Darwin
import Foundation

/// What one pane's programs serve and talk to: its servers -- a dev server
/// named after what was typed, with the URL to open it -- the local stack
/// it connects to, and the other hosts it reaches.
public struct PaneNetwork: Sendable, Equatable {
    /// Who can reach a server: this machine alone, the network it is on,
    /// or anyone, through a tunnel.
    public enum Exposure: Sendable, Equatable {
        /// Bound to loopback: only this machine.
        case local
        /// Bound to every interface: other machines on the network too.
        case network
        /// Forwarded by a tunnel (ngrok, cloudflared, localtunnel, Tailscale
        /// Funnel): anyone with the link. The tunnel's address, when it
        /// printed one on a host a tunnel serves from.
        case `public`(URL?)
    }

    /// A tunnel running in the pane, forwarding a local port to the world.
    public struct Tunnel: Sendable, Equatable {
        public var tool: String
        public var port: Int
        public var url: URL?
    }

    public struct Server: Sendable, Equatable {
        /// What to call it: `pnpm dev`, `vite`, or the process's name.
        public var label: String
        public var port: Int
        public var pid: pid_t
        /// Started by a package manager or a known dev server.
        public var isDevServer: Bool
        /// Where to open it; nil for a port that is likely not HTTP.
        public var url: URL?
        /// Accepted connections open now: a browser tab, an HMR socket.
        public var connections: Int
        /// Configured but not listening yet: the server is starting.
        public var starting: Bool
        public var exposure: Exposure = .local
    }

    /// A connection out of the pane to a port on this machine: the
    /// database, the cache, another pane's API.
    public struct LocalPeer: Sendable, Equatable {
        public var port: Int
        public var process: String
        public var count: Int
    }

    public var servers: [Server] = []
    public var localPeers: [LocalPeer] = []
    /// Connections to other machines, by address.
    public var remoteHosts: [String: Int] = [:]
    /// A port the pane's program could not take, from its own output.
    public var conflict: Int?
    /// Tunnels in this pane, for whichever pane's server they forward.
    public var tunnels: [Tunnel] = []

    public init() {}

    public var isEmpty: Bool { servers.isEmpty && localPeers.isEmpty && remoteHosts.isEmpty && conflict == nil }

    /// The server ⌘⇧O opens: the dev server whose URL appeared last, else
    /// the first dev server, else the first that is likely HTTP.
    public var primary: Server? {
        servers.first { $0.isDevServer && $0.url != nil } ?? servers.first { $0.url != nil }
    }

    /// Reads a pane's processes below `root` and their sockets, and builds
    /// what they serve. `output` is the pane's recent text, for the URL a
    /// server printed and a port it could not take.
    public static func read(root: pid_t, output: String) -> PaneNetwork {
        let pids = [root] + ProcessInspector.descendants(of: root)
        let processes = pids.compactMap(ProcessInspector.process)
        let sockets = pids.flatMap(ProcessInspector.sockets)
        return build(processes: processes, sockets: sockets, output: output)
    }

    // MARK: - Building, pure

    static let packageManagers: Set<String> = ["npm", "pnpm", "yarn", "bun", "deno", "npx", "pnpx", "bunx"]
    static let devServers: Set<String> = [
        "vite", "next", "nuxt", "nuxi", "astro", "remix", "webpack", "webpack-dev-server", "parcel", "ng", "svelte-kit",
        "rails", "puma", "uvicorn", "gunicorn", "flask", "hugo", "jekyll", "eleventy", "storybook", "wrangler",
        "turbo", "nodemon", "tsx", "ts-node", "bundle",
    ]
    /// Ports dev servers default to, for a server not recognised by name.
    static let webPorts: Set<Int> = [
        80, 1313, 3000, 3001, 3002, 4000, 4173, 4200, 4321, 5000, 5001, 5173, 5174, 6006, 8000, 8001, 8080, 8081, 8787,
        8888, 9000,
    ]

    public static func build(processes: [ProcessInspector.Process], sockets: [ProcessInspector.Socket], output: String)
        -> PaneNetwork
    {
        var network = PaneNetwork()
        let byPid = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        let printed = printedURLs(in: output)
        let label = jobLabel(processes)

        // One server per port: a server listening on v4 and v6 is one.
        var seen = Set<Int>()
        let listening = sockets.filter { $0.state == .listening && ($0.local.isLoopback || $0.local.isAny) }
        let anyAddress = Set(listening.filter(\.local.isAny).map(\.local.port))
        for socket in listening where seen.insert(socket.local.port).inserted {
            let port = socket.local.port
            let owner = byPid[socket.pid]
            let dev = isDev(owner, among: byPid)
            let connections = Set(
                sockets.filter { $0.state == .established && $0.local.port == port }.compactMap(\.remote)
            ).count
            // The URL the server printed for this port, else a guess --
            // but only for something likely to be HTTP.
            let url =
                printed.last { $0.port == port }
                ?? ((dev || webPorts.contains(port)) ? URL(string: "http://localhost:\(port)/") : nil)
            network.servers.append(
                Server(
                    label: dev ? (label ?? command(of: owner)) : command(of: owner), port: port, pid: socket.pid,
                    isDevServer: dev, url: url, connections: connections, starting: false,
                    exposure: anyAddress.contains(port) ? .network : .local))
        }
        // A dev server configured for a port it does not hold yet.
        if let label, let configured = processes.lazy.compactMap({ configuredPort($0.arguments) }).first,
            !seen.contains(configured), network.servers.isEmpty
        {
            network.servers.append(
                Server(
                    label: label, port: configured, pid: processes.first?.pid ?? 0, isDevServer: true,
                    url: URL(string: "http://localhost:\(configured)/"), connections: 0, starting: true))
        }
        // Dev servers first, then by port.
        network.servers.sort { ($0.isDevServer ? 0 : 1, $0.port) < ($1.isDevServer ? 0 : 1, $1.port) }

        let own = Set(listening.map(\.local.port))
        var peers: [Int: LocalPeer] = [:]
        for socket in sockets where socket.state == .established {
            guard let remote = socket.remote else { continue }
            if remote.isLoopback {
                // A connection into one of the pane's own servers is that
                // server's, counted above; out to another port is a peer.
                guard !own.contains(remote.port), !own.contains(socket.local.port) else { continue }
                peers[
                    remote.port,
                    default: LocalPeer(port: remote.port, process: command(of: byPid[socket.pid]), count: 0)
                ]
                .count += 1
            } else {
                network.remoteHosts[remote.address, default: 0] += 1
            }
        }
        network.localPeers = peers.values.sorted { $0.port < $1.port }
        network.tunnels = tunnels(processes, output: output)
        // A tunnel in the same pane as its server, the common case; one in
        // another pane is matched across panes by whoever reads them all.
        for index in network.servers.indices {
            if let tunnel = network.tunnels.first(where: { $0.port == network.servers[index].port }) {
                network.servers[index].exposure = .public(tunnel.url)
            }
        }
        network.conflict = conflictPort(in: output, holding: own)
        return network
    }

    /// Tunnels and the local port each forwards, from their command lines:
    /// `ngrok http 5173`, `cloudflared tunnel --url http://localhost:5173`,
    /// `lt --port 5173`, `tailscale funnel 5173`.
    static func tunnels(_ processes: [ProcessInspector.Process], output: String) -> [Tunnel] {
        var found: [Tunnel] = []
        for process in processes {
            let words = commandWords(process.arguments)
            guard let tool = words.first else { continue }
            var port: Int?
            switch tool {
            case "ngrok":
                // ngrok http 5173 | ngrok http localhost:5173 | ngrok http http://localhost:5173
                if let target = words.dropFirst().first(where: {
                    !$0.hasPrefix("-") && $0 != "http" && $0 != "tcp" && $0 != "tls"
                }) {
                    port =
                        Int(target)
                        ?? target.split(separator: ":").last.flatMap {
                            Int($0.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
                        }
                }
            case "cloudflared":
                if let index = process.arguments.firstIndex(of: "--url"), index + 1 < process.arguments.count {
                    port = URL(string: process.arguments[index + 1])?.port
                }
            case "lt", "localtunnel":
                port = configuredPort(process.arguments)
            case "tailscale":
                if words.contains("funnel") {
                    port = words.compactMap { Int($0) }.first ?? words.compactMap { URL(string: $0)?.port }.first
                }
            default:
                continue
            }
            guard let port, (1...65535).contains(port) else { continue }
            found.append(Tunnel(tool: tool, port: port, url: nil))
        }
        // The public address a tunnel printed, only on a host a tunnel
        // serves from: program text, and a link anywhere else could send
        // the click anywhere.
        let pattern =
            #"https://[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.(?:ngrok-free\.app|ngrok\.app|ngrok\.io|ngrok-free\.dev|trycloudflare\.com|loca\.lt|ts\.net)\b"#
        if found.count == 1, let regex = try? NSRegularExpression(pattern: pattern) {
            let text = output as NSString
            if let match = regex.matches(in: output, range: NSRange(location: 0, length: text.length)).last {
                found[0].url = URL(string: text.substring(with: match.range))
            }
        }
        return found
    }

    /// The job's name as typed: `pnpm dev`, `npm run dev`, `yarn start`.
    /// A package manager often runs as `node /path/to/pnpm dev`.
    static func jobLabel(_ processes: [ProcessInspector.Process]) -> String? {
        for process in processes {
            let words = commandWords(process.arguments)
            guard let first = words.first, packageManagers.contains(first) else { continue }
            let rest = words.dropFirst().filter { !$0.hasPrefix("-") }.prefix(2)
            return ([first] + rest).joined(separator: " ")
        }
        return nil
    }

    /// The words of a command line with the interpreter left out:
    /// `node /x/bin/vite --port 3000` → `vite --port 3000`.
    static func commandWords(_ arguments: [String]) -> [String] {
        guard let first = arguments.first else { return [] }
        var words = arguments.map { ($0 as NSString).lastPathComponent }
        let interpreters: Set<String> = ["node", "bun", "deno", "python", "python3", "ruby"]
        words[0] = (first as NSString).lastPathComponent
        let interpreter = words[0].lowercased()
        if interpreters.contains(interpreter) || interpreter.hasPrefix("python3."), arguments.count > 1 {
            if words[1] == "-m", arguments.count > 2 { return Array(words.dropFirst(2)) }
            words.removeFirst()
        }
        // npm-cli.js and friends name their tool.
        if let script = words.first {
            for suffix in ["-cli.js", ".js", ".cjs", ".mjs"] where script.hasSuffix(suffix) {
                words[0] = String(script.dropLast(suffix.count))
                break
            }
        }
        return words
    }

    static func command(of process: ProcessInspector.Process?) -> String {
        guard let process else { return "?" }
        return commandWords(process.arguments).first ?? process.name
    }

    /// A server started by a package manager or a known dev server, it or
    /// any process above it in the pane.
    static func isDev(_ process: ProcessInspector.Process?, among byPid: [pid_t: ProcessInspector.Process]) -> Bool {
        var current = process
        var steps = 0
        while let process = current, steps < 32 {
            let words = commandWords(process.arguments)
            if let first = words.first, packageManagers.contains(first) || devServers.contains(first) { return true }
            if words.first == "http.server" || words.contains("runserver") { return true }
            current = byPid[process.parent]
            steps += 1
        }
        return false
    }

    /// `--port 3000`, `--port=3000`, `-p 3000`, or `PORT=3000` in a
    /// command line `sh -c` was given.
    static func configuredPort(_ arguments: [String]) -> Int? {
        for (index, argument) in arguments.enumerated() {
            if argument == "--port" || argument == "-p", index + 1 < arguments.count,
                let port = Int(arguments[index + 1])
            {
                return valid(port)
            }
            if argument.hasPrefix("--port="), let port = Int(argument.dropFirst(7)) { return valid(port) }
            if let range = argument.range(of: #"(?:^|\s)PORT=(\d{2,5})\b"#, options: .regularExpression) {
                let digits = argument[range].drop { !$0.isNumber }
                if let port = Int(digits) { return valid(port) }
            }
        }
        return nil
    }

    private static func valid(_ port: Int) -> Int? { (1...65535).contains(port) ? port : nil }

    /// Loopback URLs a server printed, in order: `Local: http://localhost:5173/`.
    /// `0.0.0.0` becomes `localhost`, which is where a browser can reach it.
    /// Anything else -- another host -- is never taken from program text.
    static func printedURLs(in output: String) -> [URL] {
        let pattern = #"https?://(?:localhost|127\.0\.0\.1|0\.0\.0\.0|\[::1\]):(\d{2,5})(/[^\s"'<>()\[\]\x1b]*)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let text = output as NSString
        return regex.matches(in: output, range: NSRange(location: 0, length: text.length)).compactMap { match in
            var found = text.substring(with: match.range)
            // A URL at the end of a sentence keeps none of its punctuation.
            while let last = found.last, ".,;:!?".contains(last) { found.removeLast() }
            found = found.replacingOccurrences(of: "://0.0.0.0", with: "://localhost")
            found = found.replacingOccurrences(of: "://127.0.0.1", with: "://localhost")
            guard let url = URL(string: found), let port = url.port, (1...65535).contains(port) else { return nil }
            return url
        }
    }

    /// A port the pane's program said it could not take, unless the pane
    /// holds it itself now (the server retried and won).
    static func conflictPort(in output: String, holding own: Set<Int>) -> Int? {
        let patterns = [
            #"EADDRINUSE[^\n]*?:(\d{2,5})\b"#, #"[Aa]ddress already in use[^\n]*?(?:port\s|:)(\d{2,5})\b"#,
            #"[Pp]ort (\d{2,5}) is (?:already )?in use"#,
            // uvicorn: "bind on address ('127.0.0.1', 8000): address already in use"
            #"[,:]\s*(\d{2,5})\)?:\s*[Aa]ddress already in use"#,
        ]
        var last: (location: Int, port: Int)?
        let text = output as NSString
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            for match in regex.matches(in: output, range: NSRange(location: 0, length: text.length)) {
                guard let port = Int(text.substring(with: match.range(at: 1))) else { continue }
                if last == nil || match.range.location > last!.location { last = (match.range.location, port) }
            }
        }
        guard let last, !own.contains(last.port) else { return nil }
        return last.port
    }
}
