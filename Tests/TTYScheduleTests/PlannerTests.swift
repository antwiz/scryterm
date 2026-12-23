import Foundation
import Testing

@testable import TTYSchedule

struct PlannerTests {
    @Test func aNewJobStartsBeingCheckedFromNowAndRunsNothingPast() {
        let now = date(2026, 12, 1, 9, 30)
        let (decision, checked) = JobPlanner.decide(
            sampleJob(schedule: "0 9 * * *"), history: .init(), approved: true, now: now, calendar: newYork)
        #expect(decision == nil)
        #expect(checked == now)
    }

    @Test func aTimeThatComesDueRunsOnTime() {
        let history = JobLedger.History(checked: date(2026, 12, 1, 8, 59))
        let now = date(2026, 12, 1, 9, 0).addingTimeInterval(1)
        let (decision, _) = JobPlanner.decide(
            sampleJob(schedule: "0 9 * * *"), history: history, approved: true, now: now, calendar: newYork)
        #expect(decision?.action == .run(caughtUp: false))
        #expect(decision?.scheduled == date(2026, 12, 1, 9))
    }

    @Test func timesMissedWhileAsleepRunOnceForTheLatest() {
        let history = JobLedger.History(checked: date(2026, 12, 1, 1))
        let now = date(2026, 12, 1, 13, 30)
        let (decision, _) = JobPlanner.decide(
            sampleJob(schedule: "0 */4 * * *"), history: history, approved: true, now: now, calendar: newYork)
        #expect(
            decision
                == .init(
                    job: "nightly-triage", scheduled: date(2026, 12, 1, 12), action: .run(caughtUp: true), count: 3))
    }

    @Test func aJobThatDoesNotCatchUpRecordsTheMiss() {
        let history = JobLedger.History(checked: date(2026, 12, 1, 1))
        let (decision, _) = JobPlanner.decide(
            sampleJob(schedule: "0 9 * * *", catchUp: false), history: history, approved: true,
            now: date(2026, 12, 1, 11), calendar: newYork)
        #expect(decision?.action == .miss)
    }

    @Test func onlyAWeekBackIsWorthARun() {
        let history = JobLedger.History(checked: date(2026, 10, 1))
        let (decision, _) = JobPlanner.decide(
            sampleJob(schedule: "0 9 1 10 *"), history: history, approved: true, now: date(2026, 12, 1),
            calendar: newYork)
        #expect(decision == nil)
    }

    @Test func aTimeDueWhileTheLastRunIsStillGoingIsSkipped() {
        var history = JobLedger.History(checked: date(2026, 12, 1, 8, 59))
        history.runs = [JobRun(scheduled: date(2026, 11, 30, 9), outcome: .waiting)]
        let (decision, _) = JobPlanner.decide(
            sampleJob(schedule: "0 9 * * *"), history: history, approved: true,
            now: date(2026, 12, 1, 9, 0, in: newYork), calendar: newYork)
        #expect(decision?.action == .skip)
    }

    /// The skip it records is newer than the run, and must not let the
    /// next time through while that run still goes.
    @Test func everyTimeWhileARunGoesIsSkippedNotJustTheFirst() {
        var history = JobLedger.History(checked: date(2026, 12, 1, 8, 59))
        history.runs = [
            JobRun(scheduled: date(2026, 11, 30, 9), outcome: .skipped),
            JobRun(scheduled: date(2026, 11, 29, 9), outcome: .working),
        ]
        let (decision, _) = JobPlanner.decide(
            sampleJob(schedule: "0 9 * * *"), history: history, approved: true,
            now: date(2026, 12, 1, 9, 0, in: newYork), calendar: newYork)
        #expect(decision?.action == .skip)
    }

    @Test func aRunOnceTimeMissedIsNeverRunNextYear() {
        var job = sampleJob(catchUp: false)
        job.when = .once(date(2026, 12, 1, 9))
        let history = JobLedger.History(checked: date(2026, 12, 1, 8))
        let missed = JobPlanner.decide(
            job, history: history, approved: true, now: date(2026, 12, 1, 11), calendar: newYork)
        #expect(missed.decision?.action == .miss)
        var ledger = JobLedger()
        ledger[job.name] = .init(checked: date(2026, 12, 1, 11))
        #expect(JobPlanner.nextWake([job], ledger: ledger, now: date(2026, 12, 1, 11), calendar: newYork) == nil)
    }

    @Test func aPausedJobDoesNothingAndResumesFromNow() {
        let now = date(2026, 12, 1, 12)
        let (decision, checked) = JobPlanner.decide(
            sampleJob(schedule: "0 9 * * *", paused: true), history: .init(checked: date(2026, 11, 20)),
            approved: true, now: now, calendar: newYork)
        #expect(decision == nil)
        #expect(checked == now)
    }

    @Test func theSchedulerWakesForTheEarliestJob() {
        let now = date(2026, 12, 1, 12)
        var ledger = JobLedger()
        for name in ["a", "b", "c"] { ledger[name] = .init(checked: now) }
        let jobs = [
            sampleJob("a", schedule: "0 18 * * *"), sampleJob("b", schedule: "30 13 * * *"),
            sampleJob("c", schedule: "0 12 * * *", paused: true),
        ]
        #expect(JobPlanner.nextWake(jobs, ledger: ledger, now: now, calendar: newYork) == date(2026, 12, 1, 13, 30))
        #expect(JobPlanner.nextWake([], ledger: ledger, now: now, calendar: newYork) == nil)
    }

    @Test func theClockHandIsTheShareOfTheGapGoneBy() {
        let job = sampleJob(schedule: "0 */4 * * *")
        #expect(JobPlanner.progress(of: job, now: date(2026, 12, 1, 13), calendar: newYork) == 0.25)
        #expect(JobPlanner.progress(of: sampleJob(paused: true), now: date(2026, 12, 1, 13), calendar: newYork) == 0)
    }

    /// A yearly job's last time is most of a year back, past where the
    /// walk back used to stop, and a leap day's can be eight years back.
    @Test func aYearlyOrLeapDayClockStillHasAHand() {
        let yearly = JobPlanner.progress(of: sampleJob(schedule: "@yearly"), now: date(2026, 7, 2), calendar: newYork)
        #expect(yearly > 0.49 && yearly < 0.51)
        let leap = JobPlanner.progress(
            of: sampleJob(schedule: "0 0 29 2 *"), now: date(2026, 3, 1), calendar: newYork)
        #expect(leap > 0.5 && leap < 0.51, "two years of four since 29 February 2024")
        let century = JobPlanner.progress(
            of: sampleJob(schedule: "0 0 29 2 *"), now: date(2101, 3, 1), calendar: newYork)
        #expect(century > 0.6 && century < 0.65, "five years of eight: 2100 has no leap day")
    }

    /// A job runs on its schedule only while its file is the one approved:
    /// a file another program wrote, or one changed since, is recorded and
    /// not run, whatever else is true of it.
    @Test func onlyAnApprovedFileRunsOnItsSchedule() {
        let digest = JobApproval.digest(of: Data("approved bytes".utf8))
        let changed = JobApproval.digest(of: Data("changed bytes".utf8))
        let history = JobLedger.History(checked: date(2026, 12, 1, 8, 59), approval: digest)
        #expect(history.approves(digest))
        #expect(!history.approves(changed), "changed since it was approved")
        #expect(!JobLedger.History(checked: date(2026, 12, 1, 8, 59)).approves(digest), "never approved")
        #expect(!history.approves(nil), "a file that could not be read")

        let job = sampleJob(schedule: "0 9 * * *")
        let now = date(2026, 12, 1, 9).addingTimeInterval(1)
        func action(approved: Bool, catchUp: Bool = true, late: Bool = false) -> JobPlanner.Decision.Action? {
            var job = job
            job.catchUp = catchUp
            return JobPlanner.decide(
                job, history: history, approved: approved, now: late ? now.addingTimeInterval(3600) : now,
                calendar: newYork
            ).decision?.action
        }
        #expect(action(approved: true) == .run(caughtUp: false))
        #expect(action(approved: false) == .unapproved)
        #expect(action(approved: false, late: true) == .unapproved)
        #expect(action(approved: false, catchUp: false, late: true) == .unapproved, "said, not silently missed")
    }
}

struct LedgerTests {
    @Test func runsAreKeptNewestFirstUpToALimit() {
        var ledger = JobLedger()
        for hour in 0..<(JobLedger.kept + 5) {
            ledger.record(
                JobRun(scheduled: date(2026, 12, 1).addingTimeInterval(Double(hour) * 3600), outcome: .done), for: "a")
        }
        #expect(ledger["a"].runs.count == JobLedger.kept)
        #expect(
            ledger["a"].runs.first?.scheduled == date(2026, 12, 1).addingTimeInterval(Double(JobLedger.kept + 4) * 3600)
        )
    }

    @Test func aRenamedJobKeepsItsHistory() {
        var ledger = JobLedger()
        ledger.record(JobRun(scheduled: date(2026, 12, 1, 9), outcome: .done), for: "old")
        ledger.rename("old", to: "new")
        #expect(ledger["new"].runs.count == 1)
        #expect(ledger.jobs["old"] == nil)
    }

    @Test func liveRunsFromALastLaunchAreClosedAndTheFileRoundTrips() throws {
        var ledger = JobLedger()
        let live = JobRun(
            scheduled: date(2026, 12, 1, 9), started: date(2026, 12, 1, 9), outcome: .working, session: UUID())
        ledger.record(live, for: "a")
        ledger.record(JobRun(scheduled: date(2026, 12, 1, 10), outcome: .missed), for: "gone")
        ledger.keep(only: ["a"])
        ledger.closeLiveRuns(at: date(2026, 12, 1, 12))
        #expect(ledger["a"].runs.first?.outcome == .stopped)
        #expect(ledger.jobs.keys.sorted() == ["a"])

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ledger-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try ledger.save(to: url)
        #expect(JobLedger.load(from: url).ledger == ledger)
        #expect(JobLedger.load(from: url.appendingPathExtension("missing")).ledger == JobLedger())
        #expect(JobLedger.load(from: url.appendingPathExtension("missing")).problem == nil)

        // A ledger written before runs had a problem still reads.
        let old =
            #"{"jobs":{"a":{"runs":[{"id":"8D0F7C2E-6A4B-4C55-9D2E-1F3A5B7C9D01","scheduled":"2026-12-01T14:00:00Z","outcome":"done","caughtUp":false}]}}}"#
        try old.write(to: url, atomically: true, encoding: .utf8)
        #expect(JobLedger.load(from: url).ledger["a"].runs.first?.problem == nil)
        #expect(JobLedger.load(from: url).ledger["a"].runs.count == 1)
        #expect(JobLedger.load(from: url).ledger["a"].approval == nil)
    }

    /// A history that cannot be read is kept aside before an empty one
    /// replaces it, and the problem says where.
    @Test func anUnreadableLedgerIsKeptAsideAndSaysSo() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ledger-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("jobs.json")
        try "{ not json".write(to: url, atomically: true, encoding: .utf8)
        let (ledger, problem) = JobLedger.load(from: url, now: date(2026, 12, 1, 9))
        #expect(ledger == JobLedger())
        let kept = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0 != "jobs.json" }
        #expect(kept.count == 1)
        #expect(kept.first?.hasPrefix("jobs.json.bad-") == true)
        #expect(try String(contentsOf: folder.appendingPathComponent(kept[0]), encoding: .utf8) == "{ not json")
        #expect(problem?.contains(kept[0]) == true)
    }
}

struct LiveRunTests {
    /// Skipped times fill the history while a run waits on an answer. Were
    /// it pushed out, the next time would start a second run beside it.
    @Test func aRunWaitingOnTheUserIsNeverForgotten() throws {
        let start = date(2026, 12, 1)
        let job = sampleJob(schedule: "*/10 * * * *")
        var ledger = JobLedger()
        ledger[job.name].checked = start
        let waiting = JobRun(scheduled: start, started: start, outcome: .waiting)
        ledger.record(waiting, for: job.name)
        for minute in stride(from: 10, through: 1000, by: 10) {
            let now = start.addingTimeInterval(Double(minute) * 60 + 1)
            let (decision, checked) = JobPlanner.decide(
                job, history: ledger[job.name], approved: true, now: now, calendar: newYork)
            ledger[job.name].checked = checked
            #expect(decision?.action == .skip)
            ledger.record(JobRun(scheduled: now, outcome: .skipped), for: job.name)
        }
        #expect(ledger[job.name].runs.count == JobLedger.kept)
        #expect(ledger[job.name].runs.last?.id == waiting.id)
        #expect(ledger.job(of: waiting.id) == job.name)
    }
}

private final class Heard: @unchecked Sendable {
    private let lock = NSLock()
    private var times = 0
    func add() { lock.withLock { times += 1 } }
    var count: Int { lock.withLock { times } }
}

struct JobsWatcherTests {
    /// A folder says nothing of a file in it written where it is.
    @Test func aJobEditedInPlaceIsNoticedEveryTime() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("jobs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("a.md")
        try "one".write(to: file, atomically: true, encoding: .utf8)
        let heard = Heard()
        let watcher = JobsWatcher(folder: folder) { heard.add() }
        watcher.start()
        defer { watcher.stop() }
        try await Task.sleep(for: .milliseconds(200))

        func append() throws {
            let handle = try FileHandle(forWritingTo: file)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data("more".utf8))
            try handle.close()
        }
        // In place, then replaced by a rename, then the new one in place.
        for change in [append, { try "two".write(to: file, atomically: true, encoding: .utf8) }, append] {
            let before = heard.count
            try change()
            for _ in 0..<60 where heard.count == before { try await Task.sleep(for: .milliseconds(50)) }
            #expect(heard.count > before)
            try await Task.sleep(for: .milliseconds(400))
        }
    }
}
