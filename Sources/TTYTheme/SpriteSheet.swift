import Foundation

/// A small pixel-art sprite: named animations of equal-sized frames.
///
/// Written as text rather than shipped as images, so a theme stays a set of
/// plain files: diffable, editable in any editor, and readable here without
/// an image decoder. A `.sprite` file looks like this:
///
/// ```
/// # An owl.
/// colors
///   k #2b2119
///   o #c9922c
/// animation idle 2
///   ..kk..kk..
///   .koook ok.
///   ...
///                         <- a blank line ends a frame
///   ..kk..kk..
/// animation working 8
///   ...
/// ```
///
/// `colors` maps one character to one colour; `.` is clear and needs no
/// entry. Rows are indented for reading, so a row's leading spaces are not
/// pixels: write a clear pixel at the start of a row as `.`. `animation <name> [frames per second]` starts an
/// animation, and frames follow it, each ended by a blank line. Every frame
/// is the size of its animation's first, short rows and missing rows padded
/// clear.
///
/// A sheet can also throw particles -- sparks, embers, smoke -- which fly
/// out past its edges, where a frame cannot draw:
///
/// ```
/// particles ember
///   color o y k          <- palette keys, the colour over its life
///   count 3
///   life 0.5 0.9         <- seconds, a range
///   speed 6 12           <- sprite pixels a second, a range
///   direction 270        <- degrees: 0 is right, 90 is down
///   spread 30            <- degrees either side of it
///   gravity -10          <- pixels a second squared, down
///   size 2 1             <- pixels across, at birth and at death
///   shape plus           <- square, plus or diamond
///   jitter 1             <- pixels around the point it starts from
///   behind               <- drawn under the sprite, not over it
/// animation working 8
///   emit ember 7 3       <- the next frame throws a burst from (7, 3)
///   ..kk..
/// ```
///
/// Each `emit` is one burst, thrown when its frame is shown; a looping
/// animation throws it again every time round. Nothing emits on its own.
///
/// And it can talk. Clicked, a sprite says one of its lines for its mood,
/// with facts about the session filled in (see `SpriteSpeech`):
///
/// ```
/// says working
///   Still at {command}. Patience is a virtue.
///   {elapsed} in. I have napped through longer.
/// says any                <- for any mood without a line that fits
///   Hoard's in {dir}.
/// ```
public struct SpriteSheet: Sendable, Equatable {
    public struct Animation: Sendable, Equatable {
        /// The size of the animation's first frame, which every frame of it
        /// is padded or clipped to.
        public var width: Int
        public var height: Int
        public var frames: [[ThemeColor?]]
        public var fps: Double
        /// The bursts each frame throws when it is shown, one list per frame.
        public var emits: [[Emit]] = []
        /// Each frame as written: rows of palette keys, `.` for clear, every
        /// row the animation's width. An icon sheet's parts are drawn from
        /// these, so the app can give a key a colour of its own.
        public var rows: [[String]] = []

        public func emits(at frame: Int) -> [Emit] {
            frame < emits.count ? emits[frame] : []
        }
    }

    /// A kind of particle, and how a burst of them flies.
    public struct Emitter: Sendable, Equatable {
        public enum Shape: String, Sendable, CaseIterable {
            case square, plus, diamond
            /// A twinkle: a plus with the centre's diagonals lit, once big
            /// enough to have them.
            case star
            case heart
            /// A hollow circle, for a bubble or a ripple.
            case ring
            /// A filled circle, rounder than a diamond.
            case dot
        }

        public var colors: [ThemeColor]
        public var count = 4
        public var life: ClosedRange<Double> = 0.6...0.6
        public var speed: ClosedRange<Double> = 8...8
        public var direction: Double = 270
        public var spread: Double = 30
        public var gravity: Double = 0
        public var startSize: Double = 1
        public var endSize: Double = 1
        public var shape = Shape.square
        public var jitter: Double = 0
        public var behind = false
        /// How far, in sprite pixels, each particle drifts side to side as
        /// it flies: smoke curling, a heart floating, a bubble wobbling.
        public var sway: Double = 0

        public init(colors: [ThemeColor]) { self.colors = colors }
    }

    /// One burst a frame throws: which emitter, from which sprite pixel.
    public struct Emit: Sendable, Equatable {
        public var emitter: String
        public var x: Int
        public var y: Int
        public init(emitter: String, x: Int, y: Int) {
            self.emitter = emitter
            self.x = x
            self.y = y
        }
    }

    /// The first animation's size, which is what places a sprite: every
    /// animation of a sprite should be drawn the same size. An ornament's
    /// parts are not, which is why each animation keeps its own.
    public let width: Int
    public let height: Int
    public let animations: [String: Animation]
    public let emitters: [String: Emitter]
    /// The palette, by key, as the `colors` section wrote it.
    public let colors: [Character: ThemeColor]
    /// Lines by topic: a mood's name, or `any`.
    public let says: [String: [String]]

    /// What `says` may be followed by.
    public static let speechTopics: Set<String> = Set(SpriteMood.allCases.map(\.rawValue) + ["any"])

    /// A sheet's problem, by line.
    public struct ParseError: Error, Equatable, CustomStringConvertible {
        public let line: Int
        public let message: String
        public var description: String { "line \(line): \(message)" }
    }

    public init(contentsOf path: String) throws {
        try self.init(parsing: String(contentsOfFile: path, encoding: .utf8))
    }

    public init(parsing text: String) throws {
        enum Section { case none, colors, animation, particles, says }
        var section = Section.none
        var colors: [Character: ThemeColor] = [:]
        var order: [String] = []
        var raw: [String: (fps: Double, frames: [[String]], emits: [[Emit]])] = [:]
        var current: String?
        var rows: [String] = []
        var pending: [Emit] = []
        // Particle colours are palette keys, resolved once every colour is
        // known, so the sections can come in any order.
        var rawEmitters: [String: (keys: [Character], emitter: Emitter, line: Int)] = [:]
        var currentEmitter: String?
        var emitLines: [(emit: Emit, line: Int)] = []
        var says: [String: [String]] = [:]
        var topic = ""

        func endFrame() {
            guard let name = current, !rows.isEmpty else { return }
            raw[name]?.frames.append(rows)
            raw[name]?.emits.append(pending)
            rows = []
            pending = []
        }

        // A file with Windows line endings: `\r\n` is one character.
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" })
        for (index, line) in lines.enumerated() {
            let number = index + 1
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") { continue }
            let words = trimmed.split(separator: " ")

            if trimmed == "colors" {
                endFrame()
                section = .colors
                continue
            }
            if words.first == "animation" {
                endFrame()
                guard words.count >= 2 else {
                    throw ParseError(line: number, message: "an animation needs a name")
                }
                let name = String(words[1])
                let fps = words.count >= 3 ? Double(words[2]) : 6
                guard let fps, fps > 0, fps <= 60 else {
                    throw ParseError(line: number, message: "frames per second must be 0-60")
                }
                guard raw[name] == nil else {
                    throw ParseError(line: number, message: "animation '\(name)' is defined twice")
                }
                raw[name] = (fps, [], [])
                order.append(name)
                current = name
                section = .animation
                continue
            }
            if words.first == "particles" {
                endFrame()
                guard words.count == 2 else {
                    throw ParseError(line: number, message: "particles need a name")
                }
                let name = String(words[1])
                guard rawEmitters[name] == nil else {
                    throw ParseError(line: number, message: "particles '\(name)' are defined twice")
                }
                rawEmitters[name] = ([], Emitter(colors: []), number)
                currentEmitter = name
                section = .particles
                continue
            }
            if words.first == "says" {
                endFrame()
                guard words.count == 2, Self.speechTopics.contains(String(words[1])) else {
                    throw ParseError(
                        line: number,
                        message:
                            "expected `says <topic>`, one of \(Self.speechTopics.sorted().joined(separator: ", "))")
                }
                topic = String(words[1])
                section = .says
                continue
            }
            if section == .animation, words.first == "emit" {
                guard words.count == 4, let x = Int(words[2]), let y = Int(words[3]),
                    // Far past any sprite, and small enough to do sums with.
                    (-4096...4096).contains(x), (-4096...4096).contains(y)
                else {
                    throw ParseError(line: number, message: "expected `emit <particles> <x> <y>`")
                }
                let emit = Emit(emitter: String(words[1]), x: x, y: y)
                pending.append(emit)
                emitLines.append((emit, number))
                continue
            }

            switch section {
            case .none:
                if !trimmed.isEmpty {
                    throw ParseError(line: number, message: "expected `colors` or `animation`")
                }
            case .colors:
                if trimmed.isEmpty { continue }
                guard words.count == 2, words[0].count == 1,
                    let color = ThemeColor(hex: String(words[1]))
                else { throw ParseError(line: number, message: "expected `<character> #rrggbb`") }
                let key = words[0].first!
                guard key != "." else {
                    throw ParseError(line: number, message: "'.' is always clear")
                }
                colors[key] = color
            case .animation:
                if trimmed.isEmpty {
                    endFrame()
                    continue
                }
                rows.append(trimmed)
            case .particles:
                if trimmed.isEmpty { continue }
                guard let name = currentEmitter else { continue }
                try Self.parse(property: words, line: number, into: &rawEmitters[name]!)
            case .says:
                if trimmed.isEmpty { continue }
                says[topic, default: []].append(trimmed)
            }
        }
        endFrame()

        var emitters: [String: Emitter] = [:]
        for (name, entry) in rawEmitters {
            var emitter = entry.emitter
            emitter.colors = try entry.keys.map { key in
                guard let color = colors[key] else {
                    throw ParseError(line: entry.line, message: "particles '\(name)': '\(key)' has no colour")
                }
                return color
            }
            guard !emitter.colors.isEmpty else {
                throw ParseError(line: entry.line, message: "particles '\(name)' need a `color`")
            }
            emitters[name] = emitter
        }
        for (emit, line) in emitLines where emitters[emit.emitter] == nil {
            throw ParseError(line: line, message: "no particles named '\(emit.emitter)'")
        }

        guard let first = order.first, raw[first]?.frames.first != nil else {
            throw ParseError(line: 1, message: "a sprite needs at least one animation with a frame")
        }

        var animations: [String: Animation] = [:]
        for name in order {
            guard let (fps, frames, emits) = raw[name], let firstFrame = frames.first else {
                throw ParseError(line: 1, message: "animation '\(name)' has no frames")
            }
            let height = firstFrame.count
            let width = firstFrame.map(\.count).max() ?? 0
            guard width > 0, width <= 128, height <= 128 else {
                throw ParseError(line: 1, message: "'\(name)': frames must be 1-128 pixels on a side")
            }
            let written = frames.map { rows in
                (0..<height).map { row -> String in
                    let characters = row < rows.count ? Array(rows[row]) : []
                    return String(
                        (0..<width).map { column -> Character in
                            let character = column < characters.count ? characters[column] : "."
                            return character == " " ? "." : character
                        })
                }
            }
            animations[name] = Animation(
                width: width, height: height,
                frames: try frames.map { rows in
                    var pixels: [ThemeColor?] = []
                    pixels.reserveCapacity(width * height)
                    for row in 0..<height {
                        let characters = row < rows.count ? Array(rows[row]) : []
                        for column in 0..<width {
                            let character = column < characters.count ? characters[column] : "."
                            if character == "." || character == " " {
                                pixels.append(nil)
                            } else if let color = colors[character] {
                                pixels.append(color)
                            } else {
                                throw ParseError(line: 1, message: "'\(character)' in '\(name)' has no colour")
                            }
                        }
                    }
                    return pixels
                }, fps: fps, emits: emits, rows: written)
        }
        self.width = animations[first]!.width
        self.height = animations[first]!.height
        self.animations = animations
        self.emitters = emitters
        self.colors = colors
        self.says = says
    }

    private static func parse(
        property words: [Substring], line: Int,
        into entry: inout (keys: [Character], emitter: Emitter, line: Int)
    ) throws {
        let name = String(words[0])
        let values = words.dropFirst().map(String.init)
        let numbers = values.compactMap(Double.init)
        func fail(_ message: String) -> ParseError { ParseError(line: line, message: "\(name): \(message)") }
        func one(_ range: ClosedRange<Double>) throws -> Double {
            guard numbers.count == 1, values.count == 1, range.contains(numbers[0]) else {
                throw fail("expected a number in \(range.lowerBound)...\(range.upperBound)")
            }
            return numbers[0]
        }
        // One number or two: a fixed value, or a range picked from per particle.
        func pair(_ range: ClosedRange<Double>) throws -> (Double, Double) {
            guard (1...2).contains(numbers.count), numbers.count == values.count,
                numbers.allSatisfy(range.contains)
            else { throw fail("expected one or two numbers in \(range.lowerBound)...\(range.upperBound)") }
            return (numbers[0], numbers.last!)
        }
        switch name {
        case "color":
            guard !values.isEmpty, values.allSatisfy({ $0.count == 1 && $0 != "." }) else {
                throw fail("expected palette characters")
            }
            entry.keys = values.map { $0.first! }
        case "count": entry.emitter.count = Int(try one(1...64))
        case "life":
            let (a, b) = try pair(0.05...10)
            entry.emitter.life = min(a, b)...max(a, b)
        case "speed":
            let (a, b) = try pair(0...400)
            entry.emitter.speed = min(a, b)...max(a, b)
        case "direction": entry.emitter.direction = try one(-360...360)
        case "spread": entry.emitter.spread = try one(0...180)
        case "gravity": entry.emitter.gravity = try one(-400...400)
        case "size": (entry.emitter.startSize, entry.emitter.endSize) = try pair(0...16)
        case "jitter": entry.emitter.jitter = try one(0...32)
        case "sway": entry.emitter.sway = try one(0...32)
        case "shape":
            guard values.count == 1, let shape = Emitter.Shape(rawValue: values[0]) else {
                throw fail("expected \(Emitter.Shape.allCases.map(\.rawValue).joined(separator: ", "))")
            }
            entry.emitter.shape = shape
        case "behind":
            guard values.isEmpty else { throw fail("takes no value") }
            entry.emitter.behind = true
        default:
            throw ParseError(line: line, message: "unknown particle property '\(name)'")
        }
    }
}
