import AppKit
import TTYTheme
import Testing

@testable import TTYApp

private let blinker = try! SpriteSheet(
    parsing: """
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
    SpritePlayer(
        animation: blinker.animations["idle"]!,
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
    let blinking = player(rest: 5)  // plays for 0.5s, rests 5s
    #expect(blinking.frame(at: 11) == 0, "resting, it holds its first frame")
    #expect(blinking.nextChange(after: 11) == 15.5, "one wake-up, at the next play")
    #expect(blinking.frame(at: 15.8) == 1)
}

@Test func aSingleFrameNeverAsksForAFrame() {
    let still = SpritePlayer(
        animation: blinker.animations["still"]!,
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
        // Both halves: a night may name sheets the day does not.
        for appearance in ThemeAppearance.allCases {
            let theme = ResolvedTheme(
                try Cascade.load(contentsOf: themes.appendingPathComponent(file).path, appearance: appearance))
            for (anchor, sprite) in theme.sprites {
                let sheet = try SpriteSheet(contentsOf: sprite.source)
                for (mood, act) in sprite.acts {
                    guard let name = act.animation else { continue }
                    #expect(sheet.animations[name] != nil, "\(file): \(anchor) \(mood) plays '\(name)'")
                }
            }
        }
    }
}

private let thrower = try! SpriteSheet(
    parsing: """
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
    #expect(
        particles.particles(at: 10.5).map(\.particle) == later.map(\.particle),
        "asking twice gives the same particles")

    var mirrored = SpriteParticles()
    mirrored.emit(try #require(thrower.emitters["spark"]), x: 1, y: 0, at: 0, mirrored: true)
    #expect(mirrored.particles(at: 0.5).allSatisfy { $0.particle.x == -4 }, "facing back, thrown back")

    particles.prune(at: 11)
    #expect(particles.isEmpty, "nothing outlives its life")
}

private func particle(_ properties: String) throws -> SpriteSheet.Emitter {
    let sheet = try SpriteSheet(
        parsing: "colors\n  k #ffffff\nparticles p\n  color k\n  count 1\n\(properties)animation a\n  k\n")
    return try #require(sheet.emitters["p"])
}

@Test func particleShapesAreDrawnAsAPixelArtistWould() throws {
    func pixels(_ shape: String, size: Int) throws -> Set<[Int]> {
        var particles = SpriteParticles()
        particles.emit(try particle("  speed 0\n  size \(size)\n  shape \(shape)\n"), x: 0, y: 0, at: 0)
        let one = try #require(particles.particles(at: 0).first).particle
        return Set(one.pixels.map { [$0.x, $0.y] })
    }
    let heart = try pixels("heart", size: 7)
    #expect(heart.allSatisfy { heart.contains([-$0[0], $0[1]]) }, "a heart is symmetric")
    #expect(!heart.contains([0, -3]) && heart.contains([-2, -2]), "two lobes with a notch between")
    #expect(heart.contains([0, 3]), "and a point at the bottom")
    #expect(
        try pixels("heart", size: 3) == [[-1, -1], [1, -1], [-1, 0], [0, 0], [1, 0], [0, 1]],
        "a small heart is a template, not a sampled curve")
    let ring = try pixels("ring", size: 7)
    #expect(!ring.contains([0, 0]) && ring.contains([3, 0]), "a ring is hollow")
    let star = try pixels("star", size: 5)
    #expect(
        star.contains([1, 1]) && star.contains([0, -2]) && !star.contains([2, 2]),
        "a twinkle: a plus with only the centre's diagonals")
    let dot = try pixels("dot", size: 5)
    #expect(!dot.contains([2, 2]) && dot.contains([2, 0]), "a dot is round, where a square has corners")
}

@Test func aSwayingParticleDriftsSideToSide() throws {
    func xs(_ properties: String) throws -> Set<Int> {
        var particles = SpriteParticles()
        particles.emit(try particle("  speed 0\n  life 2\n" + properties), x: 0, y: 0, at: 0)
        return Set(stride(from: 0.0, to: 2, by: 0.1).compactMap { particles.particles(at: $0).first?.particle.x })
    }
    #expect(try xs("") == [0], "without sway, a still particle stays put")
    let swaying = try xs("  sway 4\n")
    #expect(swaying.count > 3 && swaying.allSatisfy { abs($0) <= 4 }, "with it, it wanders within its sway")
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
    let (path, cleanUp) = try spriteFile(
        """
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

@Test func everyShippedSpriteHasSomethingToSayInEveryMood() throws {
    // A line naming a fact that does not exist -- `{dri}` -- would be said
    // with the braces in; and a mood with nothing to say leaves a click
    // doing nothing. Every fact known is the best case, so test that.
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("themes/sprites")
    let everything = Dictionary(uniqueKeysWithValues: SpriteSpeech.Fact.allCases.map { ($0, "x") })
    for file in try FileManager.default.contentsOfDirectory(atPath: root.path) where file.hasSuffix(".sprite") {
        let sheet = try SpriteSheet(contentsOf: root.appendingPathComponent(file).path)
        #expect(!sheet.says.isEmpty, "\(file) says something")
        for line in sheet.says.values.joined() {
            let braced = line.split(separator: "{", omittingEmptySubsequences: false).dropFirst()
                .compactMap { $0.split(separator: "}").first }
            #expect(braced.count == SpriteSpeech.names(line).count, "\(file): '\(line)' names an unknown fact")
        }
        for mood in SpriteMood.allCases {
            #expect(SpriteSpeech.line(from: sheet.says, mood: mood, facts: everything) != nil, "\(file): \(mood)")
        }
    }
}

@MainActor
@Test func onlyAVisibleSpriteTakesAClickAndItSpeaks() throws {
    let (path, cleanUp) = try spriteFile(
        """
        colors
          k #ff0000
        says idle
          Quiet in {dir}.
        animation still
          kk
          kk
        """)
    defer { cleanUp() }
    var style = SpriteStyle(source: path)
    style.position = .topLeft
    style.scale = 4
    style.inset = 0
    style.acts[.idle] = .init(animation: "still")
    let parent = NSView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
    let view = SpriteView(frame: parent.bounds)
    parent.addSubview(view)
    view.style = style
    view.facts = { [.dir: "~/src"] }

    #expect(parent.hitTest(CGPoint(x: 4, y: 96)) === view, "on the sprite")
    #expect(parent.hitTest(CGPoint(x: 50, y: 50)) !== view, "the rest of its region lets clicks through")
    #expect(view.speak() == "Quiet in ~/src.")

    view.mood = .working  // no animation for it: nothing drawn, nothing to click
    #expect(parent.hitTest(CGPoint(x: 4, y: 96)) !== view)
    #expect(view.speak() == nil)
}

@MainActor
@Test func aCloudSitsAboveItsSpriteWhenItCanAndStaysInside() {
    let text = NSAttributedString(string: "Hello there", attributes: [.font: NSFont.systemFont(ofSize: 12)])
    let room = CGRect(x: 0, y: 0, width: 400, height: 300)
    let low = SpeechBubbleView.layout(
        text: text, style: BubbleStyle(),
        sprite: CGRect(x: 380, y: 260, width: 20, height: 20), room: room)
    #expect(low.frame.maxY <= 264, "above a sprite at the bottom")
    #expect(room.contains(low.frame.insetBy(dx: 3, dy: 3)), "kept inside, though the sprite is in a corner")

    let high = SpeechBubbleView.layout(
        text: text, style: BubbleStyle(),
        sprite: CGRect(x: 10, y: 2, width: 20, height: 20), room: room)
    #expect(high.frame.minY >= 20, "below a sprite with no room above it")
    #expect(high.puffs.count == 3)
}

@MainActor
@Test func aPixelCloudIsFlatColourAndItsWordsAreSharp() throws {
    let bubble = SpeechBubbleView()
    var style = BubbleStyle()
    style.background = ThemeColor(hex: "#ffffff")!
    style.borderColor = ThemeColor(hex: "#ff0000")!
    style.color = ThemeColor(hex: "#0000ff")!
    style.pixel = 2
    bubble.style = style
    bubble.show(
        "Hi", from: CGRect(x: 100, y: 150, width: 20, height: 20),
        within: CGRect(x: 0, y: 0, width: 300, height: 200))
    #expect(bubble.text == "Hi" && !bubble.isHidden)
    let rep = try #require(bubble.bitmapImageRepForCachingDisplay(in: bubble.bounds))
    bubble.cacheDisplay(in: bubble.bounds, to: rep)
    var red = 0
    var white = 0
    var blended = 0
    for y in 0..<rep.pixelsHigh {
        for x in 0..<rep.pixelsWide {
            guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.99 else { continue }
            if c.redComponent > 0.9 && c.greenComponent < 0.2 && c.blueComponent < 0.2 {
                red += 1
            } else if c.redComponent > 0.95 && c.greenComponent > 0.95 && c.blueComponent > 0.95 {
                white += 1
            } else {
                blended += 1
            }
        }
    }
    #expect(red > 50 && white > 500, "an edge and a fill")
    #expect(blended > 0, "the words are antialiased over it")
    bubble.dismiss()
}

@MainActor
@Test func aWalkerRunsToItsHomeThenPacesThereOnlyWhileThereIsWork() throws {
    let (path, cleanUp) = try spriteFile(
        """
        colors
          k #ff0000
        animation sit
          kk
        animation run 10
          kk

          kk
        """)
    defer { cleanUp() }
    var now = 0.0
    let view = SpriteView(frame: CGRect(x: 0, y: 0, width: 100, height: 20))
    view.clock = { now }
    var style = SpriteStyle(source: path)
    style.scale = 1
    style.inset = 0
    style.track = .pace
    style.speed = 10
    style.acts[.idle] = .init(animation: "sit")
    style.acts[.working] = .init(animation: "run", loop: true)
    view.style = style
    view.step()
    #expect(view.spriteFrame()?.minX == 98, "it starts where its position puts it")

    // Its home moves to the left half: it runs there, in its working
    // animation, three times its pace.
    view.home = 0...50
    #expect(view.travelling)
    now = 0.5
    view.step()
    #expect(view.spriteFrame()?.minX == 83)
    now = 3
    view.step()
    #expect(view.spriteFrame()?.minX == 48, "its spot in its home: the right end, as bottom-right says")
    #expect(!view.travelling, "arrived, it acts its mood")
    now = 10
    view.step()
    #expect(view.spriteFrame()?.minX == 48, "idle, it stays put")

    // Work: it paces, at its own speed, without leaving home.
    view.mood = .working
    now = 10.5
    view.step()
    now = 11.5
    view.step()
    #expect(view.spriteFrame()?.minX == 38, "on the way it was facing")
    now = 20
    view.step()
    #expect(view.spriteFrame()?.minX == 0, "it turns at its home's edge")
    now = 25
    view.step()
    #expect(view.spriteFrame()?.minX == 48, "and at the other")

    // Its home moves while it works: it runs over, then paces there.
    view.home = 60...100
    #expect(view.travelling)
    now = 30
    view.step()
    #expect(view.spriteFrame()?.minX == 60)
    #expect(!view.travelling)
}
