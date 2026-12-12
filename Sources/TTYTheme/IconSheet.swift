/// The small drawings a theme can redraw: the side panel's pictures, the
/// commit graph's marks and the tab bar's pixel marks.
///
/// An icon sheet is an ordinary `.sprite` file whose animations are parts,
/// by these names. A part the sheet leaves out is drawn as built in, so a
/// sheet can redraw one thing or all of them.
///
/// A part is drawn from the keys it was written with, not only its colours:
/// some keys have a role, and the app colours them -- a server's lights in
/// the server's state, a mark in the state vocabulary's colour, a commit in
/// its author's. Every other key keeps the sheet's own colour. That is what
/// lets a theme draw a treasure chest in its own gold and still have its
/// lock say whether the container is running.
public enum IconPart: String, CaseIterable, Sendable {
    // The containers section: a running container, and its other states.
    // Each falls back to `container`.
    case container
    case containerStarting = "container-starting"
    case containerFailed = "container-failed"
    case containerStopped = "container-stopped"
    /// A dev server, lit by `l`, `m` and `n` from bright to dim.
    case server
    /// A scheduled job: one frame per position of its hand, `h`, chosen by
    /// how far the job is from its last run to its next.
    case clock
    // A job's runs, as small screens: `s` is the screen, `g` what it shows,
    // both in the run's state.
    case runNext = "run-next"
    case runWorking = "run-working"
    case runWaiting = "run-waiting"
    case runDone = "run-done"
    case runFailed = "run-failed"
    case runMissed = "run-missed"
    case runStopped = "run-stopped"
    // The commit graph's nodes, centred on their lane: `a` rim, `b` body,
    // `c` light and `d` the page, in the commit's colours.
    case commit
    case commitAgent = "commit-agent"
    case merge
    /// Work not yet committed, in `a`.
    case uncommitted
    /// A changed file: `a` its colour, `b` that colour faint, `c` the page.
    case file
    // A CI job, in its state's colour.
    case ciJob = "ci-job"
    case ciQueued = "ci-queued"
    // The tab bar's pixel marks, drawn only under `tabbar { marks: pixel }`,
    // in the state's colour.
    /// One frame per step of the spinner.
    case markWorking = "mark-working"
    case markWaiting = "mark-waiting"
    case markDone = "mark-done"
    case markActivity = "mark-activity"
    case markFailed = "mark-failed"
    /// A job under the tabs: one frame per position of the hand.
    case markJob = "mark-job"
    // The smaller marks of rows under a tab and the activity card's.
    case rowWorking = "row-working"
    case rowWaiting = "row-waiting"
    case rowDone = "row-done"
    case rowFailed = "row-failed"
    case rowIdle = "row-idle"

    /// What a mark's keys mean: `x` and `a` are the state's colour, `b`, `c`
    /// and `d` the same fading, so a spinner can leave a tail.
    public static let toneKeys: [Character: Double] = ["x": 1, "a": 1, "b": 0.7, "c": 0.45, "d": 0.15]

    /// Whether every key is a tone of one colour rather than a picture's.
    public var isMark: Bool {
        switch self {
        case .ciJob, .ciQueued, .markWorking, .markWaiting, .markDone, .markActivity, .markFailed, .markJob,
            .rowWorking, .rowWaiting, .rowDone, .rowFailed, .rowIdle:
            true
        default: false
        }
    }

    /// The keys the app colours. A mark's are all of its keys.
    public var roles: Set<Character> {
        switch self {
        case .server: ["l", "m", "n"]
        case .clock: ["h"]
        case .runNext, .runWorking, .runWaiting, .runDone, .runFailed, .runMissed, .runStopped: ["s", "g"]
        case .commit, .commitAgent, .merge: ["a", "b", "c", "d"]
        case .uncommitted: ["a"]
        case .file: ["a", "b", "c"]
        default: isMark ? Set(Self.toneKeys.keys) : []
        }
    }

    /// The largest a part may be, in art pixels: the room its row or lane
    /// leaves for it. A commit's node sits in a lane seven pixels wide, and
    /// a tab's mark in a column the bar reserves for every tab.
    public var maxSize: (width: Int, height: Int) {
        switch self {
        case .container, .containerStarting, .containerFailed, .containerStopped: (18, 13)
        case .server: (14, 17)
        case .clock: (16, 16)
        case .runNext, .runWorking, .runWaiting, .runDone, .runFailed, .runMissed, .runStopped: (14, 13)
        case .commit, .merge, .uncommitted: (5, 5)
        case .commitAgent: (7, 7)
        case .file: (5, 7)
        case .ciJob, .ciQueued: (10, 10)
        case .markWorking, .markWaiting, .markDone, .markActivity, .markFailed, .markJob: (5, 5)
        case .rowWorking, .rowWaiting, .rowDone, .rowFailed, .rowIdle: (3, 3)
        }
    }

    /// Whether the part's frames are steps the app picks between: a
    /// spinner's turns or a hand's positions. Every other part shows its
    /// first frame.
    public var isStepped: Bool {
        self == .clock || self == .markJob || self == .markWorking || self == .rowWorking
    }

    /// The part to use when a sheet lacks this one, before the built-in.
    public var fallback: IconPart? {
        switch self {
        case .containerStarting, .containerFailed, .containerStopped: .container
        default: nil
        }
    }
}

/// What is wrong with an icon sheet, part by part: a name nothing draws, a
/// part too large for its room, or a key a mark cannot tint.
public func iconSheetProblems(_ sheet: SpriteSheet) -> [String] {
    var problems: [String] = []
    for name in sheet.animations.keys.sorted() {
        guard let part = IconPart(rawValue: name), let animation = sheet.animations[name] else {
            problems.append("'\(name)' is not an icon part")
            continue
        }
        let most = part.maxSize
        if animation.width > most.width || animation.height > most.height {
            problems.append(
                "'\(name)' is \(animation.width)x\(animation.height), larger than \(most.width)x\(most.height)")
        }
        if part.isMark {
            let keys = Set(animation.rows.joined().joined().filter { $0 != "." })
            let stray = keys.subtracting(IconPart.toneKeys.keys)
            if !stray.isEmpty {
                problems.append("'\(name)' is a mark, and '\(String(stray.sorted()))' is not one of x, a, b, c, d")
            }
        }
    }
    return problems
}
