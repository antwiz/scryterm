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

private let thrower = try! SpriteSheet(parsing: """
    colors
      k #ff0000
      y #ffff00
      o #ff8000
    particles spark
      color y o
      count 3
      life 1
      speed 10
      direction 0
      spread 0
      size 3 1
      shape plus
    animation idle 2
      emit spark 1 0
      k.
      ..

      .k
      ..
    """)

@Test func particlesAreParsedAndAttachedToTheirFrame() throws {
    let emitter = try #require(thrower.emitters["spark"])
    #expect(emitter.colors == [ThemeColor(hex: "#ffff00")!, ThemeColor(hex: "#ff8000")!])
    #expect(emitter.count == 3 && emitter.shape == .plus && emitter.startSize == 3 && emitter.endSize == 1)
    let idle = try #require(thrower.animations["idle"])
    #expect(idle.emits(at: 0) == [.init(emitter: "spark", x: 1, y: 0)])
    #expect(idle.emits(at: 1).isEmpty, "an emit belongs to the frame after it, not every frame")

    #expect(throws: SpriteSheet.ParseError.self, "an emit naming nothing") {
        try SpriteSheet(parsing: "colors\n  k #000000\nanimation a\n  emit fire 0 0\n  k\n")
    }
    #expect(throws: SpriteSheet.ParseError.self, "a particle colour not in the palette") {
        try SpriteSheet(parsing: "colors\n  k #000000\nparticles p\n  color z\nanimation a\n  k\n")
    }
    #expect(throws: SpriteSheet.ParseError.self, "an unknown particle property") {
        try SpriteSheet(parsing: "colors\n  k #000000\nparticles p\n  color k\n  sparkle 3\nanimation a\n  k\n")
    }
}

@Test func aBurstFliesOnItsOwnClockAndDies() throws {
    var particles = SpriteParticles()
    particles.emit(try #require(thrower.emitters["spark"]), x: 1, y: 0, at: 10)
    let born = particles.particles(at: 10)
    #expect(born.count == 3)
    #expect(born.allSatisfy { $0.particle.x == 1 && $0.particle.size == 3 })
    #expect(born[0].particle.pixels.count == 5, "a plus three across")

    let later = particles.particles(at: 10.5)
    #expect(later.allSatisfy { $0.particle.x == 6 }, "ten pixels a second, to the right")
    #expect(later.allSatisfy { $0.particle.color == ThemeColor(hex: "#ff8000") }, "colour follows its life")
    #expect(particles.particles(at: 10.5).map(\.particle) == later.map(\.particle),
            "asking twice gives the same particles")

    var mirrored = SpriteParticles()
    mirrored.emit(try #require(thrower.emitters["spark"]), x: 1, y: 0, at: 0, mirrored: true)
    #expect(mirrored.particles(at: 0.5).allSatisfy { $0.particle.x == -4 }, "facing back, thrown back")

    particles.prune(at: 11)
    #expect(particles.isEmpty, "nothing outlives its life")
}

@MainActor
private func spriteFile(_ text: String) throws -> (String, () -> Void) {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let path = folder.appendingPathComponent("s.sprite").path
    try text.write(toFile: path, atomically: true, encoding: .utf8)
    return (path, { try? FileManager.default.removeItem(at: folder) })
}

@MainActor
@Test func aSpriteScalesInWholeDevicePixelsAndShrinksToFit() throws {
    let (path, cleanUp) = try spriteFile("colors\n  k #ff0000\nanimation still\n  kkkk\n  kkkk\n")
    defer { cleanUp() }
    var style = SpriteStyle(source: path)
    style.inset = 0
    style.acts[.idle] = .init(animation: "still")
    let view = SpriteView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
    view.style = style
    let device = NSScreen.main?.backingScaleFactor ?? 2

    style.scale = 1.3
    view.style = style
    #expect((view.pixelSize * device).rounded() == view.pixelSize * device, "never a fraction of a device pixel")
    #expect(view.pixelSize == (1.3 * device).rounded() / device)

    style.scale = 0.1
    view.style = style
    #expect(view.pixelSize == 1 / device, "never smaller than one device pixel")

    // Eight points tall at scale 4, in a view four points tall: it shrinks.
    style.scale = 4
    view.style = style
    view.frame = CGRect(x: 0, y: 0, width: 100, height: 4)
    #expect(view.pixelSize == 2, "the largest whole-device-pixel size that fits")
    #expect(view.spriteFrame()?.height == 4)
}

@MainActor
@Test func aSpriteThrowsAFramesBurstEachTimeItIsShown() throws {
    let (path, cleanUp) = try spriteFile("""
        colors
          k #ff0000
        particles p
          color k
          count 2
          life 0.5
        animation still
          emit p 0 0
          k
        """)
    defer { cleanUp() }
    var now = 100.0
    let view = SpriteView(frame: CGRect(x: 0, y: 0, width: 40, height: 40))
    view.clock = { now }
    var style = SpriteStyle(source: path)
    style.acts[.idle] = .init(animation: "still")
    view.style = style
    #expect(view.particles.bursts.count == 1, "its first frame threw a burst")

    now = 101
    view.mood = .working
    view.mood = .idle
    #expect(view.particles.bursts.count == 1, "the dead burst went, the new one came")

    style.particles = false
    view.style = style
    now = 102
    view.mood = .done
    view.mood = .idle
    #expect(view.particles.isEmpty, "a theme can turn them off")
}

@Test func spriteScaleMultipliesEverySprite() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let theme = folder.appendingPathComponent("t.css")
    try """
        terminal { sprite-scale: 2; }
        sprite.window { source: "a.sprite"; scale: 1.5; }
        sprite.tab { source: "b.sprite"; scale: 0.5; particles: false; }
        """.write(to: theme, atomically: true, encoding: .utf8)
    let resolved = ResolvedTheme(try Cascade.load(contentsOf: theme.path))
    #expect(resolved.sprites[.window]?.scale == 3)
    #expect(resolved.sprites[.tab]?.scale == 1)
    #expect(resolved.sprites[.tab]?.particles == false)

    var overrides = ThemeOverrides()
    overrides.spriteScale = 3
    let loaded = try ThemeLoading.load(path: theme.path, overrides: overrides)
    #expect(loaded.theme.sprites[.window]?.scale == 4.5, "the setting wins over the theme's")
}
