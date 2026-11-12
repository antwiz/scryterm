import Foundation
import TTYVT
import Testing

@testable import TTYApp

/// A row as the terminal reports it, from plain text.
private func row(_ text: String) -> [Terminal.CellText] {
    text.map { $0 == " " ? .blank : .text(String($0)) }
}

@Test func aURLIsFoundAroundTheClickedColumn() throws {
    let cells = row("see https://example.com/a?b=1 for more")
    let match = try #require(Links.detect(in: cells, at: 10))
    #expect(match.url.absoluteString == "https://example.com/a?b=1")
    #expect(match.columns == 4...28)
    #expect(Links.detect(in: cells, at: 1) == nil, "a click beside the URL is not on it")
}

@Test func sentencePunctuationIsNotPartOfTheURL() throws {
    #expect(Links.trim("https://example.com.") == "https://example.com")
    #expect(Links.trim("https://example.com/x),") == "https://example.com/x")
    // A pair the URL opened itself stays.
    #expect(
        Links.trim("https://en.wikipedia.org/wiki/Swift_(language)") == "https://en.wikipedia.org/wiki/Swift_(language)"
    )
}

@Test func aWideCharacterBeforeAURLKeepsTheColumnsRight() throws {
    // 猫 takes two columns: the URL starts at column 3, not 2.
    let cells: [Terminal.CellText] = [.text("猫"), .wideTail, .blank] + row("http://x.io")
    let match = try #require(Links.detect(in: cells, at: 5))
    #expect(match.columns == 3...13)
}

@Test func onlySchemesThatOpenAPageAMessageOrAFileAreFollowed() throws {
    for safe in ["https://example.com", "http://a.b", "mailto:a@b.c", "file:///tmp", "ftp://x.y"] {
        #expect(Links.isSafeToOpen(try #require(URL(string: safe))), "\(safe)")
    }
    for unsafe in ["javascript:alert(1)", "vscode://extension/install", "x-apple.systempreferences:", "ssh://host"] {
        #expect(!Links.isSafeToOpen(try #require(URL(string: unsafe))), "\(unsafe)")
    }
}

@Test func aFileThatWouldRunIsShownRatherThanOpened() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    let notes = folder.appendingPathComponent("notes.txt")
    try "hello".write(to: notes, atomically: true, encoding: .utf8)
    #expect(Links.opening(notes) == .open)

    // An executable with no telling extension is caught by its mode.
    let tool = folder.appendingPathComponent("build-it")
    try "#!/bin/sh\necho hi\n".write(to: tool, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
    #expect(Links.opening(tool) == .reveal)

    // An app is a folder macOS treats as one file.
    let app = folder.appendingPathComponent("Thing.app")
    try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
    #expect(Links.opening(app) == .reveal)

    // A script by its extension, even one that does not exist to inspect.
    #expect(Links.opening(folder.appendingPathComponent("install.command")) == .reveal)
    // A plain folder opens in the Finder, which runs nothing.
    #expect(Links.opening(folder) == .open)
    #expect(
        Links.opening(try #require(URL(string: "https://example.com/a.command"))) == .open,
        "a web page is not a local file")
}
