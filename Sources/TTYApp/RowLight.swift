import AppKit

/// The light on a row whose file is being written, drawn by the changes
/// panel's tree: a fill out to how much of the file changed, a pixel wave
/// at its edge and sparks thrown off it.
@MainActor
enum RowLight {
    /// The row lit from the left, as far as the change reaches through the
    /// file: strongest at the left and fading toward the edge, which is a
    /// pixelated wave running down the row and shedding sparks. It is what
    /// makes the part of the tree being written visible from across the
    /// room; the name's own fill is what reads up close.
    ///
    /// Everything moving here is a function of the time, never stepped,
    /// so it costs nothing between frames and a capture draws one frame.
    /// It moves only while the file glows, which is while the glow timer
    /// already runs.
    static func fill(
        _ rect: CGRect, colour: NSColor, fill: CGFloat, sweep: CGFloat?, glow: CGFloat,
        seed: String, at date: Date, ink: NSColor
    ) {
        guard glow > 0, fill > 0, rect.width > 0, let context = NSGraphicsContext.current?.cgContext else { return }
        let strength = min(1, glow * 1.6)
        let wave = RowWave(rect: rect, fill: fill, time: date.timeIntervalSinceReferenceDate)
        let space = CGColorSpace(name: CGColorSpace.sRGB)

        // The body: solid colour at the left, thinning toward the wave.
        context.saveGState()
        let body = CGRect(x: rect.minX, y: rect.minY, width: wave.base - rect.minX, height: rect.height)
        context.clip(to: body)
        NSBezierPath(
            roundedRect: CGRect(x: body.minX, y: body.minY, width: body.width + 8, height: body.height),
            xRadius: 4, yRadius: 4
        ).addClip()
        let colours =
            [
                colour.withAlphaComponent(0.62 * strength), colour.withAlphaComponent(0.4 * strength),
                colour.withAlphaComponent(RowWave.tail * strength),
            ].map(\.cgColor) as CFArray
        if let gradient = CGGradient(colorsSpace: space, colors: colours, locations: [0, 0.45, 1]) {
            context.drawLinearGradient(
                gradient, start: CGPoint(x: rect.minX, y: 0), end: CGPoint(x: wave.base, y: 0),
                options: [.drawsAfterEndLocation])
        }
        if let sweep {
            // A sheen crossing the fill once per edit: the same lines
            // rewritten move no edge, and still happened.
            let centre = rect.minX + (wave.base - rect.minX + 60) * sweep - 30
            let shine = colour.withAlphaComponent(0.35 * (1 - sweep * sweep))
            if let gradient = CGGradient(
                colorsSpace: space,
                colors: [
                    shine.withAlphaComponent(0).cgColor, shine.cgColor,
                    shine.withAlphaComponent(0).cgColor,
                ] as CFArray,
                locations: [0, 0.5, 1])
            {
                context.drawLinearGradient(
                    gradient, start: CGPoint(x: centre - 30, y: 0),
                    end: CGPoint(x: centre + 30, y: 0), options: [])
            }
        }
        context.restoreGState()

        // The edge: a column of blocks per art row, as long as the wave is
        // there, its crest lifted toward the text like foam, and a stray
        // block past it now and then where the edge is breaking up.
        let px = RowWave.pixel
        let foam = colour.blended(withFraction: 0.3, of: ink) ?? colour
        let frame = UInt64(max(0, (wave.time * 8).rounded(.down)))
        for row in 0..<wave.rows {
            let y = rect.minY + CGFloat(row) * px
            let blocks = wave.blocks(row: row, at: wave.time)
            for column in 0..<blocks {
                let crest = column == blocks - 1
                (crest ? foam : colour).withAlphaComponent((crest ? 0.7 : RowWave.tail) * strength).setFill()
                CGRect(x: wave.base + CGFloat(column) * px, y: y, width: px, height: px).fill()
            }
            var spray = Spark.Random(Spark.hash(seed) ^ UInt64(row) &* 0x9E37_79B9 ^ frame &* 0xC2B2_AE3D)
            if spray.unit() < 0.3 {
                foam.withAlphaComponent(0.5 * strength).setFill()
                CGRect(x: wave.base + CGFloat(blocks + 1) * px, y: y, width: px, height: px).fill()
            }
        }

        // Sparks thrown off the edge, drifting right and fading.
        for spark in Spark.live(seed: seed, wave: wave) {
            foam.withAlphaComponent(spark.alpha * strength).setFill()
            CGRect(x: spark.origin.x, y: spark.origin.y, width: spark.size, height: spark.size).fill()
        }
    }

    /// While a file is being worked on, its name fills from the left with
    /// its colour, strongest at the left and fading into the plain text
    /// toward the edge the change has reached, so the fill has no seam.
    /// Each edit grows it from where it was, with a sheen running across,
    /// and it fades with the file's glow: a coloured name is a file being
    /// written now. At rest the name is plain.
    ///
    /// In the tree, `span` is the row's light, so the name is coloured
    /// exactly where its row is lit; in the list the fill is the name's
    /// own. The extent is the square root of the coverage, as tile area is
    /// of the lines: linear, a three-line fix in a long file fills nothing.
    ///
    /// `glyphs` draws the name, in any colour: only its coverage is kept.
    static func name(
        at origin: CGPoint, width: CGFloat, font: NSFont, colour: NSColor, fill: CGFloat, sweep: CGFloat?,
        glow: CGFloat, ink: NSColor, span: ClosedRange<CGFloat>? = nil, glyphs: () -> Void
    ) {
        guard glow > 0, fill > 0, width > 0, let context = NSGraphicsContext.current?.cgContext else { return }
        let height = ceil(font.ascender - font.descender + font.leading) + 2
        let lit = span ?? origin.x...(origin.x + max(2, (width * fill.squareRoot()).rounded()))
        let band = CGRect(x: origin.x, y: origin.y, width: min(width, lit.upperBound - origin.x), height: height)
        guard band.width > 0 else { return }
        // Full strength for the first few seconds, then fading out with
        // the glow, so a file edited every few seconds stays filled.
        let strength = min(1, glow * 1.6)
        // Lifted toward the text so a dark red or green name still reads.
        let base = (colour.blended(withFraction: 0.12, of: ink) ?? colour).withAlphaComponent(strength)
        let middle = (colour.blended(withFraction: 0.45, of: ink) ?? colour).withAlphaComponent(strength)
        let plain = ink.withAlphaComponent(0)

        context.saveGState()
        context.clip(to: band)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        glyphs()
        // Only the glyphs just drawn take the colour.
        context.setBlendMode(.sourceIn)
        let colours = [base.cgColor, middle.cgColor, plain.cgColor] as CFArray
        if let gradient = CGGradient(
            colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colours,
            locations: [0, 0.6, 1])
        {
            context.drawLinearGradient(
                gradient, start: CGPoint(x: lit.lowerBound, y: 0),
                end: CGPoint(x: lit.upperBound, y: 0),
                options: [.drawsBeforeStartLocation])
        }
        if let sweep {
            // A sheen crossing the fill once per edit: the same lines
            // rewritten move no edge, and still happened.
            context.setBlendMode(.sourceAtop)
            let centre = band.minX + (band.width + 40) * sweep - 20
            let shine = ink.withAlphaComponent(0.9 * (1 - sweep * sweep))
            let clear = ink.withAlphaComponent(0)
            if let gradient = CGGradient(
                colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                colors: [clear.cgColor, shine.cgColor, clear.cgColor] as CFArray,
                locations: [0, 0.5, 1])
            {
                context.drawLinearGradient(
                    gradient, start: CGPoint(x: centre - 18, y: 0),
                    end: CGPoint(x: centre + 18, y: 0), options: [])
            }
        }
        context.endTransparencyLayer()
        context.restoreGState()
    }
}

/// The leading edge of a lit row: a wave of art pixels running down it.
/// Each art row of blocks reaches out from `base` by as many blocks as
/// the wave is high there, so the edge is a stair-stepped curve rather
/// than a line, and it moves down the row as time passes.
struct RowWave {
    /// One art pixel, in points: two device pixels on a Retina display.
    static let pixel: CGFloat = 2
    /// How far the wave reaches past its base at its crest, in blocks.
    static let reach = 5
    /// The body's alpha where it meets the wave, which the blocks carry on.
    static let tail: CGFloat = 0.24

    let rect: CGRect
    let time: TimeInterval
    /// Where the solid body ends and the blocks begin: the change's extent
    /// less the wave, so the crests land on the extent itself.
    let base: CGFloat
    let rows: Int

    init(rect: CGRect, fill: CGFloat, time: TimeInterval) {
        self.rect = rect
        self.time = time
        let extent = max(CGFloat(Self.reach + 3) * Self.pixel, rect.width * fill.squareRoot())
        base = (rect.minX + extent - CGFloat(Self.reach) * Self.pixel).rounded()
        rows = max(1, Int(rect.height / Self.pixel))
    }

    /// The wave's height at an art row: two sines at different speeds, so
    /// it does not visibly repeat, rounded to whole blocks.
    func blocks(row: Int, at time: TimeInterval) -> Int {
        let y = Double(row)
        let swell = sin(y * 0.85 - time * 5.2) * 0.65 + sin(y * 0.37 + time * 2.3) * 0.35
        return max(1, Int(((swell + 1) / 2 * Double(Self.reach)).rounded()) + 1)
    }
}

/// A spark thrown off a lit row's edge. Each is a function of its seed
/// and age, born on a fixed schedule, so nothing is stored or stepped: the
/// sparks alive at a moment are the ones born in the lifetime before it.
struct Spark {
    var origin: CGPoint
    var size: CGFloat
    var alpha: CGFloat

    static let lifetime: TimeInterval = 0.9
    static let interval: TimeInterval = 0.07

    static func live(seed: String, wave: RowWave) -> [Spark] {
        let key = hash(seed)
        let now = wave.time
        let newest = Int64((now / interval).rounded(.down))
        let span = Int64((lifetime / interval).rounded(.up))
        var sparks: [Spark] = []
        for born in (newest - span)...newest {
            let age = now - Double(born) * interval
            guard age >= 0, age < lifetime else { continue }
            var random = Random(key ^ UInt64(bitPattern: born) &* 0xBF58_476D_1CE4_E5B9)
            let row = Int(random.unit() * Double(wave.rows))
            let birth = Double(born) * interval
            let start = CGPoint(
                x: wave.base + CGFloat(wave.blocks(row: row, at: birth)) * RowWave.pixel,
                y: wave.rect.minY + CGFloat(row) * RowWave.pixel)
            let speed = 12 + random.unit() * 16
            let rise = (random.unit() - 0.65) * 14
            let t = CGFloat(age)
            let size: CGFloat = random.unit() < 0.7 ? RowWave.pixel : RowWave.pixel / 2
            // Snapped to whole points, so a spark moves as pixel art does.
            let x = (start.x + CGFloat(speed) * t).rounded()
            let y = (start.y + CGFloat(rise) * t).rounded()
            guard y >= wave.rect.minY - 3, y + size <= wave.rect.maxY + 3 else { continue }
            let fade = 1 - age / lifetime
            sparks.append(Spark(origin: CGPoint(x: x, y: y), size: size, alpha: CGFloat(fade * fade)))
        }
        return sparks
    }

    /// FNV-1a: stable across launches, unlike `Hasher`, so a capture of
    /// the same moment throws the same sparks.
    static func hash(_ string: String) -> UInt64 {
        var h: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in string.utf8 { h = (h ^ UInt64(byte)) &* 0x100_0000_01B3 }
        return h
    }

    struct Random {
        var state: UInt64
        init(_ seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    }
}
