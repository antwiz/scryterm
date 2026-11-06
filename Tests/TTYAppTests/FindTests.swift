import AppKit
import Testing
import TTYPty
import TTYRender
import TTYSession
@testable import TTYApp

@MainActor
private func pane(printing text: String) async throws -> TerminalView {
    let glyphs = try SharedGlyphs.lookUp(.init(family: "Menlo", size: 13), displayScale: 2)
    let session = try TerminalSession(
        .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", "printf '\(text)'; sleep 5"]),
        size: PtySize(columns: 30, rows: 6,
                      cellWidthPx: glyphs.glyphs.metrics.cellWidth,
                      cellHeightPx: glyphs.glyphs.metrics.cellHeight)
    )
    let view = try TerminalView(session: session, glyphs: glyphs, options: TerminalRenderer.Options())
    view.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
    // The output arrives on the pty's queue; wait until it is on screen.
    for _ in 0..<100 {
        if session.withTerminal({ $0.rowText(row: 0, columns: 30) }).contains(.text("e")) { break }
        try await Task.sleep(for: .milliseconds(20))
    }
    return view
}

@MainActor
@Test func findHighlightsWhatIsOnScreenAndCountsIt() async throws {
    let view = try await pane(printing: "one apple\\r\\ntwo apples\\r\\nno fruit")
    defer { view.session.terminate() }

    view.showFind(nil)
    let bar = try #require(view.findBar)
    bar.field.stringValue = "apple"
    bar.onChange?("apple")
    _ = try view.captureImage()

    let rows = view.renderer.searchHighlights.keys.sorted()
    #expect(rows == [0, 1])
    #expect(view.renderer.searchHighlights[0]?.first?.columns == 4...8)
    #expect(view.search?.matchCount == 2)

    view.findNext(nil)
    _ = try view.captureImage()
    #expect(view.renderer.searchHighlights[1]?.first?.isSelected == true, "Find Next starts at the newest")
}

@MainActor
@Test func closingFindClearsItsHighlights() async throws {
    let view = try await pane(printing: "apple")
    defer { view.session.terminate() }
    view.showFind(nil)
    view.findBar?.onChange?("apple")
    _ = try view.captureImage()
    view.closeFind(nil)
    _ = try view.captureImage()
    #expect(view.renderer.searchHighlights.isEmpty)
    #expect(view.findBar == nil)
    #expect(view.search == nil)
}

@MainActor
@Test func theFindBarSitsBelowThePanesTopPadding() async throws {
    // A theme's corner sprite lives in the padding and is drawn over the pane.
    let view = try await pane(printing: "x")
    defer { view.session.terminate() }
    view.showFind(nil)
    let padding = CGFloat(view.renderer.options.padding) / view.backingScale
    #expect(try #require(view.findBar).frame.minY > padding)
}
