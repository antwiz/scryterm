// Renders one frame to a PNG, with no window involved.
//
// This is the renderer's verification path. A window shows you the current
// frame; a PNG can be inspected closely, diffed against a previous run, and
// produced in a test or on a machine with no display.
//
//   swift run ttyshot --out /tmp/shell.png
//   swift run ttyshot --out /tmp/vim.png --settle 1.5 -- vim -u NONE
//   swift run ttyshot --out /tmp/glow.png --glow 1.0 --font "Menlo" -- top -l 2

import CoreGraphics
import Foundation
import ImageIO
import Metal
import TTYApp
import TTYPty
import TTYRender
import TTYSession
import TTYTheme
import TTYVT
import UniformTypeIdentifiers

struct Options {
    var columns = 80
    var rows = 24
    /// Device pixels per point for the rendered image.
    var scale: Double = 2
    var settle = 0.8
    var send: String?
    var output = "/tmp/ttyshot.png"
    var command: [String] = []
    /// A stylesheet that sets palette, typography, chrome and effects.
    var theme: String?
    /// The half of the theme to draw, for one that has a day and a night.
    /// Not the system's: a reference image must not change with the evening.
    var appearance = ThemeAppearance.dark
    /// Overriding flags, layered over the theme as !important. The same
    /// layer scry uses, so a screenshot shows what the app would.
    var overrides = ThemeOverrides()
    /// Feed a canned VT stream instead of spawning anything, for a
    /// deterministic reference image.
    var sample = false
}

func parseOptions() -> Options {
    var options = Options()
    var arguments = Array(CommandLine.arguments.dropFirst())
    while let first = arguments.first {
        if first == "--" {
            arguments.removeFirst()
            options.command = arguments
            break
        }
        guard first.hasPrefix("--") else {
            options.command = arguments
            break
        }
        arguments.removeFirst()
        func value() -> String {
            guard !arguments.isEmpty else {
                FileHandle.standardError.write(Data("missing value for \(first)\n".utf8))
                exit(2)
            }
            return arguments.removeFirst()
        }
        switch first {
        case "--columns": options.columns = Int(value()) ?? options.columns
        case "--rows": options.rows = Int(value()) ?? options.rows
        case "--size": options.overrides.fontSize = Double(value())
        case "--scale": options.scale = Double(value()) ?? options.scale
        case "--font": options.overrides.fontFamily = value()
        case "--theme": options.theme = value()
        case "--appearance":
            guard let appearance = ThemeAppearance(rawValue: value()) else {
                FileHandle.standardError.write(Data("--appearance expects light or dark\n".utf8))
                exit(2)
            }
            options.appearance = appearance
        case "--settle": options.settle = Double(value()) ?? options.settle
        case "--send": options.send = value()
        case "--glow": options.overrides.recencyGlow = Double(value())
        case "--glow-decay": options.overrides.recencyDecay = Double(value())
        case "--min-contrast": options.overrides.minimumContrast = Double(value())
        case "--out": options.output = value()
        case "--sample": options.sample = true
        case "--pixel-scale": options.overrides.pixelScale = Int(value())
        case "--pixelize": options.overrides.pixelMode = "threshold"
        case "--bdf": options.overrides.bitmapFont = value()
        default:
            FileHandle.standardError.write(Data("unknown option \(first)\n".utf8))
            exit(2)
        }
    }
    return options
}

let options = parseOptions()

// The same loading path as the app, so a screenshot shows what it would.
let loaded: ThemeLoading.Loaded
let glyphs: any GlyphProvider
do {
    loaded = try ThemeLoading.load(
        path: options.theme, overrides: options.overrides, appearance: options.appearance)
    for diagnostic in loaded.diagnostics {
        FileHandle.standardError.write(Data("theme: \(diagnostic)\n".utf8))
    }
    glyphs = try ThemeBridge.glyphProvider(
        for: loaded.theme, displayScale: options.scale
    ).glyphs
} catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}
let theme = loaded.theme
let rendererOptions = ThemeBridge.rendererOptions(for: theme)

let renderer = try TerminalRenderer(glyphs: glyphs, options: rendererOptions)
let state = try RenderState()

/// A canned stream covering the cases that break renderers, so the reference
/// image is stable and does not depend on any installed program.
let sampleStream = """
    \u{1b}[1;38;2;255;92;170mScry\u{1b}[0m \u{1b}[2m-- CoreText atlas + Metal cell pass\u{1b}[0m\r
    \r
    \u{1b}[1mbold\u{1b}[0m \u{1b}[3mitalic\u{1b}[0m \u{1b}[1;3mbold italic\u{1b}[0m \u{1b}[4munderline\u{1b}[0m \u{1b}[9mstrike\u{1b}[0m \u{1b}[53moverline\u{1b}[0m\r
    \u{1b}[7minverse\u{1b}[0m \u{1b}[2mfaint\u{1b}[0m \u{1b}[4:3;58;2;255;80;80mcolored underline\u{1b}[0m\r
    \r
    \u{1b}[38;5;196m196 \u{1b}[38;5;46m46 \u{1b}[38;5;33m33 \u{1b}[38;5;226m226 \u{1b}[38;5;201m201\u{1b}[0m  \u{1b}[48;2;30;20;50m 24-bit bg \u{1b}[0m\r
    \u{1b}[2mlow contrast on dark: \u{1b}[38;2;40;40;44mrgb(40,40,44)\u{1b}[0m\r
    \r
    wide  \u{1b}[38;2;120;220;232m日本語テキスト\u{1b}[0m  emoji \u{1b}[0m🜁 🔥 🌒 ✨\r
    marks  e\u{301} a\u{308} o\u{303} u\u{30a}   ligature-ish  != >= -> =>\r
    \r
    box   \u{250c}\u{2500}\u{2500}\u{2500}\u{252c}\u{2500}\u{2500}\u{2500}\u{2510}  \u{2502} hud \u{2502}  \u{2514}\u{2500}\u{2500}\u{2500}\u{2534}\u{2500}\u{2500}\u{2500}\u{2518}\r
    block \u{2588}\u{2593}\u{2592}\u{2591}  shade \u{2596}\u{2597}\u{2598}\u{259d}  arrows \u{2190}\u{2191}\u{2192}\u{2193}  math \u{2211}\u{221a}\u{222b}\u{2260}\r
    \r
    \u{1b}[38;2;130;170;255m~/projects/scry\u{1b}[0m \u{1b}[38;2;120;200;140mmain\u{1b}[0m $ 
    """

var session: TerminalSession?

if options.sample {
    let terminal = try Terminal(columns: options.columns, rows: options.rows)
    ThemeBridge.applyColors(theme, to: terminal)
    terminal.write(sampleStream)
    try state.update(from: terminal)
} else {
    let configuration: PtyProcess.Configuration =
        if options.command.isEmpty {
            .loginShell()
        } else {
            .init(executable: options.command[0], arguments: options.command)
        }
    let live = try TerminalSession(
        configuration,
        size: PtySize(
            columns: options.columns,
            rows: options.rows,
            cellWidthPx: glyphs.metrics.cellWidth,
            cellHeightPx: glyphs.metrics.cellHeight
        ),
        configure: { ThemeBridge.applyColors(theme, to: $0) }
    )
    session = live
    Thread.sleep(forTimeInterval: 0.35)

    if let input = options.send {
        try live.send(input)
    }

    if theme.effectsEnabled {
        // The recency effect is a diff against the previous frame, and a cell
        // seen for the first time counts as settled -- otherwise the initial
        // paint of a screen would flash in its entirety. So build a baseline
        // frame here, after the input has been echoed but before the output it
        // produces arrives. Whatever changes after this is what glows.
        //
        // It has to be a real frame build, not just an update: the recency
        // tracker is populated while a frame is built, so an update that is
        // superseded before any draw leaves the tracker none the wiser.
        Thread.sleep(forTimeInterval: 0.15)
        try live.withTerminal { try state.update(from: $0) }
        _ = try renderer.renderImage(state)
    }

    Thread.sleep(forTimeInterval: options.settle)
    try live.withTerminal { try state.update(from: $0) }
}

let surface = renderer.surfaceSize(columns: options.columns, rows: options.rows)

// Draw and read back through the renderer's own capture path, which scry
// uses too -- one place where a frame becomes an image.
let image: CGImage
do {
    image = try renderer.renderImage(state)
} catch {
    FileHandle.standardError.write(Data("render failed: \(error)\n".utf8))
    exit(1)
}

let url = URL(fileURLWithPath: options.output)
guard
    let destination = CGImageDestinationCreateWithURL(
        url as CFURL, UTType.png.identifier as CFString, 1, nil
    )
else {
    FileHandle.standardError.write(Data("could not create \(options.output)\n".utf8))
    exit(1)
}
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else {
    FileHandle.standardError.write(Data("could not write \(options.output)\n".utf8))
    exit(1)
}

session?.terminate()

let metrics = glyphs.metrics
print(
    """
    font        \(glyphs.displayName) \(theme.fontSize)pt @\(options.scale)x
    cell        \(metrics.cellWidth)x\(metrics.cellHeight)px  baseline \(metrics.baseline)  scale \(theme.pixel.scale)x
    grid        \(options.columns)x\(options.rows)
    surface     \(surface.width)x\(surface.height)px
    glyphs      \(renderer.atlas.count) cached
    wrote       \(options.output)
    """)
