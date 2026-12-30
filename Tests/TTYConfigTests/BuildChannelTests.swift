import Foundation
import Testing

@testable import TTYConfig

/// A config home with a user's everyday settings in it.
private struct ConfigHome {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("channel-\(UUID().uuidString)")
    var environment: [String: String] { ["XDG_CONFIG_HOME": folder.path] }
    var everyday: URL { folder.appendingPathComponent("scry") }
    var nightly: URL { folder.appendingPathComponent("scry-nightly") }

    init(config: String?) throws {
        // Permissions given outright: another test may have the process's
        // umask narrowed while it binds a socket.
        for path in ["", "scry", "scry/themes", "scry/jobs"] {
            try FileManager.default.createDirectory(
                at: folder.appendingPathComponent(path), withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700])
        }
        for name in ["themes", "jobs"] {
            try Data("x".utf8).write(to: everyday.appendingPathComponent("\(name)/mine"))
        }
        try config.map { try write($0, to: everyday) }
    }

    func write(_ config: String, to folder: URL) throws {
        try Data(config.utf8).write(to: folder.appendingPathComponent("config"))
    }

    func has(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(path).path)
    }

    func remove() { try? FileManager.default.removeItem(at: folder) }
}

@Test func onlyABundleThatSaysSoIsAnotherChannel() {
    #expect(BuildChannel(info: [:]) == .standard)
    #expect(BuildChannel(info: ["ScryChannel": "nightly"]) == .nightly)
    #expect(BuildChannel(info: ["ScryChannel": "sideways"]) == .standard)
    #expect(BuildChannel.current == .standard, "a test is no installed app")
}

@Test func noTwoChannelsShareAFolder() throws {
    let home = try ConfigHome(config: nil)
    defer { home.remove() }
    let all = BuildChannel.allCases
    let configs = all.map { ConfigLocation.directory(environment: home.environment, channel: $0).lastPathComponent }
    #expect(configs == ["scry", "scry-nightly"])
    #expect(all.map { $0.supportDirectory().lastPathComponent } == ["scry", "scry-nightly"])
}

@Test func aNewChannelStartsFromTheUsersSettings() throws {
    let home = try ConfigHome(config: "# mine\nfont-size = 15\nquick-terminal-hotkey = ctrl+grave\n")
    defer { home.remove() }
    BuildChannel.nightly.copySettingsOnce(environment: home.environment)

    let copied = try String(contentsOf: home.nightly.appendingPathComponent("config"), encoding: .utf8)
    #expect(copied == "# mine\nfont-size = 15\n", "two apps cannot answer to one key")
    #expect(home.has("scry-nightly/themes/mine"))
    #expect(!home.has("scry-nightly/jobs"), "a job copied would run twice")

    try home.write("font-size = 20\n", to: home.everyday)
    BuildChannel.nightly.copySettingsOnce(environment: home.environment)
    let kept = try String(contentsOf: home.nightly.appendingPathComponent("config"), encoding: .utf8)
    #expect(kept == copied, "after the first launch its settings are its own")
}

@Test func aChannelWithNothingToCopyIsLeftForOnboarding() throws {
    let home = try ConfigHome(config: nil)
    defer { home.remove() }
    BuildChannel.nightly.copySettingsOnce(environment: home.environment)
    #expect(!home.has("scry-nightly"))
}

@Test func aChannelsThemesAreACopyEvenOfALinkedFolder() throws {
    let home = try ConfigHome(config: "font-size = 15\n")
    defer { home.remove() }
    let linked = home.folder.appendingPathComponent("dotfiles")
    let themes = home.everyday.appendingPathComponent("themes")
    try FileManager.default.moveItem(at: themes, to: linked)
    try FileManager.default.createSymbolicLink(at: themes, withDestinationURL: linked)
    BuildChannel.nightly.copySettingsOnce(environment: home.environment)

    let copy = home.nightly.appendingPathComponent("themes")
    let type = try FileManager.default.attributesOfItem(atPath: copy.path)[.type] as? FileAttributeType
    #expect(type == .typeDirectory)
    #expect(home.has("scry-nightly/themes/mine"))
}
