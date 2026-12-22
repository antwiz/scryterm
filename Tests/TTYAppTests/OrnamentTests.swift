import AppKit
import TTYTheme
import Testing

@testable import TTYApp

@MainActor
private func ornamentFile(_ text: String) throws -> (String, () -> Void) {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let path = folder.appendingPathComponent("o.sprite").path
    try text.write(toFile: path, atomically: true, encoding: .utf8)
    return (path, { try? FileManager.default.removeItem(at: folder) })
}

// A rule whose tile is 2 pixels long and 3 across, with a red cap at its
// start and a blue centrepiece 1 pixel long.
private let rule = """
    colors
      g #00ff00
      r #ff0000
      b #0000ff
    animation horizontal
      g.
      gg
      g.
    animation horizontal-start
      r
      r
      r
    animation horizontal-center
      b
      b
      b
    """

@Test func eachAnimationKeepsItsOwnSize() throws {
    let sheet = try SpriteSheet(parsing: "colors\n  k #000000\nanimation a\n  kk\n  kk\nanimation b\n  kkkk\n")
    #expect(sheet.animations["a"]?.width == 2 && sheet.animations["a"]?.height == 2)
    #expect(sheet.animations["b"]?.width == 4 && sheet.animations["b"]?.height == 1)
    #expect(sheet.width == 2 && sheet.height == 2, "a sprite is placed by its first animation")
}

@Test func anOrnamentResolvesBesideItsTheme() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let theme = folder.appendingPathComponent("t.css")
    try """
    ornament.window { source: "art/frame.sprite"; scale: 2; inset: 3; }
    ornament.divider { source: "art/rod.sprite"; opacity: 0.5; }
    """.write(to: theme, atomically: true, encoding: .utf8)
    let resolved = ResolvedTheme(try Cascade.load(contentsOf: theme.path))
    let frame = try #require(resolved.ornaments[.window])
    #expect(frame.source == folder.appendingPathComponent("art/frame.sprite").path)
    #expect(frame.scale == 2 && frame.inset == 3)
    #expect(resolved.ornaments[.divider]?.opacity == 0.5)
    #expect(resolved.ornaments[.tab] == nil)
}

@MainActor
@Test func aRuleTilesWholePartsWithItsCapAndCentrepiece() throws {
    let (path, cleanUp) = try ornamentFile(rule)
    defer { cleanUp() }
    let ornament = try #require(Ornament(OrnamentStyle(source: path)))
    #expect(ornament.thickness(.horizontal, pixel: 2) == 6)
    #expect(ornament.thickness(.vertical, pixel: 2) == 0, "a direction the sheet lacks draws nothing")

    // Drawn at 2 points a pixel into a 21x6 bitmap, one point per pixel.
    let width = 21
    let height = 6
    let context = try #require(
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.translateBy(x: 0, y: CGFloat(height))
    context.scaleBy(x: 1, y: -1)
    ornament.drawRule(
        in: CGRect(x: 0, y: 0, width: width, height: height), .horizontal, pixel: 2,
        context: context)
    let data = try #require(context.data).assumingMemoryBound(to: UInt8.self)
    let row = context.bytesPerRow
    // Memory is top-down: the first row of bytes is the top of the image.
    func color(_ x: Int, _ y: Int) -> (UInt8, UInt8, UInt8, UInt8) {
        let i = y * row + x * 4
        return (data[i], data[i + 1], data[i + 2], data[i + 3])
    }
    #expect(color(0, 0) == (255, 0, 0, 255), "the cap at the start")
    #expect(color(2, 0) == (0, 255, 0, 255), "then the tile")
    #expect(color(4, 0).3 == 0, "its clear pixel, whole: two points wide")
    #expect(color(4, 2) == (0, 255, 0, 255), "the tile's middle row is solid")
    // The middle is 10.5; two points wide, on the art-pixel grid, it lands at 8.
    #expect(
        color(8, 0) == (0, 0, 255, 255) && color(9, 0) == (0, 0, 255, 255),
        "the centrepiece in the middle, on the pixel grid")
}

@MainActor
@Test func aFrameReservesItsEdgesAndTheWindowKeepsInsideThem() throws {
    let (path, cleanUp) = try ornamentFile(
        """
        colors
          k #000000
        animation top
          k
          k
          k
        animation left
          kkkk
        """)
    defer { cleanUp() }
    var style = OrnamentStyle(source: path)
    style.inset = 1
    let ornament = try #require(Ornament(style))
    let insets = ornament.frameInsets(pixel: 1)
    #expect(insets.top == 4 && insets.left == 5, "an edge's thickness, plus the inset")
    #expect(insets.bottom == 0 && insets.right == 0, "an edge with no part reserves nothing")
}

@MainActor
@Test func aDividerOrnamentsThicknessFollowsItsScale() throws {
    let (path, cleanUp) = try ornamentFile(rule.replacingOccurrences(of: "horizontal", with: "vertical"))
    defer { cleanUp() }
    let folder = (path as NSString).deletingLastPathComponent
    let theme = (folder as NSString).appendingPathComponent("t.css")
    try "divider { thickness: 1; }\nornament.divider { source: \"o.sprite\"; scale: 3; }\n"
        .write(toFile: theme, atomically: true, encoding: .utf8)
    let resolved = ResolvedTheme(try Cascade.load(contentsOf: theme))
    let ornament = try #require(Ornament(resolved.ornaments[.divider]))
    let backing = NSScreen.main?.backingScaleFactor ?? 2
    // Running down, a rule's thickness is its parts' width: two pixels, at 3
    // points each.
    let thickness = ornament.thickness(.vertical, pixel: ornament.pixel(backing: backing))
    #expect(abs(thickness - 6) < 0.001, "\(thickness), at backing \(backing), scale \(ornament.style.scale)")
}

@MainActor
@Test func everyShippedThemesOrnamentsExistAndHaveTheirParts() throws {
    let themes = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("themes")
    let files = try FileManager.default.contentsOfDirectory(atPath: themes.path).filter { $0.hasSuffix(".css") }
    for file in files {
        // Both halves: a night may name sheets the day does not.
        for appearance in ThemeAppearance.allCases {
            let theme = ResolvedTheme(
                try Cascade.load(contentsOf: themes.appendingPathComponent(file).path, appearance: appearance))
            for (anchor, style) in theme.ornaments {
                let sheet = try SpriteSheet(contentsOf: style.source)
                // A frame needs its edges; a rule needs a tile for the direction
                // it will be drawn in, and both, since a theme can move its bar.
                let needed = anchor == .window ? ["top", "bottom", "left", "right"] : ["horizontal", "vertical"]
                for part in needed {
                    #expect(sheet.animations[part] != nil, "\(file): \(anchor) has '\(part)'")
                }
            }
        }
    }
}
