import Foundation

/// Which Scry this is: the one released, or a nightly, installed beside it to
/// try what is not released yet.
///
/// A nightly has its own name, bundle identifier and icon
/// (`scripts/nightly.sh`), and keeps its files in folders of its own.
/// Sharing them would let two apps save over one session, run one set of
/// scheduled jobs twice, and leave a setting only the newer one knows in the
/// other's file.
public enum BuildChannel: String, Sendable, CaseIterable {
    /// A release, and anything run without a bundle: `swift run`, a test.
    case standard
    /// The newest `main`, or a checkout as it is.
    case nightly

    /// Where `bundle-app.sh` writes the channel in Info.plist.
    public static let infoKey = "ScryChannel"

    public static let current = BuildChannel(info: Bundle.main.infoDictionary ?? [:])

    public init(info: [String: Any]) {
        self = (info[Self.infoKey] as? String).flatMap(BuildChannel.init(rawValue:)) ?? .standard
    }

    /// This channel's name for a folder a release calls `name`.
    public func folderName(_ name: String) -> String {
        self == .standard ? name : "\(name)-\(rawValue)"
    }

    /// `~/Library/Application Support/<name>`, for this channel.
    public func supportDirectory(_ name: String = "scry") -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(folderName(name), isDirectory: true)
    }

    /// Gives a nightly's first launch the user's settings and themes, copied
    /// once: from then on each app has its own.
    ///
    /// Jobs stay behind, since both apps would run them, and so does the
    /// quick terminal's key, which only one app can answer to.
    public func copySettingsOnce(environment: [String: String] = ProcessInfo.processInfo.environment) {
        guard self != .standard else { return }
        let manager = FileManager.default
        let mine = ConfigLocation.directory(environment: environment, channel: self)
        let theirs = ConfigLocation.directory(environment: environment, channel: .standard)
        guard !manager.fileExists(atPath: mine.path),
            case .text(let text) = ConfigContents.read(theirs.appendingPathComponent("config"))
        else { return }
        var file = ConfigFile(parsing: text)
        file.set("quick-terminal-hotkey", nil)
        do {
            try manager.createDirectory(
                at: mine, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try file.text.write(to: mine.appendingPathComponent("config"), atomically: true, encoding: .utf8)
            // Resolved, or a folder linked from someone's dotfiles is shared
            // after all.
            let themes = theirs.appendingPathComponent("themes").resolvingSymlinksInPath()
            if manager.fileExists(atPath: themes.path) {
                try manager.copyItem(at: themes, to: mine.appendingPathComponent("themes"))
            }
        } catch {
            NSLog("could not copy the settings for this build: \(error)")
        }
    }
}
