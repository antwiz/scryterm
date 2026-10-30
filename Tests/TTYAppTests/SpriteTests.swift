import AppKit
import Testing
import TTYTheme
@testable import TTYApp

private let blinker = try! SpriteSheet(parsing: """
    colors
      k #ff0000
    animation idle 4
      k.
      ..

      .k
      ..
    animation still
      kk
      kk
    """)

private func player(loop: Bool = false, rest: Double = 0) -> SpritePlayer {
    SpritePlayer(animation: blinker.animations["idle"]!,
                 act: .init(animation: "idle", loop: loop, rest: rest), start: 10)
}

@Test func aLoopCyclesAndAlwaysHasANextFrame() {
    let looping = player(loop: true)
    #expect(looping.frame(at: 10) == 0)
    #expect(looping.frame(at: 10.3) == 1)
    #expect(looping.frame(at: 10.5) == 0)
    #expect(looping.nextChange(after: 10.3) == 10.5)
}

@Test func aOneShotHoldsItsLastFrameAndThenAsksForNothing() {
    let once = player()
    #expect(once.frame(at: 10.1) == 0)
    #expect(once.frame(at: 99) == 1)
    #expect(once.nextChange(after: 10.1) == 10.25)
    #expect(once.nextChange(after: 99) == nil, "a sprite holding still runs no timer")
}

@Test func aRestingAnimationSleepsUntilItsNextPlay() {
    let blinking = player(rest: 5)   // plays for 0.5s, rests 5s
    #expect(blinking.frame(at: 11) == 0, "resting, it holds its first frame")
    #expect(blinking.nextChange(after: 11) == 15.5, "one wake-up, at the next play")
    #expect(blinking.frame(at: 15.8) == 1)
}

@Test func aSingleFrameNeverAsksForAFrame() {
    let still = SpritePlayer(animation: blinker.animations["still"]!,
                             act: .init(animation: "still", loop: true), start: 0)
    #expect(still.nextChange(after: 0) == nil)
}

@Test func aSheetIsParsedPaddedAndChecked() throws {
    #expect(blinker.width == 2 && blinker.height == 2)
    #expect(blinker.animations["idle"]?.frames[0] == [ThemeColor(hex: "#ff0000"), nil, nil, nil])
    #expect(blinker.animations["still"]?.fps == 6, "six a second unless given")
    #expect(throws: SpriteSheet.ParseError.self) {
        try SpriteSheet(parsing: "colors\n  k #000000\nanimation a\n  kx\n")
    }
    #expect(throws: SpriteSheet.ParseError.self) { try SpriteSheet(parsing: "animation a\n") }
}

@MainActor
@Test func aSpriteIsDrawnAtItsPositionInWholePixels() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let path = folder.appendingPathComponent("s.sprite").path
    try "colors\n  k #ff0000\nanimation still\n  kk\n  kk\n".write(toFile: path, atomically: true, encoding: .utf8)

    var style = SpriteStyle(source: path)
    style.position = .bottomRight
    style.scale = 4
    style.inset = 0
    style.acts[.idle] = .init(animation: "still")
    let view = SpriteView(frame: CGRect(x: 0, y: 0, width: 40, height: 20))
    view.style = style
    #expect(view.spriteFrame() == CGRect(x: 32, y: 12, width: 8, height: 8))

    let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: rep)
    let scale = CGFloat(rep.pixelsWide) / view.bounds.width
    func red(_ x: CGFloat, _ y: CGFloat) -> Bool {
        guard let c = rep.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB) else { return false }
        return c.redComponent > 0.9 && c.greenComponent < 0.2 && c.alphaComponent > 0.9
    }
    #expect(red(36, 16), "inside the sprite")
    #expect(!red(20, 16), "nothing elsewhere")

    // A mood with no animation hides it.
    view.mood = .working
    #expect(view.player == nil)
}

@MainActor
@Test func aThemeSpriteResolvesItsSourceBesideTheTheme() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let theme = folder.appendingPathComponent("t.css")
    try """
        sprite.window { source: "art/owl.sprite"; scale: 3; track: pace; animation: idle; rest: 4; }
        sprite.window:working { animation: run; loop: true; }
        sprite.window:failed { animation: none; }
        """.write(to: theme, atomically: true, encoding: .utf8)
    let resolved = ResolvedTheme(try Cascade.load(contentsOf: theme.path))
    let sprite = try #require(resolved.sprites[.window])
    #expect(sprite.source == folder.appendingPathComponent("art/owl.sprite").path)
    #expect(sprite.scale == 3 && sprite.track == .pace)
    #expect(sprite.acts[.idle] == .init(animation: "idle", loop: false, rest: 4))
    #expect(sprite.acts[.working] == .init(animation: "run", loop: true, rest: 4))
    #expect(sprite.acts[.failed]?.animation == nil, "none hides it")
    #expect(resolved.sprites[.pane] == nil)
}

@Test func theShippedSpritesParse() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("themes/sprites")
    let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
        .filter { $0.hasSuffix(".sprite") }.map { String($0.dropLast(7)) }
    #expect(names.count >= 8)
    for name in names {
        let sheet = try SpriteSheet(contentsOf: root.appendingPathComponent("\(name).sprite").path)
        for mood in SpriteMood.allCases {
            #expect(sheet.animations[mood.rawValue] != nil, "\(name) acts out \(mood)")
        }
    }
}

@MainActor
@Test func everyShippedThemesSpritesExistAndHaveTheirAnimations() throws {
    // A theme naming a sprite file that is missing, or an animation the
    // sheet lacks, draws nothing and says nothing; catch it here instead.
    let themes = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("themes")
    let files = try FileManager.default.contentsOfDirectory(atPath: themes.path).filter { $0.hasSuffix(".css") }
    for file in files {
        let theme = ResolvedTheme(try Cascade.load(contentsOf: themes.appendingPathComponent(file).path))
        for (anchor, sprite) in theme.sprites {
            let sheet = try SpriteSheet(contentsOf: sprite.source)
            for (mood, act) in sprite.acts {
                guard let name = act.animation else { continue }
                #expect(sheet.animations[name] != nil, "\(file): \(anchor) \(mood) plays '\(name)'")
            }
        }
    }
}
