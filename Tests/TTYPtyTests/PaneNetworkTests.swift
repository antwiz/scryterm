import Foundation
import Testing

@testable import TTYPty

private typealias P = ProcessInspector.Process
private typealias S = ProcessInspector.Socket
private typealias E = ProcessInspector.Endpoint

private func listening(_ pid: pid_t, _ port: Int, _ address: String = "127.0.0.1") -> S {
    S(pid: pid, state: .listening, local: E(address: address, port: port), remote: nil)
}

private func connected(_ pid: pid_t, local: Int, to address: String, _ port: Int) -> S {
    S(
        pid: pid, state: .established, local: E(address: "127.0.0.1", port: local),
        remote: E(address: address, port: port))
}

/// zsh → node pnpm dev → node vite: what `pnpm dev` leaves in a pane.
private let pnpmDev: [P] = [
    P(pid: 10, parent: 1, name: "zsh", arguments: ["-zsh"]),
    P(pid: 11, parent: 10, name: "node", arguments: ["node", "/opt/homebrew/bin/pnpm", "dev"]),
    P(pid: 12, parent: 11, name: "node", arguments: ["node", "/app/node_modules/.bin/vite", "--port", "5173"]),
]

struct PaneNetworkTests {
    @Test func aDevServerIsNamedAfterWhatWasTypedAndOpensWhereItPrinted() {
        let output = "  VITE v6  ready in 300 ms\n  ➜  Local:   http://localhost:5174/app/\n"
        let network = PaneNetwork.build(
            processes: pnpmDev,
            sockets: [
                listening(12, 5174), listening(12, 5174, "::1"),
                // Two browser tabs and the HMR socket.
                connected(12, local: 5174, to: "127.0.0.1", 50001), connected(12, local: 5174, to: "127.0.0.1", 50002),
                connected(12, local: 5174, to: "127.0.0.1", 50003),
            ], output: output)
        #expect(network.servers.count == 1, "v4 and v6 on one port are one server")
        let server = network.servers[0]
        #expect(server.label == "pnpm dev")
        #expect(server.isDevServer)
        // Vite moved off its configured 5173; the socket and the printed
        // URL agree on 5174, and the URL keeps its base path.
        #expect(server.port == 5174)
        #expect(server.url == URL(string: "http://localhost:5174/app/"))
        #expect(server.connections == 3)
        #expect(network.primary == server)
    }

    @Test func aServerConfiguredButNotListeningYetIsStarting() {
        let network = PaneNetwork.build(processes: pnpmDev, sockets: [], output: "")
        #expect(network.servers.first?.starting == true)
        #expect(network.servers.first?.port == 5173)
    }

    @Test func aPrintedURLForAnotherHostOrPortIsNeverTaken() {
        let output = "Visit http://evil.example:5173/ or http://localhost:9999/\n"
        let network = PaneNetwork.build(processes: pnpmDev, sockets: [listening(12, 5173)], output: output)
        #expect(network.servers.first?.url == URL(string: "http://localhost:5173/"))
    }

    @Test func aPortNotLikelyHTTPHasNoLinkAndIsNamedAfterItsProcess() {
        let processes = [
            P(pid: 20, parent: 1, name: "postgres", arguments: ["/opt/homebrew/bin/postgres", "-D", "data"])
        ]
        let network = PaneNetwork.build(processes: processes, sockets: [listening(20, 5432)], output: "")
        #expect(network.servers.first?.label == "postgres")
        #expect(network.servers.first?.url == nil)
        #expect(network.servers.first?.isDevServer == false)
    }

    @Test func connectionsOutAreSplitIntoTheLocalStackAndOtherHosts() {
        let network = PaneNetwork.build(
            processes: pnpmDev,
            sockets: [
                listening(12, 5173), connected(12, local: 60001, to: "127.0.0.1", 5432),
                connected(12, local: 60002, to: "127.0.0.1", 5432),
                connected(12, local: 60003, to: "140.82.112.3", 443),
            ], output: "")
        #expect(network.localPeers == [PaneNetwork.LocalPeer(port: 5432, process: "vite", count: 2)])
        #expect(network.remoteHosts == ["140.82.112.3": 1])
    }

    @Test func aPortTheProgramCouldNotTakeIsAConflictUntilItHoldsOne() {
        let uvicorn = [P(pid: 30, parent: 1, name: "python3", arguments: ["python3", "-m", "uvicorn", "app:app"])]
        let output =
            "ERROR:    [Errno 48] error while attempting to bind on address ('127.0.0.1', 8000): address already in use\n"
        #expect(PaneNetwork.build(processes: uvicorn, sockets: [], output: output).conflict == 8000)
        #expect(
            PaneNetwork.build(
                processes: [], sockets: [], output: "Error: listen EADDRINUSE: address already in use :::3000"
            ).conflict == 3000)
        #expect(PaneNetwork.build(processes: uvicorn, sockets: [listening(30, 8000)], output: output).conflict == nil)
    }

    @Test func aPrintedURLLosesTheBracketsAndPunctuationAroundIt() {
        let urls = PaneNetwork.printedURLs(in: "Serving HTTP on 127.0.0.1 port 5180 (http://127.0.0.1:5180/) ...")
        #expect(urls == [URL(string: "http://localhost:5180/")!])
        #expect(PaneNetwork.printedURLs(in: "Open http://localhost:3000.") == [URL(string: "http://localhost:3000")!])
    }

    @Test func pythonsHTTPServerIsADevServerWithALinkEvenWhenNothingPrintedOne() {
        let processes = [
            P(pid: 40, parent: 1, name: "Python", arguments: ["/usr/bin/python3", "-m", "http.server", "5183"])
        ]
        let network = PaneNetwork.build(processes: processes, sockets: [listening(40, 5183)], output: "")
        #expect(network.servers.first?.isDevServer == true)
        #expect(network.servers.first?.url == URL(string: "http://localhost:5183/"))
    }

    @Test func aServerOnLoopbackIsLocalAndOneOnEveryInterfaceIsOnTheNetwork() {
        let local = PaneNetwork.build(processes: pnpmDev, sockets: [listening(12, 5173)], output: "")
        #expect(local.servers.first?.exposure == .local)
        let network = PaneNetwork.build(
            processes: pnpmDev, sockets: [listening(12, 5173, "0.0.0.0"), listening(12, 5173, "::")], output: "")
        #expect(network.servers.first?.exposure == .network)
    }

    @Test func aTunnelForwardingAPortMakesItsServerPublicWithTheTunnelsAddress() {
        let processes =
            pnpmDev + [P(pid: 50, parent: 10, name: "ngrok", arguments: ["/opt/homebrew/bin/ngrok", "http", "5173"])]
        let output = "Forwarding  https://ab12-cd.ngrok-free.app -> http://localhost:5173\nSee https://evil.example/x"
        let network = PaneNetwork.build(processes: processes, sockets: [listening(12, 5173)], output: output)
        #expect(
            network.tunnels == [
                PaneNetwork.Tunnel(tool: "ngrok", port: 5173, url: URL(string: "https://ab12-cd.ngrok-free.app"))
            ])
        #expect(network.servers.first?.exposure == .public(URL(string: "https://ab12-cd.ngrok-free.app")))
    }

    @Test func everyTunnelToolsPortIsReadFromItsCommandLine() {
        func port(_ arguments: [String]) -> Int? {
            PaneNetwork.tunnels([P(pid: 1, parent: 0, name: "x", arguments: arguments)], output: "").first?.port
        }
        #expect(port(["ngrok", "http", "localhost:3000"]) == 3000)
        #expect(port(["cloudflared", "tunnel", "--url", "http://localhost:8080"]) == 8080)
        #expect(port(["node", "/usr/local/bin/lt", "--port", "4000"]) == 4000)
        #expect(port(["tailscale", "funnel", "5173"]) == 5173)
        #expect(port(["tailscale", "status"]) == nil)
    }

    @Test func pythonIsLookedThroughToTheModuleItRuns() {
        let args = [
            "/Library/Frameworks/Python.framework/Versions/3.12/Resources/Python.app/Contents/MacOS/Python", "-m",
            "http.server", "5180",
        ]
        #expect(PaneNetwork.commandWords(args).first == "http.server")
    }

    @Test func aPortComesFromTheCommandLineInAnyOfItsSpellings() {
        #expect(PaneNetwork.configuredPort(["next", "dev", "-p", "3001"]) == 3001)
        #expect(PaneNetwork.configuredPort(["vite", "--port=4000"]) == 4000)
        #expect(PaneNetwork.configuredPort(["sh", "-c", "PORT=8080 node server.js"]) == 8080)
        #expect(PaneNetwork.configuredPort(["vite", "--port", "99999"]) == nil)
    }
}
