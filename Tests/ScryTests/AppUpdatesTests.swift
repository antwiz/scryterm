import AppKit
import Foundation
import Testing

@testable import scry

@MainActor
@Test func onlyABuildWithAFeedAndAKeyUpdatesItself() {
    #expect(!AppUpdates.isConfigured([:]))
    #expect(!AppUpdates.isConfigured(["SUFeedURL": "https://example.com/appcast.xml"]), "unsigned updates")
    #expect(!AppUpdates.isConfigured(["SUFeedURL": "https://example.com/appcast.xml", "SUPublicEDKey": ""]))
    #expect(AppUpdates.isConfigured(["SUFeedURL": "https://example.com/appcast.xml", "SUPublicEDKey": "key"]))
    // This process is a checkout's: it must never offer to replace itself.
    #expect(AppUpdates(bundle: .main, automatic: true, onChoice: { _ in }) == nil)
}

@MainActor
@Test func checkForUpdatesIsInTheMenuOnlyOfABuildThatCan() throws {
    let menu = MainMenu.build(commands: PaneCommands())
    let app = try #require(menu.items.first?.submenu)
    func shown() -> Bool { app.items.contains { $0.title == "Check for Updates…" && !$0.isHidden } }
    MainMenu.showUpdates(false, in: menu)
    #expect(!shown())
    MainMenu.showUpdates(true, in: menu)
    #expect(shown())
}

/// What the shipped Info.plist promises: a signed list of versions, a zip
/// checked before it is opened, and nothing fetched or sent unasked.
@Test func theInfoPlistAsksForSignedUpdatesAndSendsNoProfile() throws {
    let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("scripts/app/Info.plist")
    let info = try #require(
        PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any])
    #expect(info["SURequireSignedFeed"] as? Bool == true)
    #expect(info["SUVerifyUpdateBeforeExtraction"] as? Bool == true)
    #expect(info["SUAllowsAutomaticUpdates"] as? Bool == false)
    #expect(info["SUEnableSystemProfiling"] == nil)
    #expect(info["SUEnableAutomaticChecks"] == nil, "the user is asked")
    #expect(info["SUFeedURL"] == nil, "only a release has a feed")
}
