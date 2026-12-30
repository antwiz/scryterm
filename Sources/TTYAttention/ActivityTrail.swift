/// How an agent's last twenty minutes went: when it worked, when it waited
/// for the user, and when its turns ended.
///
/// Fed every attention change, like `PaneJournal`, and read as one bar per
/// minute. A bar's height is time, not effort: a full one is a minute with
/// no pause, so a gap between turns shows as a gap.
public struct ActivityTrail: Equatable, Sendable {
    public enum Ending: Equatable, Sendable { case replied, failed }

    /// One minute. `working` and `waiting` are how many of the bar's
    /// `steps` each took, together never more than all of them.
    public struct Bar: Equatable, Sendable {
        public var working: Int
        public var waiting: Int
        /// How the last turn to end in this minute ended.
        public var ending: Ending?

        public init(working: Int = 0, waiting: Int = 0, ending: Ending? = nil) {
            self.working = working
            self.waiting = waiting
            self.ending = ending
        }

        public var isEmpty: Bool { self == Bar() }
    }

    public static let minutes = 20
    public static let steps = 6

    private enum State: Equatable, Sendable { case idle, working, waiting }
    private struct Change: Equatable, Sendable {
        var at: Double
        var state: State
    }
    private struct End: Equatable, Sendable {
        var at: Double
        var how: Ending
    }

    private var changes: [Change] = []
    private var endings: [End] = []
    private var phase: PaneAttention.Agent.Phase?

    public init() {}

    /// Notes where the pane's agent stands. `now` is on the uptime clock,
    /// which stops while the Mac sleeps: a night is not a long pause.
    public mutating func observe(_ attention: PaneAttention, now: Double) {
        let next = attention.agent?.phase
        guard next != phase else { return }
        let inTurn = phase == .working || phase == .waiting
        phase = next
        let state: State =
            switch next {
            case .working?: .working
            case .waiting?: .waiting
            default: .idle
            }
        if inTurn, next == .replied { endings.append(End(at: now, how: .replied)) }
        if inTurn, next == .failed { endings.append(End(at: now, how: .failed)) }
        if state != changes.last?.state ?? .idle { changes.append(Change(at: now, state: state)) }

        // One change from before the window is kept: it says how the window
        // began.
        let start = Self.start(now)
        while changes.count > 1, changes[1].at <= start { changes.removeFirst() }
        endings.removeAll { $0.at < start }
    }

    /// The minute the window starts with. Bars are whole minutes of the
    /// clock, so they step along once a minute rather than creep.
    private static func start(_ now: Double) -> Double {
        ((now / 60).rounded(.down) - Double(minutes - 1)) * 60
    }

    /// Several panes as one, a bar per minute with the current one last, or
    /// nothing when no agent did anything in all that time. While two panes
    /// differ, the one that needs the user is what counts.
    public static func bars(_ trails: [ActivityTrail], now: Double) -> [Bar] {
        let start = Self.start(now)
        // Every moment the answer can change: a pane's own changes, and the
        // turn of each minute.
        var cuts: Set<Double> = [now]
        for minute in 0..<minutes { cuts.insert(start + Double(minute) * 60) }
        for change in trails.flatMap(\.changes) where change.at > start && change.at < now { cuts.insert(change.at) }
        let moments: [Double] = cuts.sorted()

        var working = [Double](repeating: 0, count: minutes)
        var waiting = [Double](repeating: 0, count: minutes)
        for (from, to) in zip(moments, moments.dropFirst()) {
            let minute = min(minutes - 1, max(0, Int((from - start) / 60)))
            let states: [State] = trails.map { $0.state(at: from) }
            if states.contains(.waiting) {
                waiting[minute] += to - from
            } else if states.contains(.working) {
                working[minute] += to - from
            }
        }

        let step: Double = 60 / Double(steps)
        var bars: [Bar] = []
        for minute in 0..<minutes {
            // Rounded up, so a turn of two seconds is there to see; the
            // longer of the two then gives way, so neither hides the other.
            var worked = Int((working[minute] / step).rounded(.up))
            var waited = Int((waiting[minute] / step).rounded(.up))
            while worked + waited > steps {
                if worked >= waited { worked -= 1 } else { waited -= 1 }
            }
            bars.append(Bar(working: worked, waiting: waited))
        }
        for end in trails.flatMap(\.endings).sorted(by: { $0.at < $1.at }) where end.at >= start && end.at <= now {
            bars[min(minutes - 1, Int((end.at - start) / 60))].ending = end.how
        }
        return bars.allSatisfy(\.isEmpty) ? [] : bars
    }

    private func state(at time: Double) -> State {
        changes.last { $0.at <= time }?.state ?? .idle
    }
}
