import AppKit
import TTYTheme
import simd

/// The arithmetic of onboarding's background: a page of large pixels, lit
/// here and there in the accent, that a wave recolours from wherever the
/// user clicked.
///
/// A value, apart from the view that shows it, so what a wave does at a
/// given moment is a test rather than something to watch for.
struct PixelField {
    typealias RGB = SIMD3<Float>

    /// What the field settles to: a page, its accent, and how much of the
    /// accent shows.
    struct Page: Equatable {
        var colour: RGB
        var accent: RGB
        var strength: Float

        init(_ look: OnboardingLook, strength: Float = 1) {
            colour = RGB(look.page)
            accent = RGB(look.accent)
            // A pale page shows a tint sooner than a dark one shows light.
            self.strength = strength * (look.isDark ? 0.34 : 0.22)
        }
    }

    struct Wave {
        var origin: SIMD2<Float>
        var start: TimeInterval
        var from: Page
        var to: Page
    }

    /// Points per second the wave's front travels.
    static let speed: Float = 1500
    /// How far behind the front a pixel is still lit, in points.
    static let tail: Float = 170

    let columns: Int
    let rows: Int
    let cell: Float
    private(set) var page: Page
    private(set) var wave: Wave?
    /// Per pixel: how much of the accent it holds at rest, and how far ahead
    /// of or behind the front it turns, which is what makes the front ragged.
    private var light: [Float]
    private var lag: [Float]

    init(columns: Int, rows: Int, cell: Float, page: Page) {
        self.columns = columns
        self.rows = rows
        self.cell = cell
        self.page = page
        light = []
        lag = []
        light.reserveCapacity(columns * rows)
        lag.reserveCapacity(columns * rows)
        for y in 0..<rows {
            for x in 0..<columns {
                let u = Float(x) / Float(max(1, columns - 1))
                let v = Float(y) / Float(max(1, rows - 1))
                let broad = Self.noise(Float(x) / 19, Float(y) / 15)
                let fine = Self.noise(Float(x) / 7, Float(y) / 6)
                let mist: Float = broad * 0.65 + fine * 0.35
                // Rising toward the lower right, away from the words.
                let place = simd_smoothstep(0.35, 1.5, u * 0.95 + v * 0.7)
                let grain = Self.hash(x, y)
                // Four flat levels, the step between them broken up by the
                // grain: pixels, not a gradient.
                let depth: Float = max(0, mist - 0.2) * 1.25 * place
                let step: Float = (depth * 4 + grain * 0.9).rounded(.down)
                light.append(min(1, step / 4))
                lag.append((Self.hash(x &+ 977, y &+ 311) - 0.5) * 70)
            }
        }
    }

    /// Whether anything is still moving; at rest no frame is drawn.
    func isMoving(at time: TimeInterval) -> Bool {
        guard let wave else { return false }
        return Float(time - wave.start) * Self.speed < reach(from: wave.origin) + Self.tail * 3
    }

    /// Sends a wave from a point, turning the page to `next` as it passes. A
    /// wave still crossing is taken as arrived.
    mutating func send(from origin: SIMD2<Float>, to next: Page, at time: TimeInterval) {
        wave = Wave(origin: origin, start: time, from: page, to: next)
        page = next
    }

    /// Turns the page at once, for someone who asked for less motion.
    mutating func settle(to next: Page) {
        page = next
        wave = nil
    }

    private func reach(from origin: SIMD2<Float>) -> Float {
        let size = SIMD2(Float(columns), Float(rows)) * cell
        return [SIMD2(0, 0), SIMD2(size.x, 0), SIMD2(0, size.y), size].map { simd_distance($0, origin) }.max()! + 40
    }

    /// The colour of a pixel, its row counted from the top.
    func colour(x: Int, y: Int, at time: TimeInterval) -> RGB {
        let index = y * columns + x
        func resting(_ page: Page) -> RGB {
            simd_mix(page.colour, page.accent, RGB(repeating: light[index] * page.strength))
        }
        guard let wave else { return resting(page) }
        let point = (SIMD2(Float(x), Float(y)) + 0.5) * cell
        let behind = Float(time - wave.start) * Self.speed - simd_distance(point, wave.origin) - lag[index]
        guard behind > 0 else { return resting(wave.from) }
        let glow = exp(-behind / Self.tail) * 0.5 * (0.4 + 0.6 * light[index])
        return simd_mix(resting(wave.to), wave.to.accent, RGB(repeating: glow))
    }

    /// Every pixel, as rows of RGBA from the top.
    func pixels(at time: TimeInterval) -> [UInt8] {
        var bytes = [UInt8](repeating: 255, count: columns * rows * 4)
        bytes.withUnsafeMutableBufferPointer { bytes in
            for y in 0..<rows {
                for x in 0..<columns {
                    let colour = simd_clamp(colour(x: x, y: y, at: time), .zero, .one) * 255
                    let at = (y * columns + x) * 4
                    bytes[at] = UInt8(colour.x)
                    bytes[at + 1] = UInt8(colour.y)
                    bytes[at + 2] = UInt8(colour.z)
                }
            }
        }
        return bytes
    }

    private static func hash(_ x: Int, _ y: Int) -> Float {
        var h = UInt32(truncatingIfNeeded: x) &* 374_761_393 &+ UInt32(truncatingIfNeeded: y) &* 668_265_263
        h = (h ^ (h >> 13)) &* 1_274_126_177
        return Float((h ^ (h >> 16)) & 0xffff) / 65535
    }

    /// Smoothed value noise, 0 to 1.
    private static func noise(_ x: Float, _ y: Float) -> Float {
        let (x0, y0) = (Int(x.rounded(.down)), Int(y.rounded(.down)))
        let u = simd_smoothstep(0, 1, x - Float(x0))
        let v = simd_smoothstep(0, 1, y - Float(y0))
        let top = simd_mix(hash(x0, y0), hash(x0 + 1, y0), u)
        let bottom = simd_mix(hash(x0, y0 + 1), hash(x0 + 1, y0 + 1), u)
        return simd_mix(top, bottom, v)
    }
}

extension SIMD3<Float> {
    init(_ colour: ThemeColor) {
        self = SIMD3(Float(colour.red), Float(colour.green), Float(colour.blue)) / 255
    }
}

/// Shows a ``PixelField``, one bitmap pixel to a cell, enlarged by the layer
/// with nearest sampling. The display link runs only while a wave crosses.
@MainActor
final class PixelFieldView: NSView {
    static let cell: CGFloat = 8

    private var field: PixelField?
    private var page: PixelField.Page
    private var link: CADisplayLink?
    private var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init(look: OnboardingLook) {
        page = .init(look)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.magnificationFilter = .nearest
        layer?.contentsGravity = .resize
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    /// Sends a wave from a point in this view's coordinates, or turns the
    /// page at once under reduced motion.
    func send(to page: PixelField.Page, from point: CGPoint) {
        self.page = page
        guard var field else { return }
        if reducesMotion {
            field.settle(to: page)
        } else {
            // The field counts rows from the top; the view, from the bottom.
            field.send(
                from: SIMD2(Float(point.x), Float(bounds.height - point.y)), to: page, at: CACurrentMediaTime())
        }
        self.field = field
        show()
        link?.isPaused = field.wave == nil
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let columns = Int((newSize.width / Self.cell).rounded(.up))
        let rows = Int((newSize.height / Self.cell).rounded(.up))
        // Leaving, the window changes size every frame. The page is plain by
        // then, and stretching it cannot be seen.
        guard columns > 0, rows > 0, field == nil else { return }
        field = PixelField(columns: columns, rows: rows, cell: Float(Self.cell), page: page)
        show()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        link = nil
        guard window != nil else { return }
        let link = displayLink(target: self, selector: #selector(tick))
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick() {
        show()
        if field?.isMoving(at: CACurrentMediaTime()) != true { link?.isPaused = true }
    }

    private func show() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.contents = image()
        CATransaction.commit()
    }

    /// The field now, a pixel to a cell.
    func image() -> CGImage? {
        guard let field, let provider = CGDataProvider(data: Data(field.pixels(at: CACurrentMediaTime())) as CFData)
        else { return nil }
        return CGImage(
            width: field.columns, height: field.rows, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: field.columns * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider,
            decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
