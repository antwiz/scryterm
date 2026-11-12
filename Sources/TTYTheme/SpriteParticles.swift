import Foundation

/// The particles a sprite has thrown, and where each one is at a moment.
///
/// Pure and seeded, so the app and `ttysprite` agree on every particle and a
/// test can ask where one is. Nothing is stepped: a particle's position is a
/// function of its birth values and its age, so a frame drawn late is not a
/// frame drawn wrong, and a burst nobody draws costs nothing.
///
/// Positions are whole sprite pixels from the anchor a burst was thrown
/// with, so particles land on the same lattice as the sprite: pixel art
/// stays pixel art when it flies off.
public struct SpriteParticles: Sendable {
    public struct Burst: Sendable {
        public let emitter: SpriteSheet.Emitter
        /// Where it was thrown from, in sprite pixels from `anchor`.
        public let x: Double
        public let y: Double
        /// The caller's own reference point -- the sprite's origin when it
        /// threw this, say -- kept so a sprite that walks on leaves its
        /// particles behind.
        public let anchor: (x: Double, y: Double)
        public let born: Double
        /// A sprite facing back throws its particles back too.
        public let mirrored: Bool
        let seed: UInt64

        public var ends: Double { born + emitter.life.upperBound }
    }

    /// One particle, at one moment.
    public struct Particle: Sendable, Equatable {
        /// Whole sprite pixels from its burst's anchor.
        public let x: Int
        public let y: Int
        public let size: Int
        public let color: ThemeColor
        public let shape: SpriteSheet.Emitter.Shape
        public let behind: Bool

        /// The pixels it covers, relative to its burst's anchor.
        public var pixels: [(x: Int, y: Int)] {
            let reach = (size - 1) / 2
            var out: [(x: Int, y: Int)] = []
            for dy in -reach...(size - 1 - reach) {
                for dx in -reach...(size - 1 - reach) {
                    if Self.covers(shape, dx: dx, dy: dy, size: size, reach: reach) { out.append((x + dx, y + dy)) }
                }
            }
            return out
        }

        /// Whether a shape `size` pixels across covers the pixel (dx, dy)
        /// from its centre. Small shapes are drawn as a pixel artist would,
        /// not sampled from a curve: a three-pixel heart is a template.
        static func covers(_ shape: SpriteSheet.Emitter.Shape, dx: Int, dy: Int, size: Int, reach: Int) -> Bool {
            let d2 = Double(dx * dx + dy * dy)
            let r = Double(size) / 2
            switch shape {
            case .square: return true
            case .plus: return dx == 0 || dy == 0
            case .diamond: return abs(dx) + abs(dy) <= reach
            case .star:
                return dx == 0 || dy == 0 || (size >= 5 && abs(dx) == 1 && abs(dy) == 1)
            case .dot:
                return size <= 2 || d2 <= r * r - 0.25
            case .ring:
                guard size >= 3 else { return true }
                return d2 <= r * r - 0.25 && d2 > (r - 1.2) * (r - 1.2)
            case .heart:
                switch size {
                case ..<3: return true
                case 3:
                    // #.#
                    // ###
                    // .#.
                    return dy == 0 || (dy == -1 && dx != 0) || (dy == 1 && dx == 0)
                case 4:
                    // .#.#   two lobes, a body, a point
                    // ####
                    // .##.
                    let rows = [".#.#", "####", ".##.", "...."]
                    let row = rows[min(3, dy + reach)]
                    let index = row.index(row.startIndex, offsetBy: min(3, dx + reach))
                    return row[index] == "#"
                default:
                    // The classic implicit heart, y up.
                    let u = Double(dx) / r * 1.25
                    let v = -Double(dy) / r * 1.25 + 0.25
                    let a = u * u + v * v - 1
                    return a * a * a - u * u * v * v * v <= 0
                }
            }
        }
    }

    public private(set) var bursts: [Burst] = []
    private var thrown: UInt64 = 0

    public init() {}

    public var isEmpty: Bool { bursts.isEmpty }

    public mutating func emit(
        _ emitter: SpriteSheet.Emitter, x: Double, y: Double,
        anchor: (x: Double, y: Double) = (0, 0), at time: Double, mirrored: Bool = false
    ) {
        thrown &+= 1
        bursts.append(
            Burst(
                emitter: emitter, x: x, y: y, anchor: anchor, born: time,
                mirrored: mirrored, seed: thrown &* 0x9E37_79B9_7F4A_7C15))
    }

    /// Drops every burst whose last particle has died by `time`.
    public mutating func prune(at time: Double) {
        bursts.removeAll { $0.ends <= time }
    }

    public mutating func removeAll() { bursts.removeAll() }

    /// Every particle alive at `time`, burst by burst, with its burst.
    public func particles(at time: Double) -> [(burst: Burst, particle: Particle)] {
        var out: [(burst: Burst, particle: Particle)] = []
        for burst in bursts {
            let age = time - burst.born
            guard age >= 0, age < burst.emitter.life.upperBound else { continue }
            for particle in Self.particles(of: burst, age: age) {
                out.append((burst, particle))
            }
        }
        return out
    }

    static func particles(of burst: Burst, age: Double) -> [Particle] {
        let e = burst.emitter
        var out: [Particle] = []
        for index in 0..<e.count {
            // Every particle's draws come from its own stream, so one burst
            // looks the same whenever it is asked about.
            var random = SplitMix(seed: burst.seed &+ UInt64(index) &* 0xBF58_476D_1CE4_E5B9)
            let life = random.pick(e.life)
            let speed = random.pick(e.speed)
            let angle = (e.direction + random.pick(-e.spread...e.spread)) * .pi / 180
            let jx = random.pick(-e.jitter...e.jitter)
            let jy = random.pick(-e.jitter...e.jitter)
            guard age < life else { continue }

            let progress = age / life
            var vx = cos(angle) * speed
            if burst.mirrored { vx = -vx }
            let vy = sin(angle) * speed
            // A sway is a slow wobble with its own phase, so a burst of
            // smoke curls apart instead of marching in step.
            let phase = random.pick(0...(2 * .pi))
            let drift = e.sway == 0 ? 0 : e.sway * sin(age * 2 * .pi * 1.2 + phase)
            let x = burst.x + jx + vx * age + drift
            let y = burst.y + jy + vy * age + 0.5 * e.gravity * age * age
            let size = Int((e.startSize + (e.endSize - e.startSize) * progress).rounded())
            guard size >= 1 else { continue }
            let step = min(Int(progress * Double(e.colors.count)), e.colors.count - 1)
            out.append(
                Particle(
                    x: Int(x.rounded()), y: Int(y.rounded()), size: size,
                    color: e.colors[step], shape: e.shape, behind: e.behind))
        }
        return out
    }
}

/// A small seeded generator; `SystemRandomNumberGenerator` cannot be seeded,
/// and a particle must land in the same place each time it is asked about.
private struct SplitMix {
    var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func pick(_ range: ClosedRange<Double>) -> Double {
        let unit = Double(next() >> 11) / Double(1 << 53)
        return range.lowerBound + (range.upperBound - range.lowerBound) * unit
    }
}
