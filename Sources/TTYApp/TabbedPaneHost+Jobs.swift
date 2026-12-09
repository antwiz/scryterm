import AppKit
import TTYAttention
import TTYSchedule

/// The app's scheduled jobs, listed under the tabs down the sidebar.
extension TabbedPaneHost {
    /// A line per job: when it next runs or why it will not, and the state
    /// of its latest run. Read from the ledger, never through
    /// `JobScheduler.runs(of:)`, which may refresh runs: this runs on every
    /// beat.
    static func scheduledJobs(_ scheduler: JobScheduler?, at date: Date) -> [TabBarView.ScheduledJob] {
        guard let scheduler, scheduler.isRunning else { return [] }
        return scheduler.jobs.map { job in
            let latest = scheduler.ledger[job.name].runs.first
            let label: String
            let mood: PaneAttention.Mood
            if scheduler.needsApproval(job.name) {
                (label, mood) = ("needs approval", .waiting)
            } else if let latest, latest.isLive {
                (label, mood) = latest.outcome == .waiting ? ("waiting", .waiting) : ("running", .working)
            } else if job.paused {
                (label, mood) = ("paused", .idle)
            } else {
                // A failed run stays red until the next one; a run that went
                // well says nothing, as a tab at rest does.
                mood = latest?.outcome == .failed ? .failed : .idle
                label =
                    job.next(after: date, in: scheduler.calendar).map {
                        "in " + JobsView.duration(from: date, to: $0, short: true)
                    }
                    ?? (job.repeats ? "never" : "passed")
            }
            // In 48ths, so the hand steps rather than redrawing the bar on
            // every beat.
            let progress = (JobPlanner.progress(of: job, now: date, calendar: scheduler.calendar) * 48).rounded() / 48
            // A job's name is its file's, held to lowercase letters, digits
            // and hyphens (`Job.isValidName`), so the sanitized name is the
            // name, and a click can look the job up by it.
            return TabBarView.ScheduledJob(
                name: Untrusted.text(job.name, limit: 80), label: label, mood: mood, progress: progress,
                paused: job.paused)
        }
    }

    /// A job's line was clicked: its run's tab while a run is live, since
    /// the run is where the job is happening; otherwise the job in the side
    /// panel, where its runs and actions are.
    func selectJob(_ name: String?) {
        dismissHoveredActivity()
        if let name, let scheduler = jobsPanel.scheduler,
            let run = scheduler.ledger[name].runs.first(where: \.isLive), scheduler.open(run.id)
        {
            return
        }
        onShowJob?(name)
    }
}
