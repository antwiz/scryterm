// Draws a sprite's animations as a contact sheet: one row per animation,
// its frames left to right, on a checkerboard so clear pixels read as clear.
//
//   swift run ttysprite themes/sprites/owl.sprite owl.png
//   swift run ttysprite themes/sprites/owl.sprite owl.png --scale 8 --background "#ead9b4"
//
// The background option previews a sprite on the theme it is meant for.

import CoreGraphics
import Foundation
import ImageIO
import TTYTheme
import UniformTypeIdentifiers

var arguments = Array(CommandLine.arguments.dropFirst())
var scale = 6
var background: ThemeColor?
var positional: [String] = []
while let argument = arguments.first {
    arguments.removeFirst()
    switch argument {
    case "--scale": scale = Int(arguments.removeFirst()) ?? scale
    case "--background": background = ThemeColor(hex: arguments.removeFirst())
    default: positional.append(argument)
    }
}
guard positional.count == 2 else {
    FileHandle.standardError.write(Data("usage: ttysprite <file.sprite> <out.png> [--scale n] [--background #rrggbb]\n".utf8))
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
let names = moods.filter { sheet.animations[$0] != nil }
    + sheet.animations.keys.filter { !moods.contains($0) }.sorted()
let gap = 2
let cellWidth = (sheet.width + gap) * scale
let cellHeight = (sheet.height + gap) * scale
let columns = sheet.animations.values.map(\.frames.count).max() ?? 1
let width = columns * cellWidth + gap * scale
let height = names.count * cellHeight + gap * scale

guard let context = CGContext(
    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else { exit(1) }
// Top-down, so row 0 of a frame is the top of the image.
context.translateBy(x: 0, y: CGFloat(height))
context.scaleBy(x: 1, y: -1)

func fill(_ color: ThemeColor, _ rect: CGRect) {
    context.setFillColor(red: CGFloat(color.red) / 255, green: CGFloat(color.green) / 255,
                         blue: CGFloat(color.blue) / 255, alpha: 1)
    context.fill(rect)
}

fill(ThemeColor(red: 40, green: 40, blue: 48), CGRect(x: 0, y: 0, width: width, height: height))
for (row, name) in names.enumerated() {
    guard let animation = sheet.animations[name] else { continue }
    for (column, frame) in animation.frames.enumerated() {
        let originX = gap * scale + column * cellWidth
        let originY = gap * scale + row * cellHeight
        for y in 0..<sheet.height {
            for x in 0..<sheet.width {
                let rect = CGRect(x: originX + x * scale, y: originY + y * scale, width: scale, height: scale)
                if let color = frame[y * sheet.width + x] {
                    fill(color, rect)
                } else if let background {
                    fill(background, rect)
                } else {
                    let light = (x + y) % 2 == 0
                    fill(light ? ThemeColor(red: 90, green: 90, blue: 100) : ThemeColor(red: 70, green: 70, blue: 80), rect)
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
