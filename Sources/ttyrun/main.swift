// Runs a real program on a real pty and prints the frame it produced.
//
// This is the renderer's corpus. A static string exercises the parser but not
// the things that actually break a renderer: full-screen redraws, alternate
// screen, cursor addressing, partial updates, programs that repaint on
// SIGWINCH. Run vim or htop through this and the render state shows what a
// renderer would have to draw.
//
//   swift run ttyrun                            # login shell, one frame
//   swift run ttyrun -- vim                      # a full-screen program
//   swift run ttyrun --settle 1.5 -- htop
//   swift run ttyrun --send $'ihello\x1b' -- vim  # type, then capture

import Dispatch
import Foundation
import GhosttyVt
import TTYPty
import TTYSession
import TTYVT

struct Options {
    var columns = 80
    var rows = 24
    var cellWidth = 8
    var cellHeight = 17
    /// How long to let the program draw before capturing.
    var settle = 0.6
    /// Input to send once the program has started.
    var send: String?
    var command: [String] = []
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
        case "--settle": options.settle = Double(value()) ?? options.settle
        case "--send": options.send = value()
        default:
            FileHandle.standardError.write(Data("unknown option \(first)\n".utf8))
            exit(2)
        }
    }
    return options
}

let options = parseOptions()

let size = PtySize(
    columns: options.columns,
    rows: options.rows,
    cellWidthPx: options.cellWidth,
    cellHeightPx: options.cellHeight
)

let configuration: PtyProcess.Configuration =
    if options.command.isEmpty {
        .loginShell()
    } else {
        .init(executable: options.command[0], arguments: options.command)
    }

// The read queue signals this; the main thread waits on it rather than
// sleeping blind, so a program that exits early does not cost us the settle.
let exited = DispatchSemaphore(value: 0)
let session = try TerminalSession(
    configuration,
    size: size,
    onExit: { _ in exited.signal() }
)

if let input = options.send {
    // Give the program time to install its input handling before typing.
    Thread.sleep(forTimeInterval: 0.3)
    try session.send(input)
}

_ = exited.wait(timeout: .now() + options.settle)

// Capture one frame the way a renderer would: lock, snapshot, release.
let state = try RenderState()
try session.withTerminal { try state.update(from: $0) }

let colors = try state.colors()
let cursor = try state.cursor()

let scratch = UnsafeMutableRawBufferPointer.allocate(byteCount: 64, alignment: 1)
defer { scratch.deallocate() }

var out = ""
out += "\u{1b}[2m"
out += "command   \(configuration.arguments.joined(separator: " "))\n"
out += "grid      \(state.columns)x\(state.rows)  cell \(options.cellWidth)x\(options.cellHeight)px\n"
out += "term      \(configuration.term)\n"
out += "cursor    "
if cursor.visible, cursor.viewport_has_value {
    out += "(\(cursor.viewport_x), \(cursor.viewport_y)) style=\(cursor.visual_style.rawValue)"
} else {
    out += "hidden"
}
out += "\n"
out += "exit      \(session.exit.map(String.init(describing:)) ?? "still running")\n"
out += "\u{1b}[0m"
out += "\u{1b}[2m" + String(repeating: "\u{2500}", count: state.columns + 2) + "\u{1b}[0m\n"

try state.forEachRow { row in
    out += "\u{1b}[2m\u{2502}\u{1b}[0m"
    try row.forEachCell { cell in
        // Empty means blank or the tail of a wide character, whose glyph the
        // preceding cell owns. Either way there is nothing to paint.
        guard cell.graphemeCount > 0 else {
            out += " "
            return
        }
        var prefix = ""
        if cell.hasStyling {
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
    out += "\u{1b}[2m\u{2502}\u{1b}[0m\n"
}

out += "\u{1b}[2m" + String(repeating: "\u{2500}", count: state.columns + 2) + "\u{1b}[0m\n"
_ = colors
print(out, terminator: "")

session.terminate()
