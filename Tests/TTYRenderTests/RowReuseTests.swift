import Foundation
import Metal
import Testing

@testable import TTYRender
@testable import TTYVT

// A row that has not changed keeps its instances from the frame before. What
// matters is that nobody can tell: every frame is exactly what building all
// of it would have given.

private let columns = 24
private let rows = 8

/// One terminal, its render state and a renderer, stepped by hand.
private final class Pane {
    let terminal: Terminal
    let state: RenderState
    let renderer: TerminalRenderer
    var time = 100.0

    init(_ resources: RenderResources, options: TerminalRenderer.Options) throws {
        terminal = try Terminal(columns: columns, rows: rows)
        state = try RenderState()
        renderer = try TerminalRenderer(resources: resources, options: options)
        renderer.clock = { [unowned self] in time }
    }

    func frame() throws {
        try state.update(from: terminal)
        try renderer.prepareFrame(state)
    }
}

private func makeResources() throws -> RenderResources {
    let device = try #require(MTLCreateSystemDefaultDevice())
    return try RenderResources(
        device: device, glyphs: FontStack(families: ["Menlo"], pointSize: 13, scale: 1))
}

private var glowing: TerminalRenderer.Options {
    var options = TerminalRenderer.Options()
    options.effectsEnabled = true
    options.glowStrength = 0.9
    options.glowDecay = 9
    options.minimumContrast = 3
    options.roleStyles[.prompt] = .init(tint: SIMD4(200, 80, 80, 255), emphasis: 90, bold: true)
    options.roleStyles[.hyperlink] = .init(glow: 0.3, underline: true)
    return options
}

/// Ages differ by how long ago a row was built; what is drawn from them must
/// not, so they are compared as the glow the shader makes of them.
private func difference(_ kept: Pane, _ full: Pane) -> String? {
    let (a, b) = (kept.renderer.instances, full.renderer.instances)
    guard a.text.count == b.text.count else { return "\(a.text.count) glyphs, not \(b.text.count)" }
    guard a.backgrounds.count == b.backgrounds.count else { return "backgrounds differ in number" }
    let options = kept.renderer.options
    func glow(_ age: Float) -> Float {
        options.effectsEnabled ? options.glowStrength * exp(-age * options.glowDecay) : 0
    }
    for (index, (var one, var other)) in zip(a.text, b.text).enumerated() {
        guard abs(glow(one.age) - glow(other.age)) < 0.001 else { return "glyph \(index) glows differently" }
        (one.age, other.age) = (0, 0)
        guard one == other else { return "glyph \(index): \(one), not \(other)" }
    }
    for (index, (var one, var other)) in zip(a.backgrounds, b.backgrounds).enumerated() {
        guard abs(glow(one.age) - glow(other.age)) < 0.001 else { return "cell \(index) glows differently" }
        (one.age, other.age) = (0, 0)
        guard one == other else { return "cell \(index): \(one), not \(other)" }
    }
    return nil
}

// One at a time: fonts built in parallel can stall in the font daemon.
@Test(.serialized, arguments: 1...12)
func keptRowsAreWhatBuildingThemWouldGive(seed: UInt64) throws {
    let resources = try makeResources()
    var random = SplitMix(state: seed)
    let options = seed % 3 == 0 ? TerminalRenderer.Options() : glowing
    let kept = try Pane(resources, options: options)
    let full = try Pane(resources, options: options)
    let panes = [kept, full]
    let esc = "\u{1b}"
    var reused = 0

    for pane in panes { try pane.frame() }
    for step in 0..<400 {
        var did = ""
        func write(_ text: String) {
            did = text.debugDescription
            for pane in panes { pane.terminal.write(text) }
        }
        // Within the grid as the last resize left it.
        let x = Int.random(in: 1...kept.state.columns, using: &random)
        let y = Int.random(in: 1...kept.state.rows, using: &random)
        switch Int.random(in: 0..<34, using: &random) {
        case 0...7:
            write("\(esc)[\(y);\(x)H" + ["a", "Zq", "é", "漢字", "🙂", "│─┼", "  "].randomElement(using: &random)!)
        case 8: write("\(esc)[\(y);\(x)H\(esc)[1;3\(x % 8);4\(y % 8)mstyled\(esc)[0m")
        case 9: write("\(esc)[\(y);\(x)H\(esc)[4;9;53;38;2;\(x * 9);90;\(y * 20)mlined\(esc)[0m")
        case 10: write("\(esc)[\(y);\(x)H\(esc)[7;2mfaint\(esc)[0m")
        case 11: write("\(esc)[\(rows);1H\r\nscrolled \(step)")
        case 12:
            write("\(esc)[\(y);1H" + ["\(esc)[L", "\(esc)[M", "\(esc)[2K", "\(esc)[J"].randomElement(using: &random)!)
        case 13: write("\(esc)[2;\(rows - 1)r\(esc)[\(rows - 1);1H\nregion\(esc)[r")
        case 14: write(["\(esc)[?1049h", "\(esc)[?1049l"].randomElement(using: &random)!)
        case 15: write("\(esc)]4;\(x % 8);#\(String(format: "%02x40%02x", x * 9, y * 30))\(esc)\\")
        case 16: write("\(esc)]1\(y % 2);#\(String(format: "%02x20%02x", x * 9, y * 30))\(esc)\\")
        case 17: write(["\(esc)[?5h", "\(esc)[?5l"].randomElement(using: &random)!)
        case 18:
            write(
                ["\(esc)[?25h", "\(esc)[?25l", "\(esc)[2 q", "\(esc)[4 q", "\(esc)[6 q"].randomElement(using: &random)!)
        case 19: write("\(esc)[\(y);1H\(esc)]8;;https://example.com\(esc)\\link\(esc)]8;;\(esc)\\")
        case 20: write("\(esc)[\(y);1H\(esc)]133;A\(esc)\\$ \(esc)]133;B\(esc)\\typed\(esc)]133;C\(esc)\\")
        case 21, 22:
            did = "select"
            for pane in panes { pane.terminal.selection = try pane.terminal.selectWord(column: x - 1, row: y - 1) }
        case 23:
            did = "select none"
            for pane in panes { pane.terminal.clearSelection() }
        case 24:
            did = "find"
            let last = min(kept.state.columns - 1, x + 2)
            let found = [y - 1: [TerminalSearch.Highlight(row: y - 1, columns: (x - 1)...last, isSelected: x % 2 == 0)]]
            for pane in panes { pane.renderer.searchHighlights = found }
        case 25:
            did = "find closed"
            for pane in panes { pane.renderer.searchHighlights = [:] }
        case 26:
            did = "scroll the view"
            for pane in panes { pane.terminal.scrollViewport(x % 2 == 0 ? .bottom : .delta(-2)) }
        case 27:
            did = "atlas reset"
            resources.atlas.reset()
        case 28:
            did = "options"
            let contrast = Double.random(in: 1...6, using: &random)
            for pane in panes { pane.renderer.options.minimumContrast = contrast }
        case 29:
            did = "resize"
            let size = (columns: x % 2 == 0 ? columns : columns - 5, rows: y % 2 == 0 ? rows : rows - 2)
            for pane in panes {
                try pane.terminal.resize(
                    columns: size.columns, rows: size.rows, cellWidthPx: 8, cellHeightPx: 16)
            }
        default: did = "nothing"
        }

        let passed = [0, 0.01, 0.2, 0.9, 3].randomElement(using: &random)!
        for pane in panes { pane.time += passed }
        // The order says whose glyphs are packed first; both must cope.
        full.renderer.forgetFrame()
        try full.frame()
        try kept.frame()
        reused += kept.state.rows - kept.renderer.rowsBuilt
        #expect(full.renderer.rowsBuilt == full.state.rows)
        if let wrong = difference(kept, full) {
            Issue.record("seed \(seed), step \(step), after \(did): \(wrong)")
            return
        }
    }
    // Or the comparison proves nothing.
    #expect(reused > 800, "only \(reused) rows were reused")
}

@Test func typingBuildsOnlyTheRowsItTouched() throws {
    let resources = try makeResources()
    let pane = try Pane(resources, options: .init())
    pane.terminal.write("one\r\ntwo\r\nthree\r\nfour")
    try pane.frame()
    #expect(pane.renderer.rowsBuilt == rows)

    pane.terminal.write("x")
    try pane.frame()
    #expect(pane.renderer.rowsBuilt == 1)

    // A cursor that moves marks the row it left as well as the one it is on.
    pane.terminal.write("\u{1b}[1;1H")
    try pane.frame()
    #expect(pane.renderer.rowsBuilt == 2)
}

@Test func aGlowingRowAgesWithoutBeingRebuilt() throws {
    let resources = try makeResources()
    let pane = try Pane(resources, options: glowing)
    pane.terminal.write("glow\u{1b}[5;1H")
    try pane.frame()
    pane.terminal.write("\u{1b}[1;1HG\u{1b}[5;1H")
    try pane.frame()

    pane.time += 0.1
    try pane.frame()
    #expect(pane.renderer.rowsBuilt == 0)
    #expect(pane.renderer.instances.text.first?.age == 0.1)
    #expect(pane.renderer.instances.backgrounds.first?.age == 0.1)
    pane.time += 5
    try pane.frame()
    try pane.frame()
    #expect(pane.renderer.rowsBuilt == 0)
}

@Test func aReusedFadeMatchesEveryInstanceAndPixel() throws {
    let resources = try makeResources()
    var options = glowing
    options.glowDecay = 3
    let kept = try Pane(resources, options: options)
    let full = try Pane(resources, options: options)
    let start = 10_000_000.0
    for pane in [kept, full] {
        pane.time = start
        try pane.frame()
        // Stagger the changes so the two background cutoffs happen on
        // different frames. A single glyph can have several rules.
        pane.terminal.write("\u{1b}[4;9;53m漢👋\u{1b}[44m   xy\u{1b}[0m\u{1b}[5;1H")
        try pane.frame()
        pane.time += 0.25
        pane.terminal.write("\u{1b}[1;12H\u{1b}]8;;https://example.com\u{7}link\u{1b}]8;;\u{7}\u{1b}[5;1H")
        try pane.frame()
    }

    for elapsed in [0.26, 0.29, 0.61, 0.999, 1, 1.249, 1.25, 2.5, 3] {
        for pane in [kept, full] {
            pane.time = start + elapsed
            try pane.state.update(from: pane.terminal)
        }
        full.renderer.forgetFrame()
        let expected = try full.renderer.renderImage(full.state)
        let actual = try kept.renderer.renderImage(kept.state)
        #expect(kept.renderer.rowsBuilt == 0)
        #expect(kept.renderer.instances.text == full.renderer.instances.text)
        #expect(kept.renderer.instances.backgrounds == full.renderer.instances.backgrounds)
        #expect(actual.dataProvider?.data != nil)
        #expect(actual.dataProvider?.data == expected.dataProvider?.data)
    }
}

@Test func aStationaryCursorKeepsTheGlyphItCovers() throws {
    let resources = try makeResources()
    let pane = try Pane(resources, options: glowing)
    try pane.frame()
    pane.terminal.write("\u{1b}[44m漢\u{1b}[0m\u{1b}[1;2H")
    try pane.frame()
    #expect(try pane.state.cursor().isOnWideTail)
    try #require(pane.renderer.instances.text.count == 3)
    let block = Array(pane.renderer.instances.text.suffix(2))
    #expect(block[0].attributes.y & CellVertex.Flags.solid != 0)
    #expect(block[1].attributes.y & CellVertex.Flags.solid == 0)
    #expect(block[1].gridPosition == SIMD2<Int16>(0, 0))
    pane.time += 0.125
    try pane.frame()
    #expect(pane.renderer.rowsBuilt == 0)
    #expect(pane.renderer.instances.text.suffix(2).elementsEqual(block))
    #expect(pane.renderer.instances.text.first?.age == 0.125)

    // Shape and tint are properties of the overlay, even on a clean row.
    for control in ["\u{1b}[6 q", "\u{1b}]12;#80ff40\u{7}", "\u{1b}[2 q"] {
        pane.time += 0.125
        pane.terminal.write(control)
        try pane.frame()
        let actual = pane.renderer.instances.text
        pane.renderer.forgetFrame()
        try pane.frame()
        #expect(pane.renderer.instances.text == actual)
    }
}

@Test func aFrameSomebodyElseConsumedIsBuiltWhole() throws {
    let resources = try makeResources()
    let pane = try Pane(resources, options: .init())
    let other = try TerminalRenderer(resources: resources)
    pane.terminal.write("before")
    try pane.frame()

    // The other renderer clears the flags that said this row had changed.
    pane.terminal.write("\u{1b}[1;1Hafter!\u{1b}[5;1H")
    try pane.state.update(from: pane.terminal)
    try other.prepareFrame(pane.state)
    try pane.renderer.prepareFrame(pane.state)
    #expect(pane.renderer.rowsBuilt == rows)
    #expect(pane.renderer.instances.text == other.instances.text)
}

/// Repeatable, so a failing seed can be run again.
private struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
