import Darwin
import Foundation
import TTYConfig
import TTYPty

/// What a pane is doing, for theme rules: the host it is connected to, its
/// directory, its foreground program.
extension TerminalView {
    public var themeContext: ThemeRule.Context {
        let commandLine = session.process.foregroundCommandLine
        let command =
            commandLine?.first.flatMap { $0.split(separator: "/").last.map(String.init) }
            ?? session.process.foregroundProgram
        return ThemeRule.Context(
            host: remoteHost(foreground: commandLine),
            directory: currentDirectory,
            command: command
        )
    }

    /// The machine on the other end, when there is one: the host a shell
    /// there reported with its directory (OSC 7), or else the target of the
    /// ssh, mosh or et running in the foreground -- most remote shells say
    /// nothing, but the command that reached them is right here.
    func remoteHost(foreground commandLine: [String]?) -> String? {
        if let reported = session.withTerminal({ $0.workingDirectory }),
            let host = URL(string: reported)?.host, !host.isEmpty, !Self.isThisMachine(host)
        {
            return host
        }
        return commandLine.flatMap(RemoteHost.destination(of:))
    }

    /// Whether a reported host is this Mac, which a local shell names in
    /// its OSC 7 like any other.
    static func isThisMachine(_ host: String) -> Bool {
        let name = host.lowercased()
        if name == "localhost" || name == "127.0.0.1" || name == "::1" { return true }
        return name == localHost || name.split(separator: ".").first.map(String.init) == localShortHost
    }

    /// From gethostname rather than ProcessInfo's hostName, which can wait
    /// on DNS.
    private static let localHost: String = {
        var buffer = [CChar](repeating: 0, count: Int(MAXHOSTNAMELEN) + 1)
        gethostname(&buffer, buffer.count)
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self).lowercased()
    }()

    private static let localShortHost: String = localHost.split(separator: ".").first.map(String.init) ?? localHost
}
