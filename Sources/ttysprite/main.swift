// Draws a sprite's animations as a contact sheet: one row per animation,
// its frames left to right, on a checkerboard so clear pixels read as clear.
//
//   swift run ttysprite themes/sprites/owl.sprite owl.png
//   swift run ttysprite themes/sprites/owl.sprite owl.png --scale 8 --background "#ead9b4"
//
// The background option previews a sprite on the theme it is meant for;
// `--background none` leaves clear pixels clear, for a sprite laid over a
// page rather than shown on its theme.
// Name a `.gif` and it plays instead: every animation in turn, looped, with
// the particles it throws -- which a contact sheet cannot show.
//
//   swift run ttysprite themes/sprites/dragon.sprite dragon.gif --background "#3b2416"

import CoreGraphics
import Foundation
import ImageIO
import TTYTheme
import UniformTypeIdentifiers

var arguments = Array(CommandLine.arguments.dropFirst())
var scale = 6
var background: ThemeColor?
var clear = false
var positional: [String] = []
while let argument = arguments.first {
    arguments.removeFirst()
    switch argument {
    case "--scale": scale = Int(arguments.removeFirst()) ?? scale
    case "--background":
        let value = arguments.removeFirst()
        if value == "none" { clear = true } else { background = ThemeColor(hex: value) }
    default: positional.append(argument)
    }
}
guard positional.count == 2 else {
    FileHandle.standardError.write(
        Data("usage: ttysprite <file.sprite> <out.png|out.gif> [--scale n] [--background #rrggbb|none]\n".utf8))
    exit(2)
}

let sheet: SpriteSheet
do {
    sheet = try SpriteSheet(contentsOf: positional[0])
} catch {
    FileHandle.standardError.write(Data("\(positional[0]): \(error)\n".utf8))
    exit(1)
}

// Animations in file order would be nicer, but the sheet keeps a dictionary;
// moods first, in the order they escalate, then anything else by name.
let moods = ["idle", "working", "waiting", "done", "failed"]
let names =
    moods.filter { sheet.animations[$0] != nil }
    + sheet.animations.keys.filter { !moods.contains($0) }.sorted()

func colorRef(_ color: ThemeColor) -> (CGFloat, CGFloat, CGFloat) {
    (CGFloat(color.red) / 255, CGFloat(color.green) / 255, CGFloat(color.blue) / 255)
}

// Every animation of a sprite is one size, but an ornament's parts are not.
let sheetWidth = sheet.animations.values.map(\.width).max() ?? sheet.width
let sheetHeight = sheet.animations.values.map(\.height).max() ?? sheet.height

if positional[1].hasSuffix(".gif") {
    writeAnimation(to: positional[1])
    exit(0)
}

/// Plays each animation for a few seconds, a frame of the GIF every tick,
/// throwing bursts as the app does: once each time a frame comes round.
@MainActor func writeAnimation(to path: String) {
    let tick = 1.0 / 25
    // Room around the sprite for what it throws.
    let margin = max(8, sheetWidth / 3)
    let canvasWidth = (sheetWidth + 2 * margin) * scale
    let canvasHeight = (sheetHeight + 2 * margin) * scale
    var frames: [CGImage] = []
    for name in names {
        guard let animation = sheet.animations[name] else { continue }
        let cycle = Double(animation.frames.count) / animation.fps
        let duration = max(2.5, (2.5 / cycle).rounded(.up) * cycle)
        var particles = SpriteParticles()
        var shown: (Int, Int)?
        var t = 0.0
        while t < duration {
            let step = Int(t * animation.fps)
            let index = step % animation.frames.count
            if shown.map({ $0 != (index, step / animation.frames.count) }) ?? true {
                shown = (index, step / animation.frames.count)
                for emit in animation.emits(at: index) {
                    guard let emitter = sheet.emitters[emit.emitter] else { continue }
                    particles.emit(emitter, x: Double(emit.x), y: Double(emit.y), at: t)
                }
            }
            particles.prune(at: t)
            guard
                let context = CGContext(
                    data: nil, width: canvasWidth, height: canvasHeight, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )
            else { exit(1) }
            context.translateBy(x: 0, y: CGFloat(canvasHeight))
            context.scaleBy(x: 1, y: -1)
            if !clear {
                let back = background ?? ThemeColor(red: 40, green: 40, blue: 48)
                let (br, bg, bb) = colorRef(back)
                context.setFillColor(red: br, green: bg, blue: bb, alpha: 1)
                context.fill(CGRect(x: 0, y: 0, width: canvasWidth, height: canvasHeight))
            }
            func plot(_ x: Int, _ y: Int, _ color: ThemeColor) {
                let (r, g, b) = colorRef(color)
                context.setFillColor(red: r, green: g, blue: b, alpha: 1)
                context.fill(CGRect(x: (x + margin) * scale, y: (y + margin) * scale, width: scale, height: scale))
            }
            let flying = particles.particles(at: t)
            for (_, particle) in flying where particle.behind {
                for (x, y) in particle.pixels { plot(x, y, particle.color) }
            }
            let frame = animation.frames[index]
            for y in 0..<animation.height {
                for x in 0..<animation.width {
                    if let color = frame[y * animation.width + x] { plot(x, y, color) }
                }
            }
            for (_, particle) in flying where !particle.behind {
                for (x, y) in particle.pixels { plot(x, y, particle.color) }
            }
            if let image = context.makeImage() { frames.append(image) }
            t += tick
        }
        print(
            "\(name): \(animation.frames.count) frame(s) at \(animation.fps) fps, "
                + "\(sheet.emitters.isEmpty ? "no" : "\(animation.emits.joined().count)") burst(s) a cycle")
    }
    guard
        let destination = CGImageDestinationCreateWithURL(
            URL(fileURLWithPath: path) as CFURL, UTType.gif.identifier as CFString, frames.count, nil
        )
    else { exit(1) }
    CGImageDestinationSetProperties(
        destination,
        [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]
        ] as CFDictionary)
    let delay = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: tick]] as CFDictionary
    for frame in frames { CGImageDestinationAddImage(destination, frame, delay) }
    guard CGImageDestinationFinalize(destination) else { exit(1) }
    print("wrote \(path) (\(canvasWidth)x\(canvasHeight), \(frames.count) frames)")
}

let gap = 2
let cellWidth = (sheetWidth + gap) * scale
let cellHeight = (sheetHeight + gap) * scale
let columns = sheet.animations.values.map(\.frames.count).max() ?? 1
let width = columns * cellWidth + gap * scale
let height = names.count * cellHeight + gap * scale

guard
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )
else { exit(1) }
// Top-down, so row 0 of a frame is the top of the image.
context.translateBy(x: 0, y: CGFloat(height))
context.scaleBy(x: 1, y: -1)

func fill(_ color: ThemeColor, _ rect: CGRect) {
    context.setFillColor(
        red: CGFloat(color.red) / 255, green: CGFloat(color.green) / 255,
        blue: CGFloat(color.blue) / 255, alpha: 1)
    context.fill(rect)
}

if !clear { fill(ThemeColor(red: 40, green: 40, blue: 48), CGRect(x: 0, y: 0, width: width, height: height)) }
for (row, name) in names.enumerated() {
    guard let animation = sheet.animations[name] else { continue }
    for (column, frame) in animation.frames.enumerated() {
        let originX = gap * scale + column * cellWidth
        let originY = gap * scale + row * cellHeight
        for y in 0..<animation.height {
            for x in 0..<animation.width {
                let rect = CGRect(x: originX + x * scale, y: originY + y * scale, width: scale, height: scale)
                if let color = frame[y * animation.width + x] {
                    fill(color, rect)
                } else if clear {
                    continue
                } else if let background {
                    fill(background, rect)
                } else {
                    let light = (x + y) % 2 == 0
                    fill(
                        light ? ThemeColor(red: 90, green: 90, blue: 100) : ThemeColor(red: 70, green: 70, blue: 80),
                        rect)
                }
            }
        }
    }
    print("\(name): \(animation.frames.count) frame(s) at \(Int(animation.fps)) fps")
}

guard let image = context.makeImage(),
    let destination = CGImageDestinationCreateWithURL(
        URL(fileURLWithPath: positional[1]) as CFURL, UTType.png.identifier as CFString, 1, nil
    )
else { exit(1) }
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else { exit(1) }
print("wrote \(positional[1]) (\(width)x\(height) at \(scale)x; the sprite is \(sheet.width)x\(sheet.height))")
