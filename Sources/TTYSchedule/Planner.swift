import Foundation

/// Decides, for a moment, what each job should do: run, record a time it
/// missed, or nothing; and when the scheduler next needs to wake.
///
/// Pure value logic, so the rules -- catch-up after sleep, a job whose last
/// run is still going, a job that has just been made -- are tested without
/// timers or a clock.
public enum JobPlanner {
    public struct Decision: Sendable, Equatable {
        public enum Action: Sendable, Equatable {
            /// Start a run; `caughtUp` when it is late, on launch or wake.
            case run(caughtUp: Bool)
            /// Record the time as missed and do nothing.
            case miss
            /// Record the time as skipped: the last run is still going.
            case skip
            /// Record the time as not run: the job's file is not the one
            /// the user approved.
            case unapproved
        }

        public var job: String
        /// The time it was due: the latest one, when several went by.
        public var scheduled: Date
        public var action: Action
        /// How many times came due since the job was last checked.
        public var count: Int
    }

    /// A time this late is a catch-up, not a run on time: the timer fires
    /// within a second or two, so anything later means the Mac slept or
    /// Scry was not running.
    public static let lateness: TimeInterval = 120
    /// How far back a missed time is still worth a run: a week covers a
    /// laptop closed over a weekend or a week away, and a run due longer
    /// ago than that would act on state too stale to be worth it.
    public static let window: TimeInterval = 7 * 24 * 3600

    /// What `job` should do at `now`, and the new `checked` to remember.
    /// A job seen for the first time, or paused, only starts being checked
    /// from now: making or resuming a job never runs a time that has gone.
    /// `approved` is whether the job's file is the one the user approved
    /// (`JobApproval`); a time that comes for any other is recorded, not
    /// run.
    public static func decide(
        _ job: Job, history: JobLedger.History, approved: Bool, now: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) -> (decision: Decision?, checked: Date) {
        guard !job.paused, let checked = history.checked else { return (nil, now) }
        let start = max(checked, now.addingTimeInterval(-window))
        guard let (scheduled, count) = job.latest(after: start, through: now, in: calendar) else {
            return (nil, now)
        }
        let late = now.timeIntervalSince(scheduled) > lateness
        let action: Decision.Action
        // First, before anything that would start a run: an unapproved
        // file runs nothing, late or not.
        if !approved {
            action = .unapproved
        } else if history.runs.contains(where: \.isLive) {
            // Any run still going, not only the newest entry: a time skipped
            // for it is newer, and must not let the next one through.
            action = .skip
        } else if late && !job.catchUp {
            action = .miss
        } else {
            action = .run(caughtUp: late)
        }
        return (Decision(job: job.name, scheduled: scheduled, action: action, count: count), now)
    }

    /// When the earliest unpaused job next comes due, after `now`.
    public static func nextWake(
        _ jobs: [Job], ledger: JobLedger, now: Date, calendar: Calendar = .autoupdatingCurrent
    ) -> Date? {
        jobs.filter { !$0.paused }.compactMap { job in
            job.next(after: max(ledger[job.name].checked ?? now, now), in: calendar)
        }.min()
    }

    /// How far round its clock a job's hand is: the share of the time from
    /// its last due time to its next that has passed. Zero when unknown.
    public static func progress(
        of job: Job, now: Date, calendar: Calendar = .autoupdatingCurrent
    ) -> Double {
        guard !job.paused, let next = job.next(after: now, in: calendar) else { return 0 }
        guard let schedule = job.schedule else { return 0 }
        // The previous due time, found by walking back in widening steps,
        // the last of which reaches past the longest gap a cron line can
        // have: eight years, between leap days across a century that skips
        // one (`0 0 29 2 *`). `@yearly` needs a year.
        let longest: TimeInterval = (8 * 366 + 1) * 86400
        var span: TimeInterval = 3600
        while true {
            if let previous = schedule.latest(after: now.addingTimeInterval(-span), through: now, in: calendar)?
                .date
            {
                let whole = next.timeIntervalSince(previous)
                return whole > 0 ? min(1, max(0, now.timeIntervalSince(previous) / whole)) : 0
            }
            guard span < longest else { return 0 }
            span = min(span * 8, longest)
        }
    }
}
