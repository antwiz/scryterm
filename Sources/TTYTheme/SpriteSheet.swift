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
/// is the size of the first, short rows and missing rows padded clear.
public struct SpriteSheet: Sendable, Equatable {
    public struct Animation: Sendable, Equatable {
        public var frames: [[ThemeColor?]]
        public var fps: Double
    }

    public let width: Int
    public let height: Int
    public let animations: [String: Animation]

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
        enum Section { case none, colors, animation }
        var section = Section.none
        var colors: [Character: ThemeColor] = [:]
        var order: [String] = []
        var raw: [String: (fps: Double, frames: [[String]])] = [:]
        var current: String?
        var rows: [String] = []

        func endFrame() {
            guard let name = current, !rows.isEmpty else { return }
            raw[name]?.frames.append(rows)
            rows = []
        }

        for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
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
                raw[name] = (fps, [])
                order.append(name)
                current = name
                section = .animation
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
                if trimmed.isEmpty { endFrame(); continue }
                rows.append(trimmed)
            }
        }
        endFrame()

        guard let first = order.first, let firstFrame = raw[first]?.frames.first else {
            throw ParseError(line: 1, message: "a sprite needs at least one animation with a frame")
        }
        let height = firstFrame.count
        let width = firstFrame.map(\.count).max() ?? 0
        guard width > 0, width <= 64, height <= 64 else {
            throw ParseError(line: 1, message: "frames must be 1-64 pixels on a side")
        }

        var animations: [String: Animation] = [:]
        for name in order {
            guard let (fps, frames) = raw[name], !frames.isEmpty else {
                throw ParseError(line: 1, message: "animation '\(name)' has no frames")
            }
            animations[name] = Animation(frames: try frames.map { rows in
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
            }, fps: fps)
        }
        self.width = width
        self.height = height
        self.animations = animations
    }
}
