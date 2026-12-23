/// A set of pixel marks for what a tab is doing, chosen by the user over
/// whatever the theme draws (`status-symbols`).
///
/// A set changes shapes only. The colour is still the state's, from the
/// theme, and the same set is on every surface that shows a state, so there
/// is one thing to learn whichever it is.
public enum StatusSymbols: String, CaseIterable, Sendable {
    /// The theme's own marks, which is what is used until a set is chosen.
    case theme
    case shapes, signs, faces, weather

    /// What a symbol can say. The words are the config file's.
    public enum Status: String, CaseIterable, Sendable {
        case working, waiting, finished, failed

        /// A tab's mark, and the smaller one of a row under it.
        public var mark: IconPart {
            switch self {
            case .working: .markWorking
            case .waiting: .markWaiting
            case .finished: .markDone
            case .failed: .markFailed
            }
        }
        public var rowMark: IconPart {
            switch self {
            case .working: .rowWorking
            case .waiting: .rowWaiting
            case .finished: .rowDone
            case .failed: .rowFailed
            }
        }
    }

    /// The parts a set draws: a tab's marks, and the smaller ones of the
    /// rows under it.
    public static let parts: [IconPart] = [
        .markWorking, .markWaiting, .markDone, .markFailed, .markActivity,
        .rowWorking, .rowWaiting, .rowDone, .rowFailed, .rowIdle,
    ]

    /// A part's frames as rows of tone keys (`IconPart.toneKeys`), or nil
    /// for a part that says nothing about state and for the theme's own,
    /// which are the theme's to draw. The first frame is what a
    /// surface that does not animate shows.
    ///
    /// The bar's spinner counts 24 steps and starts again, so a set's frames
    /// go into 24 a whole number of times.
    public func frames(_ part: IconPart) -> [[String]]? {
        guard self != .theme else { return nil }
        return switch part {
        case .markActivity: [["xx", "xx"]]
        case .rowIdle: [["x"]]
        case .markWorking: working
        case .markWaiting: [waiting]
        case .markDone: [done]
        case .markFailed: [failed]
        case .rowWorking: self == .signs ? Self.held(["xdd", "dxd", "ddx"].map { [$0] }, 4) : Self.ring(3)
        case .rowWaiting: self == .signs ? [["xxx", "..x", ".x."]] : [[".x.", "xxx", ".x."]]
        case .rowDone: self == .signs ? [["..x", "x.x", ".x."]] : [["xxx", "x.x", "xxx"]]
        case .rowFailed: [["x.x", ".x.", "x.x"]]
        default: nil
        }
    }

    private var working: [[String]] {
        switch self {
        case .theme, .shapes: Self.ring(4)
        // Three dots, each hopping in turn.
        case .signs:
            Self.held(
                [["x....", "..c.c"], ["..x..", "c...c"], ["....x", "c.c.."], [".....", "c.c.c"]], 3)
        // Reading: the eyes go from side to side.
        case .faces:
            Self.held(
                [["x..x.", "x..x.", ".....", ".xxx."], [".x..x", ".x..x", ".....", ".xxx."]], 6)
        case .weather:
            Self.held(
                [
                    [".xxx.", "xxxxx", "b.b..", "....b", "..b.."], [".xxx.", "xxxxx", "..b..", "b.b..", "....b"],
                    [".xxx.", "xxxxx", "....b", "..b..", "b.b.."],
                ], 2)
        }
    }

    private var waiting: [String] {
        switch self {
        case .theme, .shapes: [".xx.", "xxxx", "xxxx", ".xx."]
        case .signs: ["xxx.", "...x", ".xx.", "....", ".x.."]
        case .faces: [".x.x.", ".....", ".xxx.", ".x.x.", ".xxx."]
        case .weather: [".xx..", "xxxx.", "xxxxx"]
        }
    }

    private var done: [String] {
        switch self {
        case .theme, .shapes: [".xx.", "x..x", "x..x", ".xx."]
        case .signs: ["....x", "...xx", "x.xx.", "xxx..", ".x..."]
        case .faces: [".x.x.", ".x.x.", ".....", "x...x", ".xxx."]
        case .weather: ["x.x.x", ".xxx.", "xxxxx", ".xxx.", "x.x.x"]
        }
    }

    private var failed: [String] {
        switch self {
        case .theme, .shapes: ["x..x", ".xx.", ".xx.", "x..x"]
        case .signs: ["x...x", ".x.x.", "..x..", ".x.x.", "x...x"]
        case .faces: [".x.x.", ".x.x.", ".....", ".xxx.", "x...x"]
        case .weather: ["...xx", "..xx.", ".xxxx", "..xx.", ".x..."]
        }
    }

    /// Each frame shown for `steps` steps, for motion slower than the
    /// spinner's.
    private static func held(_ frames: [[String]], _ steps: Int) -> [[String]] {
        frames.flatMap { Array(repeating: $0, count: steps) }
    }

    /// The outline of a square `side` across, a bright pixel running round
    /// it with a fading tail.
    private static func ring(_ side: Int) -> [[String]] {
        let last = side - 1
        let path =
            (0..<last).map { ($0, 0) } + (0..<last).map { (last, $0) }
            + (0..<last).map { (last - $0, last) } + (0..<last).map { (0, last - $0) }
        return path.indices.map { head in
            var rows = Array(repeating: Array(repeating: Character("."), count: side), count: side)
            for (index, (x, y)) in path.enumerated() {
                let behind = (head - index + path.count) % path.count
                rows[y][x] = behind < 3 ? ["x", "b", "c"][behind] : "d"
            }
            return rows.map { String($0) }
        }
    }
}

/// The symbols in use: a set, and any status given another set's symbol.
public struct StatusSymbolChoice: Equatable, Sendable {
    public let set: StatusSymbols
    /// Only what differs from `set`.
    public private(set) var picks: [StatusSymbols.Status: StatusSymbols] = [:]

    public init(_ set: StatusSymbols = .theme) { self.set = set }

    /// Whether every status takes its symbol from the set.
    public var isWhole: Bool { picks.isEmpty }

    public func source(of status: StatusSymbols.Status) -> StatusSymbols { picks[status] ?? set }

    public func uses(_ symbols: StatusSymbols) -> Bool {
        set == symbols || picks.values.contains(symbols)
    }

    /// Gives one status a set's symbol. Once all four come from one set, that
    /// set is the choice: picked one at a time or whole, it is the same.
    public mutating func pick(_ symbols: StatusSymbols, for status: StatusSymbols.Status) {
        picks[status] = symbols == set ? nil : symbols
        let sources = StatusSymbols.Status.allCases.map(source(of:))
        if let first = sources.first, sources.allSatisfy({ $0 == first }) { self = StatusSymbolChoice(first) }
    }

    /// The frames chosen for a part, or nil where the theme's are.
    public func frames(_ part: IconPart) -> [[String]]? {
        let status = StatusSymbols.Status.allCases.first { $0.mark == part || $0.rowMark == part }
        return (status.map(source(of:)) ?? set).frames(part)
    }
}
