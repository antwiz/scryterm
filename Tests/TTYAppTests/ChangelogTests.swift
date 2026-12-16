import AppKit
import Testing

@testable import TTYApp

@Test func theNewestSectionIsRead() throws {
    let markdown = """
        # Changelog

        ## 0.2.0 -- 2027-01-04

        A short note, wrapped
        over two lines.

        - **Bold** start, with `code` and a [link](https://example.com).
          It runs on.
          - A nested point.
        - Second.

        ### Fixed

        - A fix.

        ## 0.1.0 -- 2026-12-08

        - Old news.
        """
    let log = try #require(Changelog.latest(in: markdown))
    #expect(log.version == "0.2.0")
    #expect(log.note == "2027-01-04")
    #expect(
        log.blocks == [
            .paragraph([.init("A short note, wrapped over two lines.")]),
            .item(
                [
                    .init("Bold", .strong), .init(" start, with "), .init("code", .code),
                    .init(" and a link. It runs on."),
                ], depth: 0),
            .item([.init("A nested point.")], depth: 1),
            .item([.init("Second.")], depth: 0),
            .heading("Fixed"),
            .item([.init("A fix.")], depth: 0),
        ])
}

@Test func aChangelogWithNoSectionHasNothingNew() {
    #expect(Changelog.latest(in: "# Changelog\n\nNothing yet.\n") == nil)
}

/// The card reads the repository's own changelog, so it must keep parsing
/// as releases add to it.
@Test func theShippedChangelogParses() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
    let text = try String(contentsOf: root.appendingPathComponent("CHANGELOG.md"), encoding: .utf8)
    let log = try #require(Changelog.latest(in: text))
    #expect(!log.version.isEmpty)
    #expect(log.blocks.contains { if case .item = $0 { true } else { false } })
}

/// A long section scrolls inside a card of bounded height rather than
/// running off the window.
@MainActor
@Test func theCardIsBoundedAndShowsTheSection() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
    let text = try String(contentsOf: root.appendingPathComponent("CHANGELOG.md"), encoding: .utf8)
    let card = ChangelogCard(frame: .zero)
    card.background = NSColor(white: 0.12, alpha: 1)
    card.foreground = NSColor(white: 0.9, alpha: 1)
    card.changelog = Changelog.latest(in: text)
    let height = card.fittingHeight
    #expect(height > 100)
    #expect(height <= ChangelogCard.maxTextHeight + 80)
    card.frame = CGRect(x: 0, y: 0, width: ChangelogCard.width, height: height)
    card.layoutSubtreeIfNeeded()
    if let folder = ProcessInfo.processInfo.environment["SCRY_SHOTS"] {
        let rep = try #require(card.bitmapImageRepForCachingDisplay(in: card.bounds))
        card.cacheDisplay(in: card.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent("changelog-card.png"))
    }
}
