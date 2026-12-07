// Render-state smoke test.
//
// Feeds VT bytes into a terminal, reads the frame back out through the render
// state, and re-emits it as ANSI on stdout. This is the renderer's entire data
// path with the GPU removed: if the output here is right, the only thing left
// between it and pixels is rasterization.
//
//   swift run ttyvt-dump              # built-in sample content
//   ... | swift run ttyvt-dump -      # read VT bytes from stdin

import Foundation
import GhosttyVt
import TTYVT

let columns = 80
let rows = 12

let terminal = try Terminal(columns: columns, rows: rows)
let state = try RenderState()

if CommandLine.arguments.dropFirst().first == "-" {
    // Chunked deliberately: a real pty read splits escape sequences and UTF-8
    // across reads, and the parser is expected to cope.
    while let chunk = try FileHandle.standardInput.read(upToCount: 4096), !chunk.isEmpty {
        chunk.withUnsafeBytes { terminal.write($0) }
    }
} else {
    terminal.write(
        """
        \u{1b}[1;38;2;255;92;170mScry\u{1b}[0m \u{1b}[2mrender-state smoke test\u{1b}[0m\r
        \r
        \u{1b}[1;32mbold green\u{1b}[0m  \u{1b}[4munderline\u{1b}[0m  \u{1b}[3mitalic\u{1b}[0m  \u{1b}[7minverse\u{1b}[0m  \u{1b}[9mstrike\u{1b}[0m\r
        \u{1b}[38;5;33mpalette 33\u{1b}[0m  \u{1b}[48;2;40;20;60m  24-bit bg  \u{1b}[0m\r
        wide: \u{1b}[38;2;120;220;232m日本語\u{1b}[0m  emoji: 🜁🜂🜃🜄  combining: e\u{301}a\u{308}\r
        box: \u{250c}\u{2500}\u{2500}\u{2510} \u{2502}hud\u{2502} \u{2514}\u{2500}\u{2500}\u{2518}  blocks: \u{2588}\u{2593}\u{2592}\u{2591}\r
        """)
}

try state.update(from: terminal)

let colors = try state.colors()
let cursor = try state.cursor()
let overscan = try state.overscan()

func hex(_ c: GhosttyColorRgb) -> String {
    String(format: "#%02x%02x%02x", c.r, c.g, c.b)
}

var out = ""
out += "grid        \(state.columns)x\(state.rows)\n"
out += "dirty       \(state.dirty)\n"
out += "background  \(hex(colors.background))\n"
out += "foreground  \(hex(colors.foreground))\n"
out += "cursor      "
if cursor.visible, cursor.viewport_has_value {
    out += "(\(cursor.viewport_x), \(cursor.viewport_y)) style=\(cursor.visual_style.rawValue)"
    out += cursor.blinking ? " blinking" : ""
} else {
    out += "hidden"
}
out += "\n"
out += "overscan    above=\(overscan.above) below=\(overscan.below)\n"
out += "palette[9]  \(hex(colors.palette.9))\n\n"

// One scratch buffer for the whole frame, as a real renderer would do. 64
// bytes is far more than any single grapheme cluster needs.
let scratch = UnsafeMutableRawBufferPointer.allocate(byteCount: 64, alignment: 1)
defer { scratch.deallocate() }

var visited = 0
var styled = 0

try state.forEachRow { row in
    visited += 1
    out += String(format: "%3d %@ ", row.viewportY, row.isDirty ? "*" : " ")

    try row.forEachCell { cell in
        // An empty cell is either genuinely blank or the tail half of a wide
        // character, whose glyph belongs to the preceding cell. Emitting a
        // space here is why CJK looks spaced out in this dump; the real
        // renderer draws the glyph across both cells and paints nothing here.
        guard cell.graphemeCount > 0 else {
            out += " "
            return
        }

        var prefix = ""
        if cell.hasStyling {
            styled += 1
            let style = try cell.style()
            if style.isBold { prefix += "\u{1b}[1m" }
            if style.isFaint { prefix += "\u{1b}[2m" }
            if style.isItalic { prefix += "\u{1b}[3m" }
            if style.underlineStyle != 0 { prefix += "\u{1b}[4m" }
            if style.isInverse { prefix += "\u{1b}[7m" }
            if style.isStruckThrough { prefix += "\u{1b}[9m" }
        }
        if let fg = cell.foregroundColor {
            prefix += "\u{1b}[38;2;\(fg.r);\(fg.g);\(fg.b)m"
        }
        if let bg = cell.backgroundColor {
            prefix += "\u{1b}[48;2;\(bg.r);\(bg.g);\(bg.b)m"
        }

        let length = try cell.graphemeUTF8(into: scratch)
        let text = String(
            decoding: UnsafeRawBufferPointer(rebasing: scratch[0..<length]),
            as: UTF8.self
        )
        out += prefix.isEmpty ? text : prefix + text + "\u{1b}[0m"
    }

    if let selection = row.selection {
        out += "  \u{1b}[2m<- selected \(selection)\u{1b}[0m"
    }
    out += "\n"
}

try state.markClean()
out += "\nvisited \(visited) rows, \(styled) styled cells; dirty after clean: \(state.dirty)\n"

print(out, terminator: "")
