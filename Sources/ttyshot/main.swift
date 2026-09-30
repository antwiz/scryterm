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
import TTYPty
import TTYRender
import TTYSession
import TTYVT
import UniformTypeIdentifiers

struct Options {
    var columns = 80
    var rows = 24
    var pointSize: Double = 13
    var scale: Double = 2
    var font: String?
    var settle = 0.8
    var send: String?
    var glow: Float = 0
    var glowDecay: Float = 12
    var minimumContrast: Double = 1.0
    var output = "/tmp/ttyshot.png"
    var command: [String] = []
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
        case "--size": options.pointSize = Double(value()) ?? options.pointSize
        case "--scale": options.scale = Double(value()) ?? options.scale
        case "--font": options.font = value()
        case "--settle": options.settle = Double(value()) ?? options.settle
        case "--send": options.send = value()
        case "--glow": options.glow = Float(value()) ?? options.glow
        case "--glow-decay": options.glowDecay = Float(value()) ?? options.glowDecay
        case "--min-contrast": options.minimumContrast = Double(value()) ?? 1
        case "--out": options.output = value()
        case "--sample": options.sample = true
        default:
            FileHandle.standardError.write(Data("unknown option \(first)\n".utf8))
            exit(2)
        }
    }
    return options
}

let options = parseOptions()

let fonts = FontStack(
    families: options.font.map { [$0] } ?? FontStack.defaultFamilies,
    pointSize: options.pointSize,
    scale: options.scale
)

var rendererOptions = TerminalRenderer.Options()
rendererOptions.glowStrength = options.glow
rendererOptions.glowDecay = options.glowDecay
rendererOptions.effectsEnabled = options.glow > 0
rendererOptions.minimumContrast = options.minimumContrast

let renderer = try TerminalRenderer(fonts: fonts, options: rendererOptions)
let state = try RenderState()

/// A canned stream covering the cases that break renderers, so the reference
/// image is stable and does not depend on any installed program.
let sampleStream = """
\u{1b}[1;38;2;255;92;170mttyerminal\u{1b}[0m \u{1b}[2m-- CoreText atlas + Metal cell pass\u{1b}[0m\r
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
\u{1b}[38;2;130;170;255m~/projects/ttyerminal\u{1b}[0m \u{1b}[38;2;120;200;140mmain\u{1b}[0m $ 
"""

// Offscreen target. `.renderTarget` to draw into it, `.shaderRead` so the
// blit below can read it back.
let surface = renderer.surfaceSize(columns: options.columns, rows: options.rows)
let descriptor = MTLTextureDescriptor.texture2DDescriptor(
    pixelFormat: .bgra8Unorm,
    width: surface.width,
    height: surface.height,
    mipmapped: false
)
descriptor.usage = [.renderTarget, .shaderRead]
descriptor.storageMode = .managed
guard let target = renderer.device.makeTexture(descriptor: descriptor) else {
    FileHandle.standardError.write(Data("could not allocate the render target\n".utf8))
    exit(1)
}

var session: TerminalSession?

if options.sample {
    let terminal = try Terminal(columns: options.columns, rows: options.rows)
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
            cellWidthPx: fonts.metrics.cellWidth,
            cellHeightPx: fonts.metrics.cellHeight
        )
    )
    session = live
    Thread.sleep(forTimeInterval: 0.35)

    if let input = options.send {
        try live.send(input)
    }

    if options.glow > 0 {
        // The recency effect is a diff against the previous frame, and a cell
        // seen for the first time counts as settled -- otherwise the initial
        // paint of a screen would flash in its entirety. So draw a baseline
        // frame here, after the input has been echoed but before the output it
        // produces arrives. Whatever changes after this is what glows.
        //
        // It has to be a *draw*, not just an update: the recency tracker is
        // populated while a frame is built, so an update that is superseded
        // before any draw leaves the tracker none the wiser.
        Thread.sleep(forTimeInterval: 0.15)
        try live.withTerminal { try state.update(from: $0) }
        try renderer.draw(state, into: target)
    }

    Thread.sleep(forTimeInterval: options.settle)
    try live.withTerminal { try state.update(from: $0) }
}

try renderer.draw(state, into: target)

// Read the texture back. BGRA8 premultiplied is exactly what CoreGraphics
// wants with byteOrder32Little, so no channel shuffling is needed.
let bytesPerRow = surface.width * 4
var pixels = [UInt8](repeating: 0, count: bytesPerRow * surface.height)
pixels.withUnsafeMutableBytes { buffer in
    target.getBytes(
        buffer.baseAddress!,
        bytesPerRow: bytesPerRow,
        from: MTLRegionMake2D(0, 0, surface.width, surface.height),
        mipmapLevel: 0
    )
}

guard let provider = CGDataProvider(data: Data(pixels) as CFData),
      let image = CGImage(
        width: surface.width,
        height: surface.height,
        bitsPerComponent: 8,
        bitsPerPixel: 32,
        bytesPerRow: bytesPerRow,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGBitmapInfo(
            rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue
                | CGBitmapInfo.byteOrder32Little.rawValue
        ),
        provider: provider,
        decode: nil,
        shouldInterpolate: false,
        intent: .defaultIntent
      )
else {
    FileHandle.standardError.write(Data("could not build an image\n".utf8))
    exit(1)
}

let url = URL(fileURLWithPath: options.output)
guard let destination = CGImageDestinationCreateWithURL(
    url as CFURL, UTType.png.identifier as CFString, 1, nil
) else {
    FileHandle.standardError.write(Data("could not create \(options.output)\n".utf8))
    exit(1)
}
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else {
    FileHandle.standardError.write(Data("could not write \(options.output)\n".utf8))
    exit(1)
}

session?.terminate()

let metrics = fonts.metrics
print("""
font        \(fonts.familyName) \(options.pointSize)pt @\(options.scale)x
cell        \(metrics.cellWidth)x\(metrics.cellHeight)px  baseline \(metrics.baseline)
grid        \(options.columns)x\(options.rows)
surface     \(surface.width)x\(surface.height)px
glyphs      \(renderer.atlas.count) cached
wrote       \(options.output)
""")
