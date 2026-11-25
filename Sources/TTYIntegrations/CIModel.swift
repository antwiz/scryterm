import Foundation

/// Where a job, a pipeline or a whole commit's CI stands, in the few states
/// every provider's dozen words reduce to. Each maps onto the shared
/// vocabulary: running is working, waiting is "waiting on you", failed is
/// failed, passed is done.
public enum CIState: String, Sendable, Equatable, CaseIterable {
    case queued, running, waiting, passed, failed, cancelled, skipped

    /// Still going: worth polling often.
    public var isActive: Bool { self == .queued || self == .running || self == .waiting }

    /// The state of several together: the most pressing one. A failure
    /// outranks a job still running, because it is already decided.
    public static func combined(_ states: some Sequence<CIState>) -> CIState? {
        let order: [CIState] = [.waiting, .failed, .running, .queued, .passed, .cancelled, .skipped]
        let present = Set(states)
        return order.first(where: present.contains)
    }
}

/// One step of a job, as GitHub reports them: what the job's clock face
/// shows a dot for. GitLab reports jobs, not steps.
public struct CIStep: Sendable, Equatable {
    public var number: Int
    public var name: String
    public var state: CIState
    public var startedAt: Date?
    public var finishedAt: Date?

    public init(number: Int, name: String, state: CIState, startedAt: Date? = nil, finishedAt: Date? = nil) {
        self.number = number
        self.name = name
        self.state = state
        self.startedAt = startedAt
        self.finishedAt = finishedAt
    }

    public func duration(at now: Date) -> TimeInterval? {
        guard let startedAt else { return nil }
        return (finishedAt ?? now).timeIntervalSince(startedAt)
    }
}

public struct CIJob: Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var state: CIState
    public var startedAt: Date?
    public var finishedAt: Date?
    /// The page for the job, on the forge's own host.
    public var url: URL?
    /// The step it is on, while it runs.
    public var step: String?
    /// GitLab's stage, or nil.
    public var stage: String?
    /// Its steps, in order, where the forge reports them.
    public var steps: [CIStep]

    public init(
        id: String, name: String, state: CIState, startedAt: Date? = nil, finishedAt: Date? = nil, url: URL? = nil,
        step: String? = nil, stage: String? = nil, steps: [CIStep] = []
    ) {
        self.id = id
        self.name = name
        self.state = state
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.url = url
        self.step = step
        self.stage = stage
        self.steps = steps
    }

    /// How long it ran, or has run so far.
    public func duration(at now: Date) -> TimeInterval? {
        guard let startedAt else { return nil }
        return (finishedAt ?? now).timeIntervalSince(startedAt)
    }
}

/// One workflow run (GitHub) or pipeline (GitLab) for the commit, or the
/// commit's checks from a CI that only reports to the forge.
public struct CIPipeline: Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var state: CIState
    public var url: URL?
    public var jobs: [CIJob]
    /// The provider's id for rerunning it, through its own CLI.
    public var runID: String?

    public init(id: String, name: String, state: CIState, url: URL? = nil, jobs: [CIJob] = [], runID: String? = nil) {
        self.id = id
        self.name = name
        self.state = state
        self.url = url
        self.jobs = jobs
        self.runID = runID
    }
}

public struct CIReview: Sendable, Equatable {
    public var number: Int
    public var title: String
    public var url: URL?
    public var draft: Bool

    public init(number: Int, title: String, url: URL?, draft: Bool) {
        self.number = number
        self.title = title
        self.url = url
        self.draft = draft
    }
}

/// What CI says about the branch's commit, right now.
public struct CIStatus: Sendable, Equatable {
    public enum Forge: Sendable, Equatable {
        case github(host: String)
        case gitlab(host: String)
    }

    public var forge: Forge
    public var commit: String
    public var pipelines: [CIPipeline]
    /// The open pull or merge request for the branch.
    public var review: CIReview?
    public var problem: SourceProblem?

    public init(
        forge: Forge, commit: String, pipelines: [CIPipeline] = [], review: CIReview? = nil,
        problem: SourceProblem? = nil
    ) {
        self.forge = forge
        self.commit = commit
        self.pipelines = pipelines
        self.review = review
        self.problem = problem
    }

    public var state: CIState? { CIState.combined(pipelines.map(\.state)) }
    public var isActive: Bool { pipelines.contains { $0.state.isActive } }

    /// The forge's own host: the only one a link from its API may open.
    public var host: String {
        switch forge {
        case .github(let host), .gitlab(let host): host
        }
    }
}
