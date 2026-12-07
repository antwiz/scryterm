import Foundation
import Testing

@testable import TTYSchedule

func sampleJob(
    _ name: String = "nightly-triage", schedule: String = "30 2 * * *", paused: Bool = false, catchUp: Bool = true
) -> Job {
    Job(
        name: name, prompt: "Label new issues.", agent: .claude, model: "sonnet",
        when: .repeating(try! CronSchedule(schedule)), folder: "~/Projects/scry", catchUp: catchUp, paused: paused)
}

struct JobFileTests {
    @Test func aJobRoundTripsThroughItsFile() throws {
        var job = sampleJob()
        job.prompt = "Label new issues.\n\nSay \"done\" when it's finished."
        job.isolation = .worktree
        job.permission = .read
        #expect(try Job(name: job.name, file: job.file) == job)
        job.when = .once(date(2026, 12, 5, 9, in: .autoupdatingCurrent))
        #expect(job.file.contains("once: 2026-12-05 09:00\n"))
        #expect(!job.file.contains("schedule:"))
        #expect(try Job(name: job.name, file: job.file) == job)
    }

    @Test func defaultsFillWhatAHandWrittenFileLeavesOut() throws {
        let job = try Job(
            name: "audit",
            file: """
                ---
                agent: codex
                schedule: 0 9 * * 1-5
                folder: ~/code/app
                # a comment, and a key from a newer Scry
                colour: teal
                ---
                Check the dependencies.
                """)
        #expect(job.agent == .codex)
        #expect(job.model == nil)
        #expect(job.isolation == .folder)
        #expect(job.permission == .edit)
        #expect(job.repeats && job.catchUp && !job.paused)
        #expect(job.prompt == "Check the dependencies.")
    }

    /// Before `once`, a run-once job was a cron line with no year and
    /// `repeats: false`; it meant the next time that line comes round.
    @Test func anOldRunOnceFileBecomesItsNextComing() throws {
        let job = try Job(
            name: "x", file: "---\nagent: claude\nschedule: 30 17 5 12 *\nrepeats: false\nfolder: ~\n---\nHi",
            now: date(2026, 12, 4, in: .autoupdatingCurrent))
        #expect(job.when == .once(date(2026, 12, 5, 17, 30, in: .autoupdatingCurrent)))
        #expect(!job.repeats)
    }

    @Test func aRunOnceJobComesDueOnceAndNeverAgain() {
        var job = sampleJob()
        let moment = date(2026, 12, 5, 9)
        job.when = .once(moment)
        #expect(job.next(after: date(2026, 12, 1), in: newYork) == moment)
        #expect(job.next(after: moment, in: newYork) == nil, "not next year")
        #expect(job.latest(after: date(2026, 12, 1), through: date(2027, 6, 1), in: newYork)?.count == 1)
        #expect(job.latest(after: moment, through: date(2027, 12, 31), in: newYork) == nil)
    }

    @Test func runningCommandsUnaskedIsOnlyForAnAgentCheckedForIt() throws {
        #expect(throws: Job.ParseFailure.untested(.codex)) {
            try Job(name: "x", file: "---\nagent: codex\nschedule: @daily\nfolder: ~\nmay: run\n---\nHi")
        }
        let claude = try Job(name: "x", file: "---\nagent: claude\nschedule: @daily\nfolder: ~\nmay: run\n---\nHi")
        #expect(claude.permission == .run)
    }

    @Test func aBrokenFileSaysWhy() {
        #expect(throws: Job.ParseFailure.noFrontMatter) { try Job(name: "x", file: "Just a prompt") }
        #expect(throws: Job.ParseFailure.missing("agent")) {
            try Job(name: "x", file: "---\nschedule: @daily\nfolder: ~\n---\nHi")
        }
        #expect(throws: Job.ParseFailure.invalid(key: "agent", value: "eliza")) {
            try Job(name: "x", file: "---\nagent: eliza\nschedule: @daily\nfolder: ~\n---\nHi")
        }
        #expect(throws: Job.ParseFailure.schedule(.neverRuns)) {
            try Job(name: "x", file: "---\nagent: claude\nschedule: 0 0 31 2 *\nfolder: ~\n---\nHi")
        }
        #expect(throws: Job.ParseFailure.missing("prompt")) {
            try Job(name: "x", file: "---\nagent: claude\nschedule: @daily\nfolder: ~\n---\n")
        }
    }

    @Test func settingOneKeyKeepsEveryOtherLine() {
        let text = "---\nagent: claude\n# keep me\nschedule: @daily\nfolder: ~\npaused: false\n---\nHi\n"
        #expect(
            Job.setting("paused", to: "true", in: text)
                == text.replacingOccurrences(of: "paused: false", with: "paused: true"))
        #expect(Job.setting("model", to: "opus", in: text).contains("paused: false\nmodel: opus\n---"))
    }

    /// A file saved on Windows, or by an editor set to CRLF: pausing it
    /// must pause it, and leave its line endings as they were.
    @Test func settingAKeyInACRLFFileWorksAndKeepsItsEndings() throws {
        let text = "---\r\nagent: claude\r\nschedule: @daily\r\nfolder: ~\r\npaused: false\r\n---\r\nHi\r\n"
        let paused = Job.setting("paused", to: "true", in: text)
        #expect(paused == text.replacingOccurrences(of: "paused: false", with: "paused: true"))
        #expect(try Job(name: "x", file: paused).paused)
        #expect(!paused.replacingOccurrences(of: "\r\n", with: "").contains("\n"), "no bare line feed added")
        #expect(Job.setting("model", to: "opus", in: text).contains("paused: false\r\nmodel: opus\r\n---"))
    }

    /// An old run-once file is rewritten to the `once:` it means, once:
    /// read afresh each time, its moment moved on with every reload.
    @Test func anOldRunOnceFileIsMigratedToOnceKeepingItsOtherLines() throws {
        let text = "---\nagent: claude\n# mine\nschedule: 30 17 5 12 *\nrepeats: false\nfolder: ~\n---\nHi\n"
        let now = date(2026, 12, 4, in: .autoupdatingCurrent)
        let migrated = try #require(Job.migratingRepeats(in: text, now: now))
        #expect(migrated == "---\nagent: claude\n# mine\nfolder: ~\nonce: 2026-12-05 17:30\n---\nHi\n")
        let job = try Job(name: "x", file: migrated, now: date(2027, 3, 1, in: .autoupdatingCurrent))
        #expect(job.when == .once(date(2026, 12, 5, 17, 30, in: .autoupdatingCurrent)), "no longer moves")
        #expect(Job.migratingRepeats(in: migrated, now: now) == nil, "once only")
        #expect(Job.migratingRepeats(in: sampleJob().file, now: now) == nil)
    }

    @Test func theSheetAndARunExpandAFolderTheSameWay() {
        #expect(Job.expandingTilde(in: "~", home: "/Users/a") == "/Users/a")
        #expect(Job.expandingTilde(in: "~/code", home: "/Users/a") == "/Users/a/code")
        #expect(Job.expandingTilde(in: "/opt/x", home: "/Users/a") == "/opt/x")
        #expect(Job.expandingTilde(in: "~root", home: "/Users/a") == ("~root" as NSString).expandingTildeInPath)
        var job = sampleJob()
        job.folder = "~/code"
        #expect(job.expandedFolder(home: "/Users/a") == "/Users/a/code")
    }

    @Test func namesStayInsideTheFolder() {
        #expect(Job.isValidName("nightly-triage"))
        #expect(!Job.isValidName("../config"))
        #expect(!Job.isValidName(".hidden"))
        #expect(!Job.isValidName("-flag"))
        #expect(!Job.isValidName("Has Space"))
        #expect(Job.suggestedName(for: "Run the resize tests twenty times!") == "run-the-resize-tests")
        #expect(Job.suggestedName(for: "¿¡") == "job")
    }

    @Test func theFolderLoadsJobsAndReportsBrokenFiles() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("jobs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        let folder = JobsFolder(url: url)
        try folder.write(sampleJob("a"))
        try "nonsense".write(to: folder.file(for: "b"), atomically: true, encoding: .utf8)
        try "ignored".write(to: url.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        try sampleJob().file.write(to: url.appendingPathComponent("My Job.md"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(
            at: url.appendingPathComponent("c.md"), withIntermediateDirectories: true)
        try Data([0x2D, 0x2D, 0x2D, 0x0A, 0xFF, 0xFE]).write(to: folder.file(for: "d"))
        let contents = folder.load()
        #expect(contents.jobs.map(\.name) == ["a"])
        #expect(
            contents.problems.keys.sorted() == ["My Job", "b", "c", "d"],
            "a misnamed file, a folder and a file that is not UTF-8 are shown, not dropped")
        #expect(contents.digests["a"] == JobApproval.digest(of: try Data(contentsOf: folder.file(for: "a"))))
        let digests = try #require(try folder.set("paused", to: "true", of: "a"))
        #expect(digests.old == contents.digests["a"])
        #expect(folder.load().jobs.first?.paused == true)
        #expect(folder.load().digests["a"] == digests.new)
    }

    @Test func anUnreadableFileIsAProblemNotASilence() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("jobs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        let folder = JobsFolder(url: url)
        try folder.write(sampleJob("locked"))
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder.file(for: "locked").path)
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o600], ofItemAtPath: folder.file(for: "locked").path)
        }
        #expect(folder.load().problems["locked"] == "The file could not be read.")
    }
}

struct ScheduleWordsTests {
    @Test func everydaySchedulesReadAsWords() {
        #expect(SimpleSchedule.weekdays(hour: 9, minute: 0).cron == "0 9 * * 1-5")
        #expect(SimpleSchedule(cron: "0 9 * * 1-5") == .weekdays(hour: 9, minute: 0))
        #expect(SimpleSchedule(cron: "30 16 * * 5")?.words == "Fridays at 16:30")
        #expect(SimpleSchedule(cron: "5 9 * * *")?.words == "Every day at 9:05")
        #expect(SimpleSchedule(cron: "0 * * * *") == .hourly)
        #expect(SimpleSchedule(cron: "30 17 1 12 *") == nil)
        #expect(SimpleSchedule(cron: "*/15 * * * *") == nil)
        var once = sampleJob()
        let thisYear = Calendar.autoupdatingCurrent.component(.year, from: Date())
        once.when = .once(date(thisYear, 12, 1, 17, 30, in: .autoupdatingCurrent))
        #expect(once.cadence == "Once, on 1 December at 17:30")
        once.when = .once(date(thisYear + 1, 3, 2, 8, 5, in: .autoupdatingCurrent))
        #expect(once.cadence == "Once, on 2 March \(thisYear + 1) at 8:05")
        #expect(sampleJob(schedule: "*/15 * * * *").cadence == "Every 15 minutes")
        #expect(sampleJob(schedule: "0 */4 * * *").cadence == "Every 4 hours")
        #expect(sampleJob(schedule: "5 * * * *").cadence == "Every hour at :05")
        #expect(sampleJob(schedule: "0 9 * * 1,3").cadence == "0 9 * * 1,3")
    }
}

struct AgentLoginTests {
    @Test func claudesStatusIsReadFromItsJSONAndExit() {
        func login(_ status: Int32, _ json: String) -> AgentLogin {
            Agent.login(status: status, output: Data(json.utf8))
        }
        #expect(login(0, #"{"loggedIn": true, "authMethod": "claude.ai"}"#) == .signedIn)
        // An expired login reads the same as none, as `claude auth status` reports it.
        #expect(login(1, #"{"loggedIn": false, "authMethod": "none", "loginExpiresAt": null}"#) == .signedOut)
        #expect(login(1, #"{"loggedIn": true}"#) == .signedOut, "a failing exit is not signed in")
        #expect(login(0, "Login: Expired") == .unknown)
        #expect(login(127, "") == .unknown)
    }

    @Test func onlyAStatusCommandThatHasBeenCheckedIsAsked() {
        #expect(Agent.claude.loginStatusArguments == ["auth", "status", "--json"])
        #expect(Agent.codex.loginStatusArguments == nil)
        #expect(Agent.gemini.checkLogin(home: "/nonexistent") == .unknown)
        #expect(
            Agent.claude.loginStatusLine(path: "/Users/a b/.local/bin/claude")
                == "printf '\\036'; '/Users/a b/.local/bin/claude' auth status --json; s=$?; printf '\\036'; exit $s")
        #expect(Agent.claude.loginStatusLine(path: nil)?.contains("; claude auth status --json;") == true)
        #expect(Agent.claude.signInCommand == "claude auth login")
        #expect(Agent.gemini.signInCommand == nil)
    }
}

struct AgentCommandTests {
    let session = UUID(uuidString: "A41F0000-0000-0000-0000-00000000009C")!

    @Test func claudeStartsWithItsModelModeAndANamedSession() {
        var job = sampleJob()
        job.permission = .read
        let line = Agent.claude.startCommand(
            for: job, promptFile: "/tmp/run prompt", session: session, worktree: nil)
        #expect(
            line
                == "claude --model sonnet --permission-mode plan --session-id a41f0000-0000-0000-0000-00000000009c -- \"$(cat '/tmp/run prompt')\""
        )
        #expect(Agent.claude.resumeCommand(session: session) == "claude --resume a41f0000-0000-0000-0000-00000000009c")
    }

    @Test func eachPermissionMapsToTheAgentsOwnSetting() {
        var job = sampleJob()
        job.model = nil
        job.permission = .run
        #expect(
            Agent.claude.startCommand(for: job, promptFile: "p", session: nil, worktree: nil).contains(
                "--permission-mode auto"))
        #expect(
            Agent.codex.startCommand(for: job, promptFile: "p", session: nil, worktree: nil)
                == "codex --sandbox workspace-write --ask-for-approval never -- \"$(cat p)\"")
        job.permission = .edit
        #expect(
            Agent.gemini.startCommand(for: job, promptFile: "p", session: nil, worktree: nil)
                == "gemini --approval-mode auto_edit --prompt-interactive=\"$(cat p)\"")
    }

    /// A Markdown list as a prompt starts with `-`, which a CLI would read
    /// as an option it does not know; the prompt comes after the options
    /// end, or joined to its option.
    @Test func aPromptThatStartsWithADashIsNeverReadAsAnOption() throws {
        let job = sampleJob()
        for agent in [Agent.claude, .codex] {
            let line = agent.startCommand(for: job, promptFile: "p", session: nil, worktree: nil)
            #expect(line.hasSuffix(" -- \"$(cat p)\""), "\(agent)")
        }
        let gemini = Agent.gemini.startCommand(for: job, promptFile: "p", session: nil, worktree: nil)
        #expect(gemini.hasSuffix(" --prompt-interactive=\"$(cat p)\""))
        #expect(!gemini.contains("--prompt-interactive \""))
        // What the shell makes of it: one word, dash and all.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("prompt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let prompt = folder.appendingPathComponent("p")
        try "- fix the tests\n- then the docs".write(to: prompt, atomically: true, encoding: .utf8)
        let words = try #require(
            BoundedCommand.run(
                "/bin/sh", arguments: ["sh", "-c", "printf '%s|' \"$(cat \(Shell.quote(prompt.path)))\""],
                environment: [:], timeout: 5))
        #expect(String(decoding: words.output, as: UTF8.self) == "- fix the tests\n- then the docs|")
    }

    /// The worktree is made before the command is typed, so the line only
    /// moves into it: no shell code that assumes which shell it is typed
    /// into.
    @Test func aWorktreeRunMovesIntoItsTreeFirst() {
        let line = Agent.claude.startCommand(
            for: sampleJob(), promptFile: "p", session: nil,
            worktree: RunWorktree.relativePath(job: "triage", stamp: "20261204-090000"))
        #expect(line.hasPrefix("cd .scry/worktrees/triage/20261204-090000 && claude "))
    }

    @Test func wordsThatNeedNoQuotesGetNone() {
        #expect(Shell.quote("gpt-5-codex") == "gpt-5-codex")
        #expect(Shell.quote("a b") == "'a b'")
        #expect(Shell.quote("$(rm)") == "'$(rm)'")
        #expect(Shell.quote("") == "''")
    }
}
